# Guide d'utilisation

Le lab est monté et la synchro tourne. Voici ce qu'on en fait au quotidien : piloter les postes, vérifier que l'hybride fait son boulot, rejouer une conf, éteindre proprement. Tout se pilote depuis l'hôte Linux — la plupart du temps sans même ouvrir une console Windows.

Prérequis pour tout ce qui suit :

```bash
cd lab-entra-hybride
source secrets/lab.env
```

---

## Atteindre les machines

Les VMs Windows sont administrées **par WinRM** (Ansible), pas en SSH. Un `win_ping` te dit tout de suite si une machine est joignable :

```bash
ansible -i inventory/hosts.yml LAB-DC1 -m win_ping        # pong = OK
ansible -i inventory/hosts.yml windows -m win_ping        # les 4 d'un coup
```

Une commande PowerShell à distance, sans ouvrir de session graphique :

```bash
ansible -i inventory/hosts.yml LAB-AADC -m win_shell -a 'hostname; (Get-CimInstance Win32_ComputerSystem).Domain'
```

> `ping` ICMP qui échoue vers une VM Windows, c'est **normal** : le pare-feu bloque l'écho. Fie-toi à WinRM (port 5985), pas à `ping`.

Besoin du bureau ? `virt-viewer LAB-W11-01` (ou ta console KVM). RDP est ouvert seulement là où tu l'as activé.

---

## L'identité hybride

### Forcer une synchro tout de suite

Entra Connect synchronise en delta toutes les 30 min. Pour ne pas attendre :

```bash
ansible -i inventory/hosts.yml LAB-AADC -m win_shell -a 'Start-ADSyncSyncCycle -PolicyType Delta'
```

Une synchro complète (après avoir changé un filtre, par exemple) :

```bash
ansible -i inventory/hosts.yml LAB-AADC -m win_shell -a 'Start-ADSyncSyncCycle -PolicyType Initial'
```

État du moteur :

```bash
ansible -i inventory/hosts.yml LAB-AADC -m win_shell -a 'Get-ADSyncScheduler | Format-List SyncCycleEnabled,NextSyncCyclePolicyType,StagingModeEnabled'
```

### Vérifier que les users remontent dans le tenant

Un utilisateur créé dans l'AD local doit apparaître dans Entra ID avec `onPremisesSyncEnabled=true`. Un petit appel Graph app-only le confirme :

```bash
TOKEN=$(curl -s -X POST "https://login.microsoftonline.com/$TENANT_ID/oauth2/v2.0/token" \
  -d client_id=$GRAPH_CLIENT_ID -d client_secret=$GRAPH_CLIENT_SECRET \
  -d scope=https://graph.microsoft.com/.default -d grant_type=client_credentials \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["access_token"])')

curl -s "https://graph.microsoft.com/v1.0/users?\$select=userPrincipalName,onPremisesSyncEnabled,onPremisesSamAccountName" \
  -H "Authorization: Bearer $TOKEN" | python3 -m json.tool
```

Tu dois voir tes users on-prem (`jdupont`, `mlefevre`, `itadmin`) avec le flag à `true`, plus le compte de service `Sync_LAB-AADC_...` (normal).

### Ajouter un utilisateur et le voir monter

```bash
ansible -i inventory/hosts.yml LAB-DC1 -m win_shell -a "New-ADUser -Name 'Test Sync' -SamAccountName tsync -UserPrincipalName tsync@<tenant>.onmicrosoft.com -AccountPassword (ConvertTo-SecureString 'P@ssw0rd-Lab!' -AsPlainText -Force) -Enabled \$true"
ansible -i inventory/hosts.yml LAB-AADC -m win_shell -a 'Start-ADSyncSyncCycle -PolicyType Delta'
# attends ~1 min, puis relance la requête Graph ci-dessus : tsync doit apparaître
```

---

## Piloter Intune

Les stratégies sont poussées par les scripts Graph. Rejoue-les à volonté, ils sont **idempotents** (ils vérifient l'existant avant de créer) :

```bash
ansible-playbook -i inventory/hosts.yml playbooks/50-run-cloud.yml -e script=10-intune-compliance.ps1  # politique de conformité
ansible-playbook -i inventory/hosts.yml playbooks/50-run-cloud.yml -e script=20-intune-config.ps1      # profil de configuration
```

Déployer une **application Win32** demande un packaging `.intunewin` (outil `IntuneWinAppUtil` + module `IntuneWin32App`) — c'est pour ça que le script `30` est à part :

```bash
ansible-playbook -i inventory/hosts.yml playbooks/50-run-cloud.yml -e script=30-win32-app.ps1
```

Vérifier qu'Intune est bien provisionné côté tenant (utile juste après l'activation E5) :

```bash
curl -s "https://graph.microsoft.com/v1.0/deviceManagement" -H "Authorization: Bearer $TOKEN" | python3 -m json.tool
# un objet avec un intuneAccountId = Intune est prêt
```

---

## Onboarder un poste dans Defender

```bash
ansible-playbook -i inventory/hosts.yml playbooks/50-run-cloud.yml -e script=60-defender-onboard.ps1
```

Le script pousse le profil de configuration qui inscrit les machines gérées dans Microsoft Defender for Endpoint. Le capteur Defender for Identity, lui, vit sur `LAB-DC1`.

---

## Accès conditionnel

Le script `50` crée une politique **report-only** (« appareil conforme + MFA »), et surtout un **compte break-glass exclu** de la politique — le réflexe de survie pour ne jamais te verrouiller dehors :

```bash
ansible-playbook -i inventory/hosts.yml playbooks/50-run-cloud.yml -e script=50-conditional-access.ps1
```

> Le script crée le break-glass et **affiche son mot de passe une seule fois** dans la sortie. Note-le hors-ligne. Report-only = la politique journalise ce qu'elle *aurait* bloqué sans rien bloquer : parfait pour observer avant de passer en « enforced ».
>
> Si tu tombes sur un `403 required scopes are missing`, c'est que l'app registration n'a pas `Policy.Read.All` — ajoute-la (elle est nécessaire *en plus* de `Policy.ReadWrite.ConditionalAccess`) et rejoue.

---

## Autopilot

`LAB-W11-02` est la VM cloud-only prévue pour Autopilot. Trois morceaux :

- **Activer l'inscription automatique Windows** (une seule fois, par tenant) : Intune → *Appareils › Inscription › Inscription automatique* → **MDM user scope = Tout**. Sans ça le service d'enrôlement n'est pas provisionné et toute création de profil échoue (`windowsAutopilotSettings` = `UnknownError`).
- **Le profil de déploiement** (règles OOBE : jonction Entra, nommage, écrans passés) se crée **au portail** (Intune → Inscription → *Windows Autopilot › Profils de déploiement*). ⚠ Pas en app-only : le script `40-autopilot.ps1` sert de référence de schéma mais son POST est rejeté (400 opaque) — cette écriture exige un jeton **délégué**. Voir [NOTES-TECHNIQUES.md](NOTES-TECHNIQUES.md) §7.
- **Le hash matériel** de la machine, à exporter puis importer dans le tenant. Il est déjà dans `cloud/autopilot/` si tu l'as généré. Sans vTPM, `Get-WindowsAutopilotInfo` sort un hash vide : les clients doivent être en UEFI + vTPM 2.0 (voir l'installation).

---

## Éteindre, rallumer, snapshoter

Les VMs ne sont **pas** en autostart par défaut (choix volontaire). Pour les démarrer :

```bash
for vm in LAB-DC1 LAB-AADC LAB-W11-01 LAB-W11-02; do virsh start $vm; done
```

Ordre conseillé : le **DC en premier** (il porte le DNS), les autres ensuite. Éteindre proprement :

```bash
for vm in LAB-W11-02 LAB-W11-01 LAB-AADC LAB-DC1; do virsh shutdown $vm; done
```

Un instantané avant une manip risquée (disque + mémoire) :

```bash
virsh snapshot-create-as LAB-AADC avant-manip --description "point de restauration" --atomic
virsh snapshot-revert   LAB-AADC avant-manip     # pour revenir en arrière
```

Si tu veux qu'elles remontent toutes seules au boot de l'hôte : `virsh autostart LAB-DC1` (et les autres).

---

## En cas de pépin

- **Une VM ne répond plus en WinRM** → `virsh list --all` (est-elle `running` ?), sinon `virsh start`. Un WS2022 en `shut off` entre deux phases d'install, c'est attendu.
- **La synchro semble figée** → `Get-ADSyncScheduler` : `SyncCycleEnabled` à `False` ou `StagingModeEnabled` à `True` explique tout.
- **Un script cloud renvoie `BadRequest`** → pour **Intune**, le service peut mettre quelques minutes à se provisionner juste après l'activation E5 : attends et rejoue. Pour **Autopilot**, ce n'est PAS un délai — il faut activer l'inscription automatique et créer le profil au portail (voir la section Autopilot ci-dessus + NOTES §7).
- **Besoin de voir l'écran d'une VM** → `virsh screenshot LAB-XX /tmp/x.png` sort un PNG même sans console ouverte.

Les critères de validation « attendu vs obtenu » de chaque phase sont dans [CHECKS.md](CHECKS.md).
