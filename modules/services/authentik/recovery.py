"""Install the Authentik profile and verified-address recovery flows."""
from django.db import transaction

from authentik.brands.models import Brand
from authentik.flows.models import Flow, FlowStageBinding
from authentik.policies.expression.models import ExpressionPolicy
from authentik.policies.models import PolicyBinding
from authentik.stages.authenticator_validate.models import AuthenticatorValidateStage
from authentik.stages.deny.models import DenyStage
from authentik.stages.email.models import EmailStage
from authentik.stages.identification.models import IdentificationStage
from authentik.stages.prompt.models import Prompt, PromptStage
from authentik.stages.user_write.models import UserWriteStage

PREFIX = "valhallishe-recovery"
VERIFIED = "valhallishe_verified_recovery_email"
PENDING = "valhallishe_pending_recovery_email"

ELIGIBILITY = '''
def eligible(account):
    return (
        account is not None
        and account.is_active
        and account.type == "internal"
        and not account.is_superuser
    )
'''

PROFILE_ELIGIBILITY = ELIGIBILITY + '''
def eligible_profile(account):
    # Allow krozzzis to verify a contact address by immutable user UUID.
    return eligible(account) or (
        account is not None
        and account.is_active
        and account.type == "internal"
        and str(account.uuid) == "64d061c7-76e5-4db6-9dd2-c0e8220b7263"
    )
'''

PROFILE_ACTOR = '''
from authentik.core.middleware import SESSION_KEY_IMPERSONATE_USER

def profile_actor(http):
    if not http or SESSION_KEY_IMPERSONATE_USER in http.session:
        return None
    authorization = http.headers.get("Authorization", "")
    if authorization:
        from authentik.providers.oauth2.models import AccessToken
        scheme, _, value = authorization.partition(" ")
        if scheme.lower() != "bearer" or not value:
            return None
        token = AccessToken.filter_not_expired(
            token=value, provider__client_id="vpn-portal", revoked=False,
        ).select_related("user").first()
        if not token or "goauthentik.io/api" not in token.scope:
            return None
        account = token.user
    else:
        account = http.user
    if not account.is_authenticated or not account.is_active:
        return None
    return account

def owns_prompt(plan, account):
    owner = plan.context.get("prompt_data", {}).get("portal_owner")
    return account is not None and (owner is None or str(account.pk) == str(owner))
'''

PROFILE_VALIDATE = PROFILE_ELIGIBILITY + '''
from django.core.exceptions import ValidationError
from django.core.validators import validate_email

address = request.context["prompt_data"].get("recovery_email_input", "").strip()
if address:
    try:
        validate_email(address)
        if len(address) > 254:
            raise ValidationError("Email address is too long")
    except ValidationError:
        ak_message("Введите корректный адрес электронной почты.")
        return False
if address and not eligible_profile(request.user):
    ak_message("Резервная почта недоступна для этой учётной записи.")
    return False
if address and address.rsplit("@", 1)[-1].lower().rstrip(".") == __MAIL_DOMAIN__:
    ak_message("Укажите внешний резервный адрес.")
    return False
return True
'''

PROFILE_EMAIL = PROFILE_ELIGIBILITY + PROFILE_ACTOR + '''
from uuid import uuid4
from django.db import transaction
from authentik.core.models import User

plan = request.context["flow_plan"]
actor = profile_actor(request.http_request)
if not owns_prompt(plan, actor):
    return False
address = plan.context["prompt_data"].get("recovery_email_input", "").strip()
with transaction.atomic():
    account = User.objects.select_for_update().get(pk=actor.pk)
    current = account.attributes.get(__VERIFIED__)
    if not eligible_profile(account) or not address or address == (current or {}).get("address"):
        return False
    # Keep the original snapshot when coming back to the email stage.
    if "is_restored" not in plan.context and "recovery_pending" not in plan.context:
        pending = {"address": address, "revision": uuid4().hex}
        account.attributes[__PENDING__] = pending
        account.save(update_fields=["attributes"])
        plan.context.update(
            pending_user=account, email=address, recovery_previous=current,
            recovery_pending=pending,
        )
return True
'''

PROFILE_WRITE = PROFILE_ELIGIBILITY + PROFILE_ACTOR + '''
from uuid import uuid4

from django.db import transaction
from authentik.core.models import User

plan = request.context["flow_plan"]
actor = profile_actor(request.http_request)
if not owns_prompt(plan, actor):
    return False
address = plan.context["prompt_data"].pop("recovery_email_input", "").strip()
if "portal_owner" in plan.context["prompt_data"]:
    plan.context["redirect"] = "https://account.valhallishe.net/"
with transaction.atomic():
    account = User.objects.select_for_update().get(pk=actor.pk)
    current = account.attributes.get(__VERIFIED__)
    pending = account.attributes.get(__PENDING__)
    if not eligible_profile(account):
        if address == (current or {}).get("address", "") and not pending:
            plan.context["pending_user"] = account
            return True
        return False
    token = plan.context.get("is_restored")
    if token or (address and address != (current or {}).get("address", "")):
        original = token.plan.context if token and token.user_id == account.pk else {}
        if (
            not address
            or original.get("email") != address
            or original.get("recovery_previous") != current
            or original.get("recovery_pending") != pending
        ):
            ak_message("Запросите новое письмо для подтверждения резервного адреса.")
            return False
        account.attributes[__VERIFIED__] = {"address": address, "revision": uuid4().hex}
    elif not address:
        account.attributes.pop(__VERIFIED__, None)
    # Retain a revision even after cancellation to invalidate old confirmation links.
    account.attributes[__PENDING__] = {"address": "", "revision": uuid4().hex}
    account.save(update_fields=["attributes"])
    plan.context["pending_user"] = account
return True
'''

RESET_EMAIL = ELIGIBILITY + '''
from django.core.cache import cache
from authentik.core.models import User

plan = request.context["flow_plan"]
if "is_restored" in plan.context or plan.context.get("recovery_prepared"):
    return True
plan.context["recovery_prepared"] = True
pending = plan.context.get("pending_user")
if pending is None or pending.pk is None:
    return True
account = User.objects.filter(pk=pending.pk).first()
current = account.attributes.get(__VERIFIED__) if eligible(account) else None
if not current or not current.get("address") or not cache.add(
    f"valhallishe-recovery-send:{account.pk}", True, timeout=60
):
    # The built-in Email stage simulates sending for an unsaved recovery user.
    plan.context["pending_user"] = User(username=pending.username, email="")
    plan.context.pop("email", None)
    return True
plan.context.update(
    pending_user=account, email=current["address"], recovery_address=current,
    recovery_password=account.password,
)
return True
'''

RESET_WRITE = ELIGIBILITY + '''
from django.db import transaction
from authentik.core.models import User

plan = request.context["flow_plan"]
pending = plan.context.get("pending_user")
token = plan.context.get("is_restored")
password = plan.context.get("prompt_data", {}).get("password")
if not pending or not pending.pk or not token or token.user_id != pending.pk or not password:
    return False
original = token.plan.context
address = original.get("recovery_address")
if not address or original.get("email") != address["address"]:
    return False
with transaction.atomic():
    account = User.objects.select_for_update().filter(pk=pending.pk).first()
    if (
        not eligible(account)
        or account.attributes.get(__VERIFIED__) != address
        or account.password != original.get("recovery_password")
    ):
        return False
    account.set_password(password, request=request.http_request)
    account.save(update_fields=["password", "password_change_date"])
plan.context["redirect"] = "/if/flow/__LOGIN_SLUG__/"
return True
'''


def flow(slug, name, designation, authentication, *, title=None):
    return Flow.objects.update_or_create(
        slug=slug,
        defaults={
            "name": name, "title": name if title is None else title, "designation": designation,
            "authentication": authentication,
        },
    )[0]


def policy(name, expression):
    return ExpressionPolicy.objects.update_or_create(
        name=f"{PREFIX}-{name}",
        defaults={"expression": expression.replace("__VERIFIED__", repr(VERIFIED))
                     .replace("__PENDING__", repr(PENDING))
                     .replace("__MAIL_DOMAIN__", repr(MAIL_DOMAIN))},
    )[0]


def bind(target, order, stage, condition=None, negate=False):
    binding, _ = FlowStageBinding.objects.update_or_create(
        target=target, order=order,
        defaults={"stage": stage, "evaluate_on_plan": False, "re_evaluate_policies": bool(condition)},
    )
    if condition:
        PolicyBinding.objects.update_or_create(
            target=binding, policy=condition, defaults={"order": 0, "enabled": True, "negate": negate, "failure_result": negate},
        )


def email(name, subject, template):
    return EmailStage.objects.update_or_create(
        name=f"{PREFIX}-{name}",
        defaults={
            "use_global_settings": True, "activate_user_on_success": False,
            "token_expiry": "minutes=15", "subject": subject, "template": f"email/{template}.html",
            "recovery_max_attempts": 2, "recovery_cache_timeout": "minutes=15",
        },
    )[0]


def portal_flows(original, address):
    # Flow planning happens before DRF authenticates the bearer token. The
    # portal flows therefore authorize the actor explicitly and bind writes
    # to the authenticated user recorded by the prompt's hidden field.
    actor = policy("portal-actor", PROFILE_ACTOR + '''
return profile_actor(request.http_request) is not None
''')
    owner, _ = Prompt.objects.update_or_create(name=f"{PREFIX}-portal-owner", defaults={
        "field_key": "portal_owner", "label": "", "type": "hidden", "required": False,
        "order": 999, "initial_value_expression": True, "initial_value": "return str(user.pk)",
    })
    guard = policy("portal-owner", PROFILE_ACTOR + '''
plan = request.context["flow_plan"]
account = profile_actor(request.http_request)
owner = plan.context.get("prompt_data", {}).get("portal_owner")
pending = plan.context.get("pending_user")
return account is not None and str(account.pk) == str(owner) and (pending is None or pending.pk == account.pk)
''')
    deny, _ = DenyStage.objects.update_or_create(name=f"{PREFIX}-portal-deny", defaults={
        "deny_message": "Unable to update account settings.",
    })
    password = PromptStage.objects.get(name="default-password-change-prompt")
    name_check = policy("portal-name", '''
name = request.context["prompt_data"].get("name", "")
return bool(name.strip()) and len(name) <= 255
''')
    for kind, fields, validators, write in (
        ("name", [original.fields.get(field_key="name")], [name_check], "default-user-settings-write"),
        ("password", list(password.fields.all()), list(password.validation_policies.all()), "default-password-change-write"),
        ("recovery", [address], [policy("validate", PROFILE_VALIDATE)], None),
    ):
        target = flow(f"valhallishe-account-{kind}", f"Valhallishe Account {kind}", "stage_configuration", "none", title="")
        PolicyBinding.objects.update_or_create(target=target, policy=actor, defaults={
            "order": 0, "enabled": True, "negate": False, "failure_result": False,
        })
        prompt, _ = PromptStage.objects.get_or_create(name=f"{PREFIX}-portal-{kind}-prompt")
        prompt.fields.set([*fields, owner])
        prompt.validation_policies.set(validators)
        bind(target, 10, prompt)
        bind(target, 20, deny, guard, negate=True)
        if write:
            bind(target, 30, UserWriteStage.objects.get(name=write), guard)
        else:
            bind(target, 30, email("confirm", "Подтвердите резервную почту", "account_confirmation"),
                 policy("profile-email", PROFILE_EMAIL))
            bind(target, 40, deny, guard, negate=True)
            bind(target, 50, deny, policy("profile-write", PROFILE_WRITE), negate=True)


@transaction.atomic
def apply():
    brand = Brand.objects.select_for_update().get(default=True)
    login = brand.flow_authentication or Flow.objects.get(slug="default-authentication-flow")
    profile = flow(f"{PREFIX}-profile", "Настройки профиля", "stage_configuration", "require_authenticated")
    reset = flow(f"{PREFIX}-reset", "Восстановление пароля", "recovery", "require_unauthenticated", title="")

    original = PromptStage.objects.get(name="default-user-settings")
    address, _ = Prompt.objects.update_or_create(
        name=f"{PREFIX}-address",
        defaults={
            "field_key": "recovery_email_input", "label": "Резервная почта (необязательно)",
            "type": "email", "required": False, "order": 204,
            "initial_value_expression": True,
            "initial_value": f'return (user.attributes.get({PENDING!r}) or {{}}).get("address") or (user.attributes.get({VERIFIED!r}) or {{}}).get("address", "")',
        },
    )
    prompt, _ = PromptStage.objects.get_or_create(name=f"{PREFIX}-profile-prompt")
    prompt.fields.set([*original.fields.all(), address])
    prompt.validation_policies.set([*original.validation_policies.all(), policy("validate", PROFILE_VALIDATE)])
    bind(profile, 10, prompt)
    bind(profile, 20, email("confirm", "Подтвердите резервную почту", "account_confirmation"),
         policy("profile-email", PROFILE_EMAIL))
    bind(profile, 30, UserWriteStage.objects.get(name="default-user-settings-write"),
         policy("profile-write", PROFILE_WRITE))

    portal_flows(original, address)

    identify, _ = IdentificationStage.objects.update_or_create(
        name=f"{PREFIX}-identify",
        defaults={"user_fields": ["username"], "show_matched_user": False, "pretend_user_exists": True},
    )
    bind(reset, 10, identify)
    bind(reset, 20, email("reset", "Сброс пароля Valhallishe", "password_reset"),
         policy("reset-email", RESET_EMAIL))
    mfa, _ = AuthenticatorValidateStage.objects.update_or_create(
        name=f"{PREFIX}-mfa",
        defaults={"not_configured_action": "skip", "device_classes": ["totp", "webauthn", "static", "duo", "sms", "email"]},
    )
    bind(reset, 30, mfa)
    bind(reset, 40, PromptStage.objects.get(name="default-password-change-prompt"))
    deny, _ = DenyStage.objects.update_or_create(
        name=f"{PREFIX}-invalid", defaults={"deny_message": "Запросите новую ссылку для сброса пароля."},
    )
    # Put successful writes on a positive policy. A policy error may skip the
    # Deny binding, but it can never write a password.
    bind(reset, 50, deny, policy("reset-write", RESET_WRITE.replace("__LOGIN_SLUG__", login.slug)), negate=True)

    for stage in IdentificationStage.objects.filter(flowstagebinding__target=login):
        if stage.recovery_flow_id != reset.pk:
            stage.recovery_flow = reset
            stage.save(update_fields=["recovery_flow"])
    brand.flow_user_settings = profile
    brand.flow_recovery = reset
    brand.save(update_fields=["flow_user_settings", "flow_recovery"])


apply()
