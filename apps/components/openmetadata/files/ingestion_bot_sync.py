import base64
import json
import os
import pathlib
import ssl
import time
import urllib.error
import urllib.parse
import urllib.request

import jwt
from cryptography.hazmat.primitives.serialization import load_der_private_key

OPENMETADATA = os.environ["OPENMETADATA_URL"]
TOKEN_ISSUER = os.environ["TOKEN_ISSUER"]
TOKEN_KEY_ID = os.environ["TOKEN_KEY_ID"]
ADMIN_NAME = os.environ["ADMIN_NAME"]
ADMIN_EMAIL = os.environ["ADMIN_EMAIL"]
BOT_NAME = os.environ["BOT_NAME"]
SECRET_NAME = os.environ["SECRET_NAME"]
SECRET_KEY = os.environ["SECRET_KEY"]
NAMESPACE = os.environ["POD_NAMESPACE"]
KEYS = pathlib.Path("/etc/openmetadata/keys")
KUBE = "https://kubernetes.default.svc"
SERVICE_ACCOUNT = pathlib.Path("/var/run/secrets/kubernetes.io/serviceaccount")
DEADLINE_SECONDS = 600
RETRY_SECONDS = 10


def request(method, url, body=None, headers=None, context=None, content_type="application/json"):
    data = None if body is None else json.dumps(body).encode()
    http_request = urllib.request.Request(url, data=data, method=method, headers={"Content-Type": content_type, **(headers or {})})
    try:
        with urllib.request.urlopen(http_request, timeout=30, context=context) as response:
            raw = response.read()
            return json.loads(raw) if raw else None
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return None
        raise


def admin_token():
    private_key = KEYS.joinpath("private_key.der").read_bytes()
    now = int(time.time())
    claims = {
        "iss": TOKEN_ISSUER,
        "sub": ADMIN_NAME,
        "preferred_username": ADMIN_NAME,
        "email": ADMIN_EMAIL,
        "iat": now,
        "exp": now + 300,
    }
    return jwt.encode(claims, load_der_private_key(private_key, password=None), algorithm="RS256", headers={"kid": TOKEN_KEY_ID})


def bot_token(admin):
    headers = {"Authorization": f"Bearer {admin}"}
    bot = request("GET", f"{OPENMETADATA}/api/v1/bots/name/{urllib.parse.quote(BOT_NAME)}", headers=headers)
    if bot is None:
        return None
    mechanism = request("GET", f"{OPENMETADATA}/api/v1/users/auth-mechanism/{bot['botUser']['id']}", headers=headers)
    return ((mechanism or {}).get("config") or {}).get("JWTToken")


def read_bot_token():
    deadline = time.monotonic() + DEADLINE_SECONDS
    while True:
        try:
            token = bot_token(admin_token())
        except (OSError, ValueError, KeyError, TypeError) as error:
            print(f"OpenMetadata not ready: {type(error).__name__}", flush=True)
            token = None
        if token:
            return token
        if time.monotonic() >= deadline:
            raise SystemExit("ingestion-bot token is not available")
        time.sleep(RETRY_SECONDS)


def kube(method, path, body=None, content_type="application/json"):
    token = (SERVICE_ACCOUNT / "token").read_text()
    context = ssl.create_default_context(cafile=str(SERVICE_ACCOUNT / "ca.crt"))
    return request(method, KUBE + path, body, {"Authorization": f"Bearer {token}"}, context, content_type)


def sync_secret(token):
    path = f"/api/v1/namespaces/{NAMESPACE}/secrets/{SECRET_NAME}"
    secret = kube("GET", path)
    if secret is None:
        kube("POST", f"/api/v1/namespaces/{NAMESPACE}/secrets", {
            "apiVersion": "v1",
            "kind": "Secret",
            "metadata": {"name": SECRET_NAME},
            "type": "Opaque",
            "stringData": {SECRET_KEY: token},
        })
        print("created Secret", flush=True)
        return
    stored = base64.b64decode(secret.get("data", {}).get(SECRET_KEY, "")).decode()
    if stored == token:
        print("Secret is current", flush=True)
        return
    kube("PATCH", path, {"data": {SECRET_KEY: base64.b64encode(token.encode()).decode()}}, "application/merge-patch+json")
    print("updated Secret", flush=True)


def main():
    sync_secret(read_bot_token())


if __name__ == "__main__":
    main()
