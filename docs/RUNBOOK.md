# RUNBOOK — étapes manuelles (cloud / interactif)

Ce qui n'est pas automatisable ici : ça touche l'**identité Microsoft** et des
assistants interactifs. Le reste (VMs, AD, install Entra Connect, scripts cloud)
est automatisé. Fais les phases dans l'ordre.

---

## P0 — Créer le tenant (compte Azure gratuit + essai M365 E5) + l'app registration Graph

1. **Tenant.** Le **Microsoft 365 Developer Program** (sandbox E5 gratuit) est
   restreint depuis 2024 (abonnement **Visual Studio** requis). Voie fiable : crée
   un **compte Azure gratuit** (`https://azure.microsoft.com/free`, accepte un
   compte Microsoft personnel) — son **répertoire par défaut** est le tenant
   `<nom>.onmicrosoft.com`. Puis, depuis `admin.microsoft.com` → *Facturation →
   Acheter des services*, active un **essai Microsoft 365 E5** (30 j, 25 licences :
   Entra ID P2 + Intune + Defender inclus).
   - Crée un **Global Admin cloud dédié** `admin@<nom>.onmicrosoft.com` pour la
     config d'Entra Connect (recommandé par Microsoft, ≠ ton compte perso) ; note
     son mot de passe.
   - Active/enrôle la **MFA** quand demandé (obligatoire sur les tenants récents).
   - ⚠ L'essai E5 **se convertit en payant après 30 j** — surveille/résilie (ou
     carte à provision limitée). **Repli** : **Business Premium** (Intune + Entra P1
     + Defender Business, mais **pas de P2/MDI**) ; le lab tourne, seuls PIM (P2) et
     MDI diffèrent.

   > 💡 Pas de `pwsh` (PowerShell 7) sur l'hôte : soit tu l'installes
   > (`sudo apt install powershell`), soit on lance les scripts `cloud/*.ps1`
   > depuis **LAB-W11-01** (PowerShell 5.1 + module Microsoft.Graph, via WinRM).
   > Dis-le-moi, je câble l'option choisie.

2. **Activer les services.**
   - **Intune** : `https://intune.microsoft.com` → au 1er accès, l'MDM authority est
     déjà Intune sur les tenants récents. Va dans *Devices → Enrollment* et fixe la
     *MDM user scope = All* (pour l'auto-enrollment).
   - **Defender for Endpoint (MDE)** : `https://security.microsoft.com` → *Settings →
     Endpoints* → suis l'assistant d'onboarding initial (crée l'espace MDE).
   - **Defender for Identity (MDI)** : `https://security.microsoft.com` → *Settings →
     Identities* → crée l'instance ; récupère la **clé d'accès** du capteur (pour P6).

3. **App registration (pour les scripts Graph).**

   > 🤖 **Option AUTOMATISÉE (recommandée, surtout sur mobile)** — au lieu des clics
   > ci-dessous, lance depuis l'hôte :
   > ```bash
   > <venv>/bin/python scripts/bootstrap_app_registration.py <tenant>.onmicrosoft.com --env secrets/lab.env
   > ```
   > Tu entres UN code sur ton téléphone (login Global Admin) ; le script crée
   > l'app + le secret + les 8 permissions + le **consentement admin**, et remplit
   > `secrets/lab.env`. Les étapes manuelles ci-dessous ne servent qu'en repli.

   - Entra admin center → *App registrations → New registration* : nom `lab-graph-automation`,
     comptes = *This org only*. Crée.
   - *Certificates & secrets → New client secret* → copie la **valeur** du secret.
   - *API permissions → Add → Microsoft Graph → Application permissions*, ajoute :
     - `DeviceManagementConfiguration.ReadWrite.All`
     - `DeviceManagementManagedDevices.ReadWrite.All`
     - `DeviceManagementServiceConfig.ReadWrite.All`
     - `Policy.ReadWrite.ConditionalAccess`
     - `Application.Read.All`
     - `Group.ReadWrite.All`
     - `User.ReadWrite.All`   *(50-conditional-access.ps1 CRÉE le compte break-glass → écriture requise, pas seulement User.Read.All)*
   - Clique **Grant admin consent**.
   - Note *Directory (tenant) ID* et *Application (client) ID*.

4. **Remplis les secrets.**
   ```bash
   cp secrets/lab.env.example secrets/lab.env
   # édite : TENANT_ID, GRAPH_CLIENT_ID, GRAPH_CLIENT_SECRET, ONMICROSOFT_DOMAIN
   ```
   Puis **mets à jour** `group_vars/all.yml` → `onmicrosoft_domain:` avec la même valeur
   (le suffixe UPN AD doit matcher le domaine vérifié Entra).

5. **Vérif P0** (pas de `pwsh` sur l'hôte → on passe par le runner **LAB-W11-01**,
   où le module Microsoft.Graph est déjà installé ; les secrets sont injectés par le
   playbook via l'environnement) :
   ```bash
   source secrets/lab.env
   ansible-playbook playbooks/50-run-cloud.yml -e script=lib/graph.ps1
   ```
   → doit afficher `Connected to Graph tenant …`.

6. **Rattrapage UPN** (car `20-dc.yml` a déjà tourné SANS tenant : les users ont un
   UPN `@CHANGEME.onmicrosoft.com` et la forêt n'a pas de suffixe). Renseigne
   `onmicrosoft_domain:` dans `group_vars/all.yml`, puis :
   ```bash
   ansible-playbook playbooks/26-upn-suffix.yml
   ```
   → ajoute le suffixe de forêt + réécrit les 3 UPN vers `<sam>@<tenant>.onmicrosoft.com`.

> 🚀 **Phase cloud en 1 commande** (après P3) : `source secrets/lab.env &&
> ansible-playbook playbooks/50-run-cloud.yml -e script=all` exécute Intune +
> Autopilot + Conditional Access + Defender depuis LAB-W11-01.

---

## P3 — Configurer Entra Connect Sync (semi-interactif)

Le binaire est installé par `30-aadconnect.yml`. La 1ʳᵉ config passe par l'assistant.

1. Connecte-toi à `LAB-AADC` (console VNC ou RDP) en admin de domaine.
2. Lance **Microsoft Entra Connect** → *Customize*.
   - Sign-in : **Password Hash Synchronization**, coche **Enable single sign-on**
     (Seamless SSO).
   - Connect to Entra ID : compte **Global Admin** du tenant.
   - Connect directories : forêt `entra-lab.local`.
   - Domain/OU filtering : **limite à `OU=Corp`**.
   - Identifying users : *userPrincipalName* (les UPN ont le suffixe onmicrosoft grâce à P2).
   - **Device options → Configure Hybrid Azure AD join** : OS Windows 10/11, écrit le SCP dans AD.
   - Termine → laisse la sync initiale se lancer.
3. **Force une sync** puis vérifie :
   ```powershell
   Start-ADSyncSyncCycle -PolicyType Delta
   ```
   Les users de `OU=Corp/Users` doivent apparaître dans Entra (portail → Utilisateurs).
4. Sur `LAB-W11-01` (joint au domaine), après une GPO update + reboot :
   `dsregcmd /status` → `AzureAdJoined : YES` et `DomainJoined : YES`.

---

## P4 — Intune (finalisation) + Autopilot

1. **Lance les scripts Intune** (idempotents) :
   ```bash
   source secrets/lab.env
   pwsh -File cloud/10-intune-compliance.ps1
   pwsh -File cloud/20-intune-config.ps1
   pwsh -File cloud/50-conditional-access.ps1   # créée en report-only
   pwsh -File cloud/60-defender-onboard.ps1
   ```
   (`40-autopilot.ps1` **n'est pas** dans cette liste : voir le point 3.)
2. **App Win32 (7-Zip)** — le packaging `.intunewin` se fait sur une machine Windows :
   suis `cloud/30-win32-app.ps1` (télécharge `IntuneWinAppUtil.exe`, emballe le MSI,
   puis upload via Graph).
3. **Autopilot.**
   a. **Active l'inscription automatique Windows** (une fois) : Intune → *Appareils › Inscription
      › Inscription automatique* → **MDM user scope = Tout**. Sans ça, le service d'enrôlement
      n'est pas provisionné (`windowsAutopilotSettings` = `UnknownError`).
   b. **Crée le profil de déploiement au portail** (Intune → Inscription → *Windows Autopilot ›
      Profils de déploiement*, Entra join / user-driven). ⚠ **Pas** via `40-autopilot.ps1` :
      cette écriture refuse le jeton **app-only** (400 opaque, même payload que le portail) —
      elle exige un jeton délégué. Le script reste comme référence de schéma. Cf. NOTES §7.
   c. **Hash matériel de `LAB-W11-02`.** Sur W11-02 (avant enrôlement), en admin :
   ```powershell
   Install-Script Get-WindowsAutopilotInfo -Force
   Get-WindowsAutopilotInfo -Online          # s'authentifie au tenant, enregistre le hash
   ```
   Assigne le profil Autopilot au device/groupe, puis **reset** W11-02
   (*Settings → Recovery → Reset this PC*) : au reboot, l'OOBE bascule en Autopilot du tenant.
4. Vérifs : `LAB-W11-01` *enrolled* + *compliant* dans Intune ; 7-Zip *Installed*.

---

## P5 — Conditional Access + PIM

1. La policy CA a été créée **en report-only** par `cloud/50-conditional-access.ps1`
   (exiger appareil conforme + MFA, exclure le compte break-glass). Vérifie les
   exclusions dans le portail **avant** de passer *On*.
2. Active PIM : Entra → *Identity Governance → PIM* → rends un rôle (ex. *Intune
   Administrator*) **éligible** pour un user, puis teste l'activation JIT.
3. **Compte break-glass** : crée `breakglass@<tenant>.onmicrosoft.com`, rôle Global
   Admin, **exclu de toutes les CA**, mot de passe long stocké hors-ligne.

---

## P6 — Defender

1. **MDE** : le profil d'onboarding EDR est créé par `cloud/60-defender-onboard.ps1`
   et assigné. Sur `LAB-W11-01`, après application : device visible dans
   `https://security.microsoft.com` → *Assets → Devices*.
2. **MDI** : sur `LAB-DC1`, installe le capteur *Defender for Identity* (télécharge le
   package depuis le portail Defender → *Settings → Identities → Sensors*), utilise la
   **clé d'accès** de P0. Le capteur doit passer *Healthy*.
3. **ASR / baseline** : dans Intune → *Endpoint security*, assigne la baseline Defender
   et les règles ASR aux appareils.

---

## Ordre récapitulatif

`P0 (ce runbook)` → `build-all-vms.sh` → `10-vms` → `20-dc` → `25-domain-join` →
`30-aadconnect` → `P3 (ce runbook)` → `cloud/*.ps1` + `P4` → `P5` → `P6` → `CHECKS.md`.
