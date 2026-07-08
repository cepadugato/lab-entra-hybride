#!/usr/bin/env python3
"""
Crée l'app registration Graph du lab (« lab-graph-automation ») dans un tenant
Entra EXISTANT — via device-code flow. (La CRÉATION du tenant, elle, est manuelle :
navigateur + identité Microsoft. Ce script n'automatise QUE l'app registration.)

Ce que l'humain fait : ouvrir l'URL affichée + entrer UN code sur son téléphone,
se connecter en Global Admin du nouveau tenant. Le script fait tout le reste :
  application + service principal + secret + 8 permissions Graph (application)
  + admin consent, puis écrit TENANT_ID / GRAPH_CLIENT_ID / GRAPH_CLIENT_SECRET /
  ONMICROSOFT_DOMAIN dans secrets/lab.env (préserve LAB_ADMIN_PASSWORD/DSRM).

Nécessite msal + requests (venv). Usage :
  <venv>/bin/python scripts/bootstrap_app_registration.py <tenant.onmicrosoft.com> \
      [--env secrets/lab.env]
"""
import sys, json, time, argparse, re, pathlib
import msal, requests

GRAPH = "https://graph.microsoft.com"
GRAPH_APPID = "00000003-0000-0000-c000-000000000000"
# Client public first-party « Microsoft Graph Command Line Tools » : préautorisé
# pour les scopes Microsoft Graph en device-code (c'est celui de Connect-MgGraph).
# NB : l'ID Azure CLI (04b07795…) déclenche AADSTS65002 sur Graph -> ne pas l'utiliser.
AZ_CLI_CLIENT = "14d82eec-204b-4c2f-b7e8-296a70dab67e"
APP_NAME = "lab-graph-automation"
PERMS = [
    "DeviceManagementConfiguration.ReadWrite.All",
    "DeviceManagementManagedDevices.ReadWrite.All",
    "DeviceManagementServiceConfig.ReadWrite.All",
    "Policy.ReadWrite.ConditionalAccess",
    "Policy.Read.All",  # requis EN PLUS pour lire/créer les policys d'accès conditionnel (sinon 403)
    "Application.Read.All",
    "Group.ReadWrite.All",
    "User.ReadWrite.All",
]
# Scopes délégués dont le SCRIPT a besoin (le GA consent au 1er login)
SCOPES = ["Application.ReadWrite.All", "AppRoleAssignment.ReadWrite.All", "Directory.Read.All"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("tenant", help="domaine .onmicrosoft.com ou tenant id")
    ap.add_argument("--env", default=None, help="chemin de secrets/lab.env à mettre à jour")
    args = ap.parse_args()

    authority = f"https://login.microsoftonline.com/{args.tenant}"
    app = msal.PublicClientApplication(AZ_CLI_CLIENT, authority=authority)
    flow = app.initiate_device_flow(scopes=[f"{GRAPH}/{s}" for s in SCOPES])
    if "user_code" not in flow:
        sys.exit("Echec initiate_device_flow: " + json.dumps(flow))

    print("\n" + "=" * 68)
    print("  >>> ACTION SUR TON TÉLÉPHONE (une seule fois) :")
    print("  1) Ouvre :", flow["verification_uri"])
    print("  2) Entre le code :", flow["user_code"])
    print("  3) Connecte-toi en Global Admin du NOUVEAU tenant + accepte.")
    print("  (le script attend ci-dessous, jusqu'à ~15 min)")
    print("=" * 68 + "\n", flush=True)

    result = app.acquire_token_by_device_flow(flow)
    if "access_token" not in result:
        sys.exit("Auth KO: " + str(result.get("error_description")))
    H = {"Authorization": "Bearer " + result["access_token"], "Content-Type": "application/json"}

    def g(method, url, ok=(200, 201, 204), **kw):
        r = requests.request(method, url, headers=H, timeout=30, **kw)
        if r.status_code not in ok:
            sys.exit(f"{method} {url}\n -> {r.status_code}: {r.text}")
        return r.json() if r.text else {}

    # Tenant + domaine onmicrosoft
    org = g("GET", f"{GRAPH}/v1.0/organization")["value"][0]
    tenant_id = org["id"]
    onmicro = next((d["name"] for d in org.get("verifiedDomains", [])
                    if d["name"].endswith(".onmicrosoft.com")), args.tenant)

    # Microsoft Graph SP + table {valeur -> appRoleId} (pas de GUID en dur)
    gsp = g("GET", f"{GRAPH}/v1.0/servicePrincipals?$filter=appId eq '{GRAPH_APPID}'")["value"][0]
    roles = {r["value"]: r["id"] for r in gsp["appRoles"]}
    missing = [p for p in PERMS if p not in roles]
    if missing:
        sys.exit("Rôles Graph introuvables: " + ", ".join(missing))

    # Application (idempotent sur displayName)
    found = g("GET", f"{GRAPH}/v1.0/applications?$filter=displayName eq '{APP_NAME}'")["value"]
    if found:
        appobj = found[0]
        print(f"[i] Application « {APP_NAME} » déjà présente, réutilisée.")
    else:
        rra = [{"resourceAppId": GRAPH_APPID,
                "resourceAccess": [{"id": roles[p], "type": "Role"} for p in PERMS]}]
        appobj = g("POST", f"{GRAPH}/v1.0/applications",
                   json={"displayName": APP_NAME, "signInAudience": "AzureADMyOrg",
                         "requiredResourceAccess": rra})
    app_id, app_objid = appobj["appId"], appobj["id"]

    # Service principal de l'app
    sps = g("GET", f"{GRAPH}/v1.0/servicePrincipals?$filter=appId eq '{app_id}'")["value"]
    sp_id = (sps[0] if sps else g("POST", f"{GRAPH}/v1.0/servicePrincipals",
                                  json={"appId": app_id}))["id"]

    # Secret client
    secret = g("POST", f"{GRAPH}/v1.0/applications/{app_objid}/addPassword",
               json={"passwordCredential": {"displayName": "lab"}})["secretText"]

    # Admin consent = appRoleAssignedTo sur le SP de Graph (avec retry réplication)
    def assigned():
        return {a["appRoleId"] for a in
                g("GET", f"{GRAPH}/v1.0/servicePrincipals/{sp_id}/appRoleAssignments")["value"]}
    have = assigned()
    for p in PERMS:
        if roles[p] in have:
            continue
        for attempt in range(6):
            r = requests.post(f"{GRAPH}/v1.0/servicePrincipals/{sp_id}/appRoleAssignedTo",
                              headers=H, timeout=30,
                              json={"principalId": sp_id, "resourceId": gsp["id"],
                                    "appRoleId": roles[p]})
            if r.status_code in (200, 201):
                break
            time.sleep(5)  # le SP fraîchement créé peut mettre qq s à répliquer
        else:
            sys.exit(f"Consent KO pour {p}: {r.status_code} {r.text}")

    print("\n✅ App registration + consentement admin OK.")
    print("TENANT_ID           =", tenant_id)
    print("GRAPH_CLIENT_ID     =", app_id)
    print("ONMICROSOFT_DOMAIN  =", onmicro)
    print("GRAPH_CLIENT_SECRET = (masqué)")

    if args.env:
        p = pathlib.Path(args.env)
        vals = {"TENANT_ID": tenant_id, "GRAPH_CLIENT_ID": app_id,
                "GRAPH_CLIENT_SECRET": secret, "ONMICROSOFT_DOMAIN": onmicro}
        lines = p.read_text().splitlines() if p.exists() else []
        seen = set()
        for i, ln in enumerate(lines):
            m = re.match(r"\s*export\s+([A-Z_]+)=", ln)
            if m and m.group(1) in vals:
                lines[i] = f'export {m.group(1)}="{vals[m.group(1)]}"'
                seen.add(m.group(1))
        for k, v in vals.items():
            if k not in seen:
                lines.append(f'export {k}="{v}"')
        p.write_text("\n".join(lines) + "\n")
        print(f"[i] {args.env} mis à jour (les 4 valeurs cloud).")


if __name__ == "__main__":
    main()
