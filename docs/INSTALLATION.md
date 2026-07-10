# Installation

De zéro à un lab hybride qui synchronise vraiment un AD local vers Entra ID, avec Intune et Defender derrière. Compte ~2 h la première fois, dont une bonne moitié à regarder Windows s'installer tout seul.

Ce document part du principe que tu as déjà lu le [README](../README.md) : tu sais qu'il y a une moitié on-prem (libvirt + Ansible) et une moitié cloud (PowerShell + Microsoft.Graph), et que la ligne de partage est assumée.

---

## Prérequis

Sur l'hôte (une station Linux, ici sous KVM/libvirt) :

- **libvirt + qemu-kvm**, `virsh`, `virt-install`, la virtualisation activée dans le BIOS. Vérifie vite fait : `virsh list --all` doit répondre.
- **~18 Go de RAM libres** pour les 4 VMs qui tournent en même temps (2 × WS2022 + 2 × Win11), et **~120 Go de disque** (qcow2 thin, ça ne consomme que ce qui est écrit).
- **Ansible** avec les collections Windows :
  ```bash
  ansible-galaxy collection install ansible.windows community.windows microsoft.ad
  ```
- Les **ISOs** posés au même endroit (le chemin se règle dans `group_vars/all.yml`) :
  - Windows Server 2022 (évaluation fr-fr suffit),
  - Windows 11 — **une ISO retail multi-édition** (`en-us_windows_11_..._x64.iso`), pas l'eval (voir le piège plus bas),
  - `virtio-win.iso` (facultatif, on installe en SATA/e1000e pour éviter d'avoir à charger des pilotes en WinPE).
- Un **réseau libvirt** `NAT` en `192.168.100.0/24` (les IP des VMs sont statiques, hors plage DHCP).

Côté cloud, tu as besoin d'une **identité Microsoft** capable de créer un tenant (voir la phase P0). Rien à installer localement si tu utilises le runner Windows pour lancer les scripts Graph (option détaillée plus loin).

---

## La carte du terrain

Les phases s'enchaînent dans cet ordre, chacune écrit ce que la suivante lit :

```
P1 VMs → P2 AD/PKI → P3 Entra Connect (hybride) → P4 Intune+Autopilot → P5 Accès conditionnel → P6 Defender
                          ↑                              └──────────── couche cloud (Graph) ───────────┘
                    P0 tenant (fait en parallèle, prérequis du cloud)
```

Le parc :

| VM | IP | OS | Rôle |
|---|---|---|---|
| `LAB-DC1` | .40 | WS 2022 | AD DS + DNS + PKI |
| `LAB-AADC` | .41 | WS 2022 | Entra Connect Sync |
| `LAB-W11-01` | .42 | Win11 | Hybrid join + Intune + Defender ; sert aussi de **runner** cloud |
| `LAB-W11-02` | .43 | Win11 | Cloud-only + Autopilot |

---

## 1. Le repo et les secrets

```bash
git clone https://github.com/cepadugato/lab-entra-hybride.git
cd lab-entra-hybride
cp secrets/lab.env.example secrets/lab.env
```

Ouvre `secrets/lab.env` et mets des vrais mots de passe (le fichier est **gitignoré**, il ne partira jamais dans un commit). Les 4 variables cloud (`TENANT_ID`, `GRAPH_CLIENT_ID`, `GRAPH_CLIENT_SECRET`, `ONMICROSOFT_DOMAIN`) restent vides pour l'instant — on les remplit en P0.

Vérifie aussi le plan d'adressage et les chemins d'ISO dans `group_vars/all.yml`.

---

## 2. Construire les 4 VMs (P1)

```bash
source secrets/lab.env
bash scripts/build-all-vms.sh
```

Le script génère les `autounattend.xml`, monte l'ISO d'install + un CD-ROM unattended, et lance l'install Windows sans intervention. Compte 10-20 min par VM.

> **Bon à savoir.** Les VS Server **s'éteignent** (`shut off`) entre deux phases d'install — c'est normal, pas un plantage. Relance-les avec `virsh start LAB-DC1`. Pour diagnostiquer un blocage, `virsh screenshot LAB-DC1 /tmp/x.png` te sort l'écran réel.

Quand tout est fini, WinRM répond sur les 4 :

```bash
ansible-playbook -i inventory/hosts.yml playbooks/10-vms.yml
# attendu : win_ping = pong sur les 4 hôtes
```

---

## 3. Le socle on-prem (P2)

Trois playbooks, dans l'ordre :

```bash
ansible-playbook -i inventory/hosts.yml playbooks/20-dc.yml           # promo DC, forêt, OUs, users, GPO
ansible-playbook -i inventory/hosts.yml playbooks/22-adcs.yml         # PKI (facultatif : enable_adcs)
ansible-playbook -i inventory/hosts.yml playbooks/25-domain-join.yml  # AADC + W11-01 rejoignent le domaine
```

À la fin tu as une forêt `entra-lab.local`, six OUs, trois utilisateurs de démo (`jdupont`, `mlefevre`, `itadmin`), une PKI d'entreprise, et deux machines jointes au domaine. Les critères de validation détaillés sont dans [CHECKS.md](CHECKS.md).

---

## 4. Le tenant cloud (P0)

**Le Microsoft 365 Developer Program (le sandbox E5 gratuit) est mort pour la plupart des gens depuis 2024** : il demande un abonnement Visual Studio actif. Ne perds pas de temps dessus. La voie qui marche :

1. Crée un **compte Azure gratuit** (`azure.microsoft.com/free`) — il accepte un compte Microsoft perso. Son **répertoire par défaut** *est* ton tenant `<nom>.onmicrosoft.com`.
2. Sur `admin.microsoft.com` → **Facturation → Acheter des services**, lance un **essai Microsoft 365 E5** (30 jours, 25 licences, Entra ID P2 + Intune + Defender inclus).
   - ⚠️ L'essai bascule en **payant après 30 jours**. Pour un lab, utilise une **carte à provision limitée** (une virtuelle à quelques euros suffit : la conversion échoue faute de fonds, l'abonnement se désactive tout seul).
3. Crée un **compte Global Admin cloud dédié** `admin@<nom>.onmicrosoft.com` (Microsoft le recommande pour Entra Connect ; évite d'utiliser ton compte perso).
4. Crée l'**app registration Graph** pour les scripts cloud :
   ```bash
   python scripts/bootstrap_app_registration.py <nom>.onmicrosoft.com --env secrets/lab.env
   ```
   Le script fait tout en device-code (un seul code à taper sur `microsoft.com/devicelogin`) : app + 8 permissions + secret + consentement admin, et il écrit `TENANT_ID / GRAPH_CLIENT_ID / GRAPH_CLIENT_SECRET / ONMICROSOFT_DOMAIN` dans `secrets/lab.env`.

Reporte la même valeur `onmicrosoft_domain:` dans `group_vars/all.yml`, puis rattrape les UPN des users de démo (le DC a été promu avant que le tenant existe, donc ils sont encore en `@CHANGEME`) :

```bash
ansible-playbook -i inventory/hosts.yml playbooks/26-upn-suffix.yml
```

---

## 5. Entra Connect (P3) — la partie qui se fait à la main

C'est **la seule étape franchement interactive** : l'assistant Entra Connect exige une connexion Global Admin (avec MFA) qu'aucun script ne fera à ta place. On l'installe par playbook, on lance l'assistant sur la console de `LAB-AADC`.

```bash
ansible-playbook -i inventory/hosts.yml playbooks/30-aadconnect.yml   # pose le binaire, sans le configurer
```

Ensuite, sur le **bureau de LAB-AADC** (`virt-viewer LAB-AADC` ou ta console KVM), lance `C:\Program Files\Microsoft Azure Active Directory Connect\AzureADConnect.exe`.

> **Astuce si tu bosses à travers plusieurs rebonds** (RDP → console KVM) et que taper le mot de passe Windows est pénible : mets la session AADC en **autologon** avant (registre `Winlogon` : `AutoAdminLogon=1` + `DefaultUserName`/`DefaultPassword`/`DefaultDomainName`). Tu arrives direct sur le bureau, sans rien taper.

### 5.1 — TLS 1.2 d'abord, sinon l'assistant refuse

Au premier lancement, tu tombes probablement là-dessus :

![Erreur TLS 1.2](img/entra-connect-01-tls-error.png)

C'est un prérequis d'Entra Connect. Active TLS 1.2 côté .NET **et** SChannel, puis redémarre :

```powershell
foreach ($r in "HKLM:\SOFTWARE\Microsoft\.NETFramework\v4.0.30319",
               "HKLM:\SOFTWARE\WOW6432Node\Microsoft\.NETFramework\v4.0.30319") {
  New-ItemProperty $r SchUseStrongCrypto 1 -Type DWord -Force | Out-Null
  New-ItemProperty $r SystemDefaultTlsVersions 1 -Type DWord -Force | Out-Null
}
$b = "HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols\TLS 1.2"
foreach ($role in "Server","Client") {
  New-Item "$b\$role" -Force | Out-Null
  New-ItemProperty "$b\$role" Enabled 1 -Type DWord -Force | Out-Null
  New-ItemProperty "$b\$role" DisabledByDefault 0 -Type DWord -Force | Out-Null
}
Restart-Computer -Force
```

Relance l'assistant : cette fois tu arrives sur l'accueil (les conditions sont déjà cochées).

![Bienvenue](img/entra-connect-02-welcome.png)

### 5.2 — Configuration rapide

Prends **« Configuration rapide »** (express) : synchro d'identité + synchro de hachage de mot de passe + synchro initiale, c'est exactement ce qu'on veut pour un lab à forêt unique.

![Configuration rapide](img/entra-connect-03-express.png)

L'assistant t'avertit que `entra-lab.local` **n'est pas un domaine routable**. C'est attendu : on a déjà basculé les UPN des users en `@<tenant>.onmicrosoft.com`, ils remonteront très bien. Clique le bouton **gris « Utiliser la configuration rapide »** (pas le vert « Personnaliser »).

### 5.3 — Les deux connexions

D'abord le **tenant** — c'est ici le fameux MFA que personne ne peut faire à ta place :

![Connexion à Entra ID](img/entra-connect-04-signin-aad.png)

Puis l'**Enterprise Admin on-prem** (`ENTRALAB\Administrateur`), qui sert à créer le compte de service de synchro :

![Connexion AD DS](img/entra-connect-05-adds-creds.png)

### 5.4 — Suffixes UPN non vérifiés

Le tableau montre tes suffixes en « Non ajouté » (le domaine réel est masqué ici) :

![Suffixes UPN](img/entra-connect-06-upn-suffix.png)

Coche **« Continuer sans faire correspondre tous les suffixes UPN à des domaines vérifiés »** puis **Suivant**. Pour un lab sur `.onmicrosoft.com` c'est sans conséquence.

### 5.5 — Installer

Laisse coché *« Démarrer le processus de synchronisation »* et clique **Installer**. Quelques minutes plus tard, l'assistant se ferme et te rend un bureau propre :

![Terminé](img/entra-connect-07-done.png)

Vérifie côté serveur que la synchro tourne :

```powershell
Get-Service ADSync                       # doit être Running
(Get-ADSyncScheduler).SyncCycleEnabled   # doit être True (cycle delta toutes les 30 min)
```

Et côté tenant, tes trois users doivent être remontés (`onPremisesSyncEnabled=true`). À partir de là, **l'hybride est vivant.**

---

## 6. La couche cloud (P4 à P6)

Une fois les licences E5 actives, tout le reste est automatisé. Les scripts Graph tournent depuis **LAB-W11-01** (le module Microsoft.Graph y est préinstallé), les secrets passent par l'environnement — jamais sur la ligne de commande :

```bash
source secrets/lab.env
ansible-playbook -i inventory/hosts.yml playbooks/50-run-cloud.yml -e script=all
```

`all` enchaîne : conformité Intune (`10`) → configuration Intune (`20`) → accès conditionnel report-only (`50`) → onboarding Defender (`60`). Sont **à part** : le packaging d'app Win32 (`30`, voir la doc utilisateur) et le profil **Autopilot** (`40`) — ce dernier ne passe pas en app-only (voir le piège plus bas), il se crée au portail.

Tu peux aussi lancer un script isolé :

```bash
ansible-playbook -i inventory/hosts.yml playbooks/50-run-cloud.yml -e script=60-defender-onboard.ps1
```

---

## Les pièges qui font perdre du temps (lus au prix fort)

- **Le Dev Program est mort** → compte Azure gratuit + essai E5. Déjà dit plus haut, mais ça vaut le rappel : c'est le premier mur.
- **`--remove-all-storage` de `virsh undefine` efface aussi l'ISO montée en CD-ROM** si elle est partagée. Le teardown du repo ne retire que le `.qcow2` et le seed unattended de la VM — ne bricole pas un `undefine --remove-all-storage` à la main sur une VM qui a une ISO partagée.
- **Win11 force l'UEFI (OVMF) sous libvirt** avec un autounattend MBR → tu tombes dans un shell UEFI. Le `make-vm.sh` du repo force `--machine pc` (BIOS/MBR) pour contourner. Les clients passent en `q35 + UEFI + vTPM 2.0` seulement si tu veux Autopilot/BitLocker (sinon `TpmPresent=False` et le hash Autopilot est vide).
- **ISO Win11 : prends la retail multi-édition**, pas l'eval (qui a disparu). Double piège dans l'autounattend : la passe *windowsPE* doit être en **en-US** (pas de pack fr-FR dans ce WinPE), et il faut la **clé générique KMS Pro** pour court-circuiter la page « Product key » (index 3 = Win11 Pro ; Home ne peut pas rejoindre Entra ID).
- **Autopilot ne se crée PAS en API app-only.** Le POST (`windowsAutopilotDeploymentProfiles`, endpoint **beta** — le segment n'existe pas en v1.0) renvoie une erreur backend opaque **même avec un payload identique à celui que le portail crée avec succès**. Deux causes empilées : (1) le service d'enrôlement n'est provisionné que lorsqu'on active l'**inscription automatique Windows** (Intune → Inscription → *MDM user scope = Tout*) ; (2) l'écriture Autopilot **exige un jeton délégué**, pas application. → Active l'inscription auto, puis crée le profil **au portail**. Détail dans [NOTES-TECHNIQUES.md](NOTES-TECHNIQUES.md) §7.
- **Gérer l'accès conditionnel en app-only demande `Policy.Read.All` EN PLUS de `Policy.ReadWrite.ConditionalAccess`** — sinon 403 « required scopes are missing » à la lecture *et* à la création. À ajouter à l'app registration si tu veux que le script `50` passe.
- **L'app ne peut pas lire `subscribedSkus`** (il lui manque `Organization.Read.All`) : ne te fie pas à un « 0 licence » renvoyé par ce endpoint, c'est un faux négatif. Sonde plutôt `GET /deviceManagement` (200 = Intune provisionné).

---

## Nettoyage

```bash
bash scripts/teardown.sh   # détruit les 4 VMs + leurs disques
```

Le tenant, lui, se supprime depuis le portail Azure/M365 quand tu n'en as plus besoin (ou se désactive tout seul à la fin de l'essai).
