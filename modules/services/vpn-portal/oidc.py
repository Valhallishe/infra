from django.db import transaction
from authentik.core.models import Application, Group
from authentik.crypto.models import CertificateKeyPair
from authentik.flows.models import Flow, FlowStageBinding
from authentik.policies.expression.models import ExpressionPolicy
from authentik.policies.models import PolicyBinding
from authentik.providers.oauth2.models import OAuth2Provider, RedirectURI, ScopeMapping, SubModes
from authentik.stages.redirect.models import RedirectStage
from authentik.stages.user_logout.models import UserLogoutStage

with transaction.atomic():
    provider, _ = OAuth2Provider.objects.update_or_create(
        client_id='vpn-portal',
        defaults={
            'name': 'Valhallishe Account',
            'client_type': 'confidential',
            'client_secret': client_secret,
            'sub_mode': SubModes.HASHED_USER_ID,
            'authorization_flow': Flow.objects.get(slug='default-provider-authorization-implicit-consent'),
            'invalidation_flow': Flow.objects.get(slug='default-provider-invalidation-flow'),
            'signing_key': CertificateKeyPair.objects.get(name='authentik Self-signed Certificate'),
            'redirect_uris': [RedirectURI('strict', 'https://account.valhallishe.net/api/auth/callback/oauth')],
        },
    )
    provider.property_mappings.set(ScopeMapping.objects.filter(scope_name__in=['openid', 'email', 'profile', 'offline_access', 'goauthentik.io/api'], managed__startswith='goauthentik.io/'))
    account_settings, _ = ScopeMapping.objects.update_or_create(
        name="Valhallishe Account settings",
        defaults={
            "scope_name": "profile",
            "expression": """
from django.utils.timezone import now
from authentik.flows.models import FlowToken

verified = request.user.attributes.get("valhallishe_verified_recovery_email")
pending = request.user.attributes.get("valhallishe_pending_recovery_email")
if pending is None:
    # Confirmation links issued before pending addresses were stored.
    token = FlowToken.objects.filter(
        user=request.user, expires__gt=now(),
        flow__slug__in=["valhallishe-account-recovery", "valhallishe-recovery-profile"],
        identifier__startswith="ak-email-stage-valhallishe-recovery-confirm-",
    ).order_by("-expires").first()
    if token and token.plan.context.get("recovery_previous") == verified:
        pending = {"address": token.plan.context.get("email", "")}
return {
    "valhallishe_recovery_email": (verified or {}).get("address", ""),
    "valhallishe_pending_recovery_email": (pending or {}).get("address", ""),
}
""",
        },
    )
    provider.property_mappings.add(account_settings)
    app, _ = Application.objects.update_or_create(slug='vpn-portal', defaults={
        'name': 'Valhallishe Account', 'provider': provider, 'policy_engine_mode': 'any',
        'meta_launch_url': 'https://account.valhallishe.net/',
    })
    group, _ = Group.objects.get_or_create(name='vpn-portal-access')
    citizen = ExpressionPolicy.objects.get(name='default-citizen-access')
    for order, binding in ((10, {'group': group}), (20, {'policy': citizen})):
        PolicyBinding.objects.update_or_create(target=app, defaults={'order': order, 'enabled': True, 'negate': False}, **binding)

    logout, _ = Flow.objects.update_or_create(slug='valhallishe-account-logout', defaults={
        'name': 'Valhallishe Account logout', 'title': '',
        'designation': 'invalidation', 'authentication': 'none',
    })
    logout_stage, _ = UserLogoutStage.objects.get_or_create(name='valhallishe-account-logout')
    return_stage, _ = RedirectStage.objects.update_or_create(name='valhallishe-account-logout-return', defaults={
        'mode': 'static', 'target_static': 'https://account.valhallishe.net/', 'keep_context': False,
    })
    for order, stage in ((10, logout_stage), (20, return_stage)):
        FlowStageBinding.objects.update_or_create(target=logout, order=order, defaults={
            'stage': stage, 'evaluate_on_plan': False, 're_evaluate_policies': False,
        })
