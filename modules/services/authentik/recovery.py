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

ELIGIBILITY = '''
def eligible(account):
    return (
        account is not None
        and account.is_active
        and account.type == "internal"
        and not account.is_superuser
    )
'''

PROFILE_VALIDATE = ELIGIBILITY + '''
address = request.context["prompt_data"].get("recovery_email_input", "").strip()
if address and (
    not eligible(request.user)
    or address.rsplit("@", 1)[-1].lower().rstrip(".") == __MAIL_DOMAIN__
):
    ak_message("Укажите внешний резервный адрес для обычной учётной записи.")
    return False
return True
'''

PROFILE_EMAIL = '''
from authentik.core.models import User

plan = request.context["flow_plan"]
from authentik.core.middleware import SESSION_KEY_IMPERSONATE_USER

http = request.http_request
if not http.user.is_authenticated or SESSION_KEY_IMPERSONATE_USER in http.session:
    return False
address = plan.context["prompt_data"].get("recovery_email_input", "").strip()
account = User.objects.get(pk=http.user.pk)
current = account.attributes.get(__VERIFIED__)
if not address or address == (current or {}).get("address"):
    return False
# Keep the original snapshot when coming back to the email stage.
if "is_restored" not in plan.context:
    plan.context.update(pending_user=account, email=address, recovery_previous=current)
return True
'''

PROFILE_WRITE = ELIGIBILITY + '''
from uuid import uuid4

from django.db import transaction
from authentik.core.middleware import SESSION_KEY_IMPERSONATE_USER
from authentik.core.models import User

plan = request.context["flow_plan"]
http = request.http_request
if not http.user.is_authenticated or SESSION_KEY_IMPERSONATE_USER in http.session:
    return False
address = plan.context["prompt_data"].pop("recovery_email_input", "").strip()
with transaction.atomic():
    account = User.objects.select_for_update().get(pk=http.user.pk)
    current = account.attributes.get(__VERIFIED__)
    if address == (current or {}).get("address", ""):
        plan.context["pending_user"] = account
        return True
    if not eligible(account):
        return False
    if address:
        token = plan.context.get("is_restored")
        original = token.plan.context if token and token.user_id == account.pk else {}
        if original.get("email") != address or original.get("recovery_previous") != current:
            ak_message("Запросите новое письмо для подтверждения резервного адреса.")
            return False
        account.attributes[__VERIFIED__] = {"address": address, "revision": uuid4().hex}
    else:
        account.attributes.pop(__VERIFIED__, None)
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
                     .replace("__MAIL_DOMAIN__", repr(MAIL_DOMAIN))},
    )[0]


def bind(target, order, stage, condition=None, negate=False):
    binding, _ = FlowStageBinding.objects.update_or_create(
        target=target, order=order,
        defaults={"stage": stage, "evaluate_on_plan": False, "re_evaluate_policies": bool(condition)},
    )
    if condition:
        PolicyBinding.objects.update_or_create(
            target=binding, policy=condition, defaults={"order": 0, "enabled": True, "negate": negate},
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
            "initial_value": f'return (user.attributes.get({VERIFIED!r}) or {{}}).get("address", "")',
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
