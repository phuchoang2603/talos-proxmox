import json, os, pathlib, ssl, urllib.error, urllib.parse, urllib.request

POLARIS = "http://iceberg-catalog:8181"
MANAGEMENT = POLARIS + "/api/management/v1"
KUBE = "https://kubernetes.default.svc"
SERVICE_ACCOUNT = pathlib.Path("/var/run/secrets/kubernetes.io/serviceaccount")
NAMESPACE = os.environ["POD_NAMESPACE"]
PRINCIPALS = json.loads(os.environ["PRINCIPALS"])
CATALOG_DOCUMENT = pathlib.Path("/setup/catalog.json").read_bytes()
CATALOG = json.loads(CATALOG_DOCUMENT)["catalog"]["name"]
CATALOG_ROLE = "catalog_admin"
PRIVILEGES = ["TABLE_READ_DATA", "TABLE_WRITE_DATA"]


def call(method, url, body=None, headers=None, context=None, missing_ok=()):
    data = None if body is None else json.dumps(body).encode()
    request = urllib.request.Request(url, data=data, method=method, headers={"Content-Type": "application/json", **(headers or {})})
    try:
        with urllib.request.urlopen(request, timeout=30, context=context) as response:
            raw = response.read()
            return response.status, (json.loads(raw) if raw else None)
    except urllib.error.HTTPError as error:
        if error.code in missing_ok:
            return error.code, None
        raise


def quoted(value):
    return urllib.parse.quote(value, safe="")


def kube(method, path, body=None, missing_ok=()):
    token = (SERVICE_ACCOUNT / "token").read_text()
    context = ssl.create_default_context(cafile=str(SERVICE_ACCOUNT / "ca.crt"))
    return call(method, KUBE + path, body, {"Authorization": "Bearer " + token}, context, missing_ok)


def ensure_catalog(headers):
    status, _ = call("GET", f"{MANAGEMENT}/catalogs/{quoted(CATALOG)}", headers=headers, missing_ok=(404,))
    if status == 404:
        call("POST", f"{MANAGEMENT}/catalogs", body=json.loads(CATALOG_DOCUMENT), headers=headers)
    call("POST", f"{MANAGEMENT}/catalogs/{quoted(CATALOG)}/catalog-roles", body={"catalogRole": {"name": CATALOG_ROLE}}, headers=headers, missing_ok=(409,))
    grants_url = f"{MANAGEMENT}/catalogs/{quoted(CATALOG)}/catalog-roles/{CATALOG_ROLE}/grants"
    _, grants = call("GET", grants_url, headers=headers)
    for privilege in PRIVILEGES:
        if not any(grant["type"] == "catalog" and grant["privilege"] == privilege for grant in grants["grants"]):
            call("PUT", grants_url, body={"grant": {"type": "catalog", "privilege": privilege}}, headers=headers)


def ensure_principal(name, headers):
    secret_name = f"polaris-{name}"
    _, existing = kube("GET", f"/api/v1/namespaces/{NAMESPACE}/secrets/{secret_name}", missing_ok=(404,))
    if existing is None:
        status, created = call("POST", f"{MANAGEMENT}/principals", body={"principal": {"name": name}, "credentialRotationRequired": False}, headers=headers, missing_ok=(409,))
        if status == 409:
            _, created = call("POST", f"{MANAGEMENT}/principals/{quoted(name)}/rotate", headers=headers)
        credentials = created["credentials"]
        kube("POST", f"/api/v1/namespaces/{NAMESPACE}/secrets", body={
            "apiVersion": "v1",
            "kind": "Secret",
            "metadata": {"name": secret_name},
            "type": "Opaque",
            "stringData": {"client-id": credentials["clientId"], "client-secret": credentials["clientSecret"]},
        })
    role = f"{name}_role"
    call("POST", f"{MANAGEMENT}/principal-roles", body={"principalRole": {"name": role}}, headers=headers, missing_ok=(409,))
    call("PUT", f"{MANAGEMENT}/principal-roles/{quoted(role)}/catalog-roles/{quoted(CATALOG)}", body={"catalogRole": {"name": CATALOG_ROLE}}, headers=headers)
    call("PUT", f"{MANAGEMENT}/principals/{quoted(name)}/principal-roles", body={"principalRole": {"name": role}}, headers=headers)


def main():
    token_body = urllib.parse.urlencode({
        "grant_type": "client_credentials",
        "client_id": os.environ["PLATFORM_CLIENT_ID"],
        "client_secret": os.environ["PLATFORM_CLIENT_SECRET"],
        "scope": "PRINCIPAL_ROLE:ALL",
    }).encode()
    with urllib.request.urlopen(urllib.request.Request(POLARIS + "/api/catalog/v1/oauth/tokens", data=token_body), timeout=30) as response:
        token = json.load(response)["access_token"]
    headers = {"Authorization": "Bearer " + token}
    ensure_catalog(headers)
    for principal in PRINCIPALS:
        ensure_principal(principal, headers)
    print("Polaris catalog and principals verified")


if __name__ == "__main__":
    main()
