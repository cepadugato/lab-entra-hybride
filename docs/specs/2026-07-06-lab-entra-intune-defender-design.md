# Spec — Lab Entra ID / Intune / Defender hybride réaliste

- **Date** : 2026-07-06
- **Auteur** : Freddy Cordier
- **Statut** : **Spec figé** — prêt pour plan d'implémentation (ADCS/PKI intégré le 2026-07-06)
- **Emplacement projet** : `/mnt/6D33430F1C940A7B/Documents/claude/lab-entra-hybride/` (disque data, **jamais** le home)

## 1. But & périmètre

Monter un **lab d'administration IAM/endpoint hybride réaliste**, orienté métier admin IT/IAM
(pas red team). Un socle **Active Directory on-prem** (KVM local) est synchronisé vers un **vrai
tenant Microsoft 365 Developer E5** (cloud), avec **Intune**, **Windows Autopilot** et **Microsoft
Defender** déployés bout-à-bout.

Le « dur » du lab = **fidélité entreprise** et **chaîne fonctionnelle complète** :
install unattended → AD → Entra Connect (hybrid identity) → hybrid join → enrôlement Intune →
compliance/config → onboarding Defender, le tout **rejouable**.

### Ligne de partage on-prem / cloud (fondamentale)
- **On-prem (100 % local, KVM + ansible)** : DC, serveur Entra Connect, clients Windows, AD, GPO.
- **Cloud (vrai tenant Microsoft, piloté PowerShell Graph)** : Entra ID, Intune, Autopilot, Defender.
  Ansible n'a **pas** de modules natifs sérieux pour Entra/Intune → la config cloud se fait en
  **PowerShell 7 + Microsoft.Graph** (idempotent), invoqué par ansible quand c'est possible.

### Hors périmètre
- Aucune attaque / red team (angle admin réaliste choisi).
- Pas d'hébergement local d'Entra/Intune/Defender (ce sont des SaaS cloud — infaisable en KVM).
- Pas de tenant de production : uniquement le tenant **dev E5 gratuit**, jetable.

## 2. Décisions figées (issues du brainstorming)

| Décision | Choix retenu |
|---|---|
| Tenant | Compte Azure gratuit + essai **Microsoft 365 E5** (Entra P2 + Intune + Defender inclus) |
| Angle | **Admin / exploitation réaliste** (hybrid join, Intune packaging/policies, Autopilot, Defender) |
| Réseau KVM | **NAT partagé** `192.168.100.0/24`, VMs Windows en **IP statiques**, DNS = DC |
| Parc | **Réaliste — 4 VMs** : DC + serveur Entra Connect + 2 clients Win11 (hybrid & cloud-only) |
| Automatisation | **Ansible max** on-prem (install unattended + WinRM + tout) ; cloud = PowerShell Graph |
| Images de base | **Fresh unattended** depuis ISO eval (pas de réutilisation des vieilles VMs) |

## 3. Topologie KVM

Réseau : `NAT` (libvirt, bridge `virbr0`, `192.168.100.1` passerelle, sortie internet OK).
IP **statiques hors plage DHCP** `.128–.254` et hors réservations existantes
(`.8`, `.10`, `.20`, `.50`, `.60`).

| VM | Hostname | IP | OS (ISO) | Rôle | RAM | vCPU | Disque |
|---|---|---|---|---|---|---|---|
| DC | `LAB-DC1` | .40 | WS 2022 eval FR (`SERVER_EVAL_x64FRE_fr-fr.iso`) | AD DS + DNS AD-intégré, PDC, **ADCS Enterprise Root CA**, capteur Defender for Identity | 4 Go | 2 | 60 Go |
| AADC | `LAB-AADC` | .41 | WS 2022 eval FR | Serveur membre → **Entra Connect Sync v2** | 6 Go | 2 | 60 Go |
| Client 1 | `LAB-W11-01` | .42 | Win11 25H2 eval FR (`26200…CLIENTENTERPRISEEVAL…`) | **Hybrid Entra join** + Intune (auto-enroll) + Defender MDE | 4 Go | 2 | 64 Go |
| Client 2 | `LAB-W11-02` | .43 | Win11 25H2 eval FR | **Cloud-only** Entra join + **Autopilot** (hors domaine) | 4 Go | 2 | 64 Go |

- **DNS** : `LAB-DC1`, `LAB-AADC`, `LAB-W11-01` pointent DNS → `192.168.100.40`.
  `LAB-DC1` forwarde vers `192.168.100.1` (internet). `LAB-W11-02` (cloud-only) : DNS = `192.168.100.1`.
- Conventions poste : `--machine pc`, disques `bus=virtio`, `virtio-win.iso` monté à l'install,
  `/usr/bin/qemu-img`. Disques dans `/mnt/6D33430F1C940A7B/VM`, ISO depuis `/mnt/6D33430F1C940A7B/ISO`.
- **Budget** : ≈ 18 Go RAM / 4 VMs sur 53 Go dispo ; disques thin qcow2, < 150 Go sur 476 Go libres.
- Réservation DHCP libvirt optionnelle par MAC pour tracer les VMs (les IP restent fixées côté invité).

## 4. Identité — cœur hybride

- Forêt AD `entra-lab.local` (paramétrable via `group_vars`), niveau fonctionnel WS2016+.
- OUs tiérisées : `T0` (admins), `T1` (serveurs), `T2` (postes/users), + `Users`, `Groups`, `Workstations`.
- Jeu de **users staff** + groupes, un compte **admin de domaine** dédié (hors T2).
- **Suffixe UPN alternatif = `<tenant>.onmicrosoft.com`** ajouté à la forêt, appliqué aux users
  synchronisés → les UPN on-prem matchent un domaine **vérifié** dans Entra (condition du sync propre).
- **Entra Connect Sync v2** sur `LAB-AADC` : **Password Hash Sync** + **Seamless SSO** +
  **hybrid Entra join** (publication du SCP dans AD), périmètre de sync limité à l'OU des users.
- **Compte break-glass** cloud-only dans Entra, exclu des Conditional Access, documenté.

## 4bis. PKI — ADCS (intégré)

- **Enterprise Root CA** installée sur **`LAB-DC1`** (rôle AD CS). Choix lab assumé : CA racine
  d'entreprise intégrée AD (en prod on séparerait une racine offline d'une CA émettrice — hors
  périmètre lab).
- Livrables PKI :
  - **Modèles de certificats** : auto-enrollment **ordinateur** + **utilisateur**, et
    **Kerberos/Domain Controller Authentication** pour activer **LDAPS** sur le DC.
  - **GPO d'auto-enrollment** (ordinateur + utilisateur) appliquée aux OU du domaine.
  - **Publication CRL/AIA** en HTTP interne simple sur `LAB-DC1` (suffisant pour le lab).
- Intérêt dans la chaîne hybride : LDAPS propre, certificats d'appareil/utilisateur distribués
  automatiquement, base saine pour l'authentification par certificat.
- **Option « dur » (stretch, désactivée par défaut — `enable_scep_ndes: false`)** :
  **connecteur SCEP/NDES** sur `LAB-AADC` + **Intune Certificate Connector** → déploiement de
  certificats **aux appareils via Intune (profil SCEP)**. Documenté en runbook, non activé en P4 de base.

## 5. Endpoint & sécurité cloud (contenu « réaliste »)

- **Intune**
  - Auto-enrollment MDM (GPO `Enable automatic MDM enrollment` + scope Entra).
  - **Compliance policy** : BitLocker exigé, Defender actif, version OS minimale.
  - **Configuration profile** baseline (durcissement léger, écran de veille, etc.).
  - **1 app Win32** packagée `.intunewin` (ex. 7-Zip) déployée en `required`.
  - **Windows Update rings** (pilote/broad).
  - **Profil Autopilot** (user-driven) assigné à `LAB-W11-02`.
- **Entra**
  - **Conditional Access** : exiger *appareil conforme* + MFA pour l'accès aux apps.
  - **Named locations**, **PIM** activé sur un rôle admin (ex. Intune Administrator).
- **Defender**
  - Onboarding **MDE** (Defender for Endpoint) poussé **via Intune**.
  - **Defender for Identity** : capteur sur `LAB-DC1`.
  - **Règles ASR** + baseline sécurité Defender via Intune.

## 6. Chaîne d'automatisation

### 6.1 Nœud de contrôle
- L'**hôte** (ansible core 2.16.3 déjà présent).
- Collections requises : `ansible.windows`, `community.windows`, `microsoft.ad`, `community.libvirt`.
- Côté cloud : **PowerShell 7** + modules `Microsoft.Graph`, `WindowsAutopilotIntune`
  (installés sur `LAB-AADC` ou sur l'hôte via `pwsh`).

### 6.2 Install Windows unattended
- `autounattend.xml` par rôle (WS2022 ×1 gabarit, Win11 ×1 gabarit) :
  compte admin local, **WinRM activé** (HTTP lab, ou HTTPS auto-signé), IP statique,
  hostname, pilotes virtio. ISO d'`autounattend` construit et attaché en 2ᵉ CD-ROM.

### 6.3 Playbooks on-prem (rejouables, idempotents)
| Playbook | Rôle |
|---|---|
| `10-vms.yml` | Construit/définit les 4 VMs (virt-install via wrapper), attend WinRM |
| `20-dc.yml` | Promo `LAB-DC1` (`microsoft.ad.domain`), DNS, OUs, users/groupes, suffixe UPN, GPO MDM auto-enroll + SCP |
| `22-adcs.yml` | Installe **ADCS Enterprise Root CA** sur `LAB-DC1`, modèles de certificats, GPO d'auto-enrollment PKI, LDAPS |
| `25-domain-join.yml` | Joint `LAB-AADC` + `LAB-W11-01` au domaine ; `LAB-W11-02` reste hors domaine |
| `30-aadconnect.yml` | Installe Entra Connect en silencieux sur `LAB-AADC` ; **config initiale de sync = runbook** |

### 6.4 Cloud (PowerShell Graph, idempotent)
`cloud/*.ps1` : Conditional Access, compliance, profils de config, app Win32, profil Autopilot,
onboarding Defender. Authentifiés via une **app registration Graph** dédiée (client credentials).
Invoqués par ansible quand faisable, sinon lancés à la main depuis le runbook.

### 6.5 Honnêteté / limite d'automatisation
- L'**install d'Entra Connect** est silencieuse, **mais sa 1ʳᵉ configuration de sync reste
  semi-interactive** (assistant / staging mode) → **étape documentée en runbook**, pas prétendue « full ansible ».
- L'**import du hash matériel Autopilot** et certaines actions portail Defender sont
  documentées manuellement quand l'API Graph ne couvre pas proprement.

## 7. Arborescence projet

```
lab-entra-hybride/
├── README.md                 # vue d'ensemble + quickstart
├── CLAUDE.md                 # consignes projet (conventions, invariants, gotchas)
├── ansible.cfg
├── inventory/hosts.yml       # les 4 hôtes Windows (WinRM)
├── group_vars/               # all.yml (domaine, tenant, IP), windows.yml (WinRM)
├── host_vars/
├── autounattend/             # autounattend WS2022 + Win11 (gabarits Jinja)
├── playbooks/                # 10-vms 20-dc 25-domain-join 30-aadconnect 40-...
├── scripts/                  # wrappers virt-install, build ISO autounattend
├── cloud/                    # *.ps1 Graph : intune, ca, autopilot, defender
├── secrets/                  # lab.env (GITIGNORÉ : tenant, app secret, mots de passe)
└── docs/
    ├── RUNBOOK.md            # tenant + Entra Connect config + Autopilot + Defender (étapes manuelles)
    ├── CHECKS.md             # critères de validation par phase
    └── specs/                # ce document
```

## 8. Phases de montée & critères de validation

| Phase | Contenu | Critère de vérif (`CHECKS.md`) |
|---|---|---|
| **P0** | Bootstrap tenant cloud (guidé) : créer tenant dev E5, vérifier domaine, activer Intune/Defender, créer l'app reg Graph | Login portail OK ; `Connect-MgGraph` avec l'app reg réussit |
| **P1** | Prep hôte : collections ansible, build autounattend, `virt-install` les 4 VMs | 4 VMs joignables en WinRM ; IP statiques correctes |
| **P2** | AD on-prem : promo DC, DNS, OUs, users, GPO, **ADCS Root CA + modèles + auto-enroll + LDAPS** | `LAB-AADC`/`LAB-W11-01` joints ; users visibles ; GPO appliquée ; **CA émet un cert, poste auto-enrollé, LDAPS répond** |
| **P3** | Hybride : Entra Connect (PHS + Seamless SSO + hybrid join), sync | Users on-prem visibles dans Entra ; `LAB-W11-01` = *Hybrid Azure AD joined* |
| **P4** | Intune + Autopilot : auto-enroll, compliance, config, app Win32, profil Autopilot | `LAB-W11-01` *enrolled* + *compliant* ; app Win32 installée ; `LAB-W11-02` passe Autopilot |
| **P5** | Entra sécurité : Conditional Access, PIM, break-glass | CA bloque un appareil non conforme ; élévation PIM testée |
| **P6** | Defender : MDE onboarding, MDI capteur, ASR | `LAB-W11-01` visible dans Defender ; capteur MDI *healthy* sur DC |
| **P7** | Validation globale + doc | `CHECKS.md` tout vert ; RUNBOOK à jour |

## 9. Secrets & sécurité du lab
- `secrets/lab.env` **gitignoré** : domaine tenant, `client_id`/`client_secret` app Graph,
  mots de passe admin local / domaine / DSRM.
- Mots de passe en clair **acceptés (lab jetable)**, jamais commités.
- Aucune donnée réelle / PII. Tenant et VMs destructibles à tout moment.

## 10. Hypothèses & risques
- **Dépendance externe** : le programme M365 Developer peut évoluer/limiter ; le lab exige internet.
- ISO Windows = **eval** (180 j, rearm possible) — suffisant pour un lab.
- Entra Connect config initiale semi-manuelle (cf. §6.5).
- La cohabitation sur le NAT partagé impose des **IP statiques** (pas de DHCP Windows) pour ne pas
  concurrencer le dnsmasq libvirt.

## 11. Nettoyage
- `scripts/teardown.sh` : `virsh destroy`/`undefine --remove-all-storage` des 4 VMs + retrait des
  réservations DHCP éventuelles. Le tenant cloud se supprime côté portail (ou se laisse expirer).

## 12. Points laissés paramétrables
- Nom de forêt (`entra-lab.local` par défaut).
- **ADCS/PKI** sur `LAB-DC1` : **intégré au socle** (cf. §4bis). Seul le stretch **SCEP/NDES + Intune
  Certificate Connector** reste optionnel (`enable_scep_ndes: false` par défaut).
- RAM par VM (valeurs par défaut ci-dessus, ajustables).
