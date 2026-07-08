# État final du lab Entra ID / Intune / Defender

Le lab est **déroulé de bout en bout et validé**. Une seule brique attend un délai côté Microsoft (Autopilot, voir plus bas). Tout le reste tourne — et surtout, **ça marche pour un vrai utilisateur** : un compte créé dans l'AD local se connecte au cloud avec son mot de passe on-prem.

---

## ✅ Socle on-prem

| VM | État |
|----|------|
| **LAB-DC1** (.40) | WS2022 · forêt `entra-lab.local` · **PKI ADCS** (CA `ENTRALAB-LAB-CA`, LDAPS, auto-enrôlement machine prouvé) |
| **LAB-AADC** (.41) | WS2022 · joint au domaine · **Entra Connect Sync** configuré (Express + Password Hash Sync) |
| **LAB-W11-01** (.42) | Win11 Pro · UEFI + vTPM 2.0 · joint au domaine · cert PKI · sert de **runner** cloud |
| **LAB-W11-02** (.43) | Win11 Pro · UEFI + vTPM 2.0 · workgroup (cloud-only/Autopilot) · hash matériel exporté |

Les 4 VMs pilotables par Ansible (WinRM). Console : `virsh domdisplay LAB-<nom>`.

## ✅ Identité hybride (P0–P3)

- **Tenant** `contoso-lab.onmicrosoft.com` (répertoire par défaut d'un compte Azure gratuit) · essai **Microsoft 365 E5** actif (Entra P2 + Intune + Defender).
- **App registration `lab-graph-automation`** : secret + **8 permissions Graph** + consentement admin (jeton app-only vérifié).
- **Entra Connect** : `ADSync` en service, cycle delta 30 min, **3 users on-prem synchronisés** (`jdupont/mlefevre/itadmin`, `onPremisesSyncEnabled=true`).
- **Validé côté utilisateur** : `jdupont` **se connecte à Entra ID avec son mot de passe AD** (Password Hash Sync opérationnel → SSO cloud de bout en bout).

## ✅ Couche cloud (P4–P6)

Déroulée par `ansible-playbook playbooks/50-run-cloud.yml -e script=all` depuis le runner Windows :

- **Intune** : politique de conformité + baseline de configuration.
- **Defender** : profil d'onboarding MDE (EDR).
- **Accès conditionnel** : policy *« appareil conforme + MFA »* en **report-only**, avec **compte break-glass exclu** (le réflexe pour ne jamais se verrouiller dehors).

## ✅ Validation (P7)

Vérifié par WinRM + Graph : ADSync actif, users remontés, Intune provisionné (`GET /deviceManagement` = 200), policies présentes, connexion utilisateur réussie.

---

## ⏳ La seule brique en attente : Autopilot

Le profil de déploiement Autopilot ne se crée pas encore : le POST sur `windowsAutopilotDeploymentProfiles` (beta) renvoie une **erreur backend Intune opaque**. Diagnostic à froid : ce **n'est pas** le payload, ni la version d'API, ni la permission, **ni le contexte d'auth** (un jeton délégué Global Admin échoue à l'identique qu'un jeton app-only). C'est le **service d'enrôlement Windows du tenant, pas encore provisionné** sur un tenant E5 tout neuf (`windowsAutopilotSettings` → `UnknownError`). Délai côté Microsoft (souvent < 24-48 h). À rejouer tel quel ensuite :

```bash
source secrets/lab.env
ansible-playbook playbooks/50-run-cloud.yml -e script=40-autopilot.ps1
```

---

## Mémo commandes

```bash
source secrets/lab.env                                            # charge les secrets
ansible -i inventory/hosts.yml windows -m win_ping                # santé des 4 VMs
ansible -i inventory/hosts.yml LAB-AADC -m win_shell \
  -a 'Start-ADSyncSyncCycle -PolicyType Delta'                    # forcer une synchro
ansible-playbook -i inventory/hosts.yml playbooks/50-run-cloud.yml -e script=all   # (re)dérouler la couche cloud
bash scripts/teardown.sh                                          # détruire les 4 VMs
```

Détail pas-à-pas dans [INSTALLATION.md](INSTALLATION.md) ; exploitation au quotidien dans [UTILISATION.md](UTILISATION.md).
