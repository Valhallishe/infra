"""Reconcile the isolated Authentik submission listener through Inbuxa JMAP."""
import json
import os
import secrets
import sys
from pathlib import Path
from urllib.request import Request, urlopen


def jmap(method, arguments):
    request = Request(
        "http://127.0.0.1:8080/jmap/",
        data=json.dumps({
            "using": ["urn:ietf:params:jmap:core", "urn:inbuxa:jmap:registry"],
            "methodCalls": [[method, arguments, "0"]],
        }).encode(),
        headers={"Authorization": f"Bearer {api_key}", "Content-Type": "application/json"},
    )
    with urlopen(request, timeout=15) as result:
        response_method, response, _ = json.load(result)["methodResponses"][0]
    if response_method != method:
        raise RuntimeError(f"{method}: {response.get('type')}")
    return response


def records(kind, *properties):
    return jmap(f"x:{kind}/get", {"ids": None, "properties": ["id", *properties]})["list"]


def reconcile(kind, current, desired):
    if current is None:
        arguments = {"create": {"nix": desired}}
        result, record = "created", "nix"
    else:
        changes = {key: value for key, value in desired.items() if current.get(key) != value}
        if not changes:
            return
        record = current["id"]
        arguments = {"update": {record: changes}}
        result = "updated"
    response = jmap(f"x:{kind}/set", arguments)
    if record not in (response.get(result) or {}):
        errors = response.get("notCreated") or response.get("notUpdated") or {}
        error = errors.get(record, {})
        raise RuntimeError(f"{kind}: {error.get('type')} {error.get('properties', [])} {error.get('description', '')}")
    if response.get("settingsReload", {}).get("applied") is False:
        raise RuntimeError(f"{kind}: stored settings could not be reloaded")


def load_password(path):
    if not path.exists():
        temporary = path.with_suffix(".new")
        temporary.write_text(secrets.token_urlsafe(48) + "\n")
        temporary.replace(path)
    return path.read_text().strip()


domain, account_domain, source, address, port, password_file = sys.argv[1:]
api_key = sys.stdin.read().strip()
os.umask(0o077)

domains = records("Domain", "name")
[account_domain_id] = [row["id"] for row in domains if row["name"] == account_domain]
[domain_id] = [row["id"] for row in domains if row["name"] == domain]
password_path = Path(password_file)
description = "Nix: Authentik password recovery"
accounts = records("Account", "name", "domainId", "description")
sender = next((row for row in accounts if row.get("name") == "no-reply"
               and row.get("domainId") == account_domain_id), None)
if sender is None:
    password = load_password(password_path)
    reconcile("Account", None, {
        "@type": "User", "name": "no-reply", "domainId": account_domain_id,
        "aliases": {"0": {"enabled": True, "name": "no-reply", "domainId": domain_id}},
        "description": description, "roles": {"@type": "Custom", "roleIds": {}},
        "permissions": {
            "@type": "Replace", "enabledPermissions": {"authenticate": True, "emailSend": True},
        },
        "credentials": {"0": {"@type": "Password", "secret": password}},
    })
elif sender.get("description") != description:
    raise RuntimeError("The no-reply address is already assigned to an unmanaged account")
elif not password_path.is_file():
    raise RuntimeError("Restore the private SMTP password file for the managed no-reply account")

# Keep the server defaults for every other listener, or preserve existing custom rules.
[auth] = records("MtaStageAuth", "saslMechanisms") or [None]
mechanisms = (auth or {}).get("saslMechanisms") or {}
rules = list(mechanisms.get("match", {}).values()) if mechanisms.get("else") else [
    {"if": "local_port != 25 && is_tls", "then": "[plain, login, oauthbearer, xoauth2]"},
    {"if": "local_port != 25", "then": "[oauthbearer, xoauth2]"},
]
condition = f"local_port == {port} && remote_ip = '{source}'"
rules = [{"if": condition, "then": "[plain]"}] + [
    rule for rule in rules if rule["if"] != condition
]
reconcile("MtaStageAuth", auth, {"saslMechanisms": {
    "match": {str(index): rule for index, rule in enumerate(rules)},
    "else": mechanisms.get("else") or "false",
}})

listeners = records("NetworkListener", "name", "protocol", "bind", "useTls", "tlsImplicit")
reconcile("NetworkListener", next((row for row in listeners
                                   if row["name"] == "authentik-submission"), None), {
    "name": "authentik-submission", "protocol": "smtp",
    "bind": {f"{address}:{port}": True}, "useTls": False, "tlsImplicit": False,
})
