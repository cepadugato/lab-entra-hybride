# Lab Entra ID / Intune / Defender — hybride réaliste

Lab d'administration IAM/endpoint hybride : un socle **Active Directory on-prem**
(4 VMs KVM) synchronisé vers un **vrai tenant Microsoft 365** (licences **E5**, essai gratuit), avec
**Intune**, **Autopilot** et **Microsoft Defender** déployés bout-à-bout.

Angle : **admin/exploitation réaliste** (pas red team). Le « dur » = fidélité
entreprise + chaîne fonctionnelle complète, rejouable.

> **Ligne de partage.** La moitié on-prem est 100 % locale (libvirt + Ansible/WinRM).
> La moitié Entra/Intune/Defender vit dans le cloud Microsoft et se pilote en
> **PowerShell 7 + Microsoft.Graph** (Ansible n'a pas de modules natifs sérieux
> pour ça). Les étapes irréductiblement interactives sont dans `docs/RUNBOOK.md`.

## Parc

| VM | IP | OS | Rôle |
|---|---|---|---|
| `LAB-DC1`   | .40 | WS 2022 | AD DS + DNS, PDC, (ADCS opt.), capteur Defender for Identity |
| `LAB-AADC`  | .41 | WS 2022 | Serveur membre → Entra Connect Sync v2 |
| `LAB-W11-01`| .42 | Win11 25H2 | Hybrid Entra join + Intune + Defender MDE |
| `LAB-W11-02`| .43 | Win11 25H2 | Cloud-only + Autopilot |

Réseau : libvirt `NAT` (192.168.100.0/24), **IP statiques**, DNS des machines de
domaine → `LAB-DC1` (.40).

## Quickstart

```bash
cp secrets/lab.env.example secrets/lab.env   # puis remplis-le (voir RUNBOOK P0)
source secrets/lab.env

# 1. Build des 4 VMs (install Windows unattended, WinRM activé)
bash scripts/build-all-vms.sh

# 2. On-prem (Ansible/WinRM)
ansible-galaxy collection install ansible.windows community.windows microsoft.ad
ansible-playbook playbooks/10-vms.yml          # joignabilité WinRM
ansible-playbook playbooks/20-dc.yml           # promo DC, AD, GPO, suffixe UPN
ansible-playbook playbooks/25-domain-join.yml  # join AADC + W11-01
ansible-playbook playbooks/30-aadconnect.yml   # install binaire Entra Connect

# 3. Cloud : suis docs/RUNBOOK.md (P0 tenant, P3 config Entra Connect,
#    puis lance cloud/*.ps1 avec pwsh), P4 Autopilot, P6 Defender.
```

## Phases

P0 tenant → P1 VMs → P2 AD → P3 hybride (Entra Connect) → P4 Intune+Autopilot →
P5 Entra CA/PIM → P6 Defender → P7 validation. Critères dans `docs/CHECKS.md`.

## Nettoyage

```bash
bash scripts/teardown.sh   # détruit les 4 VMs + disques ; le tenant se supprime au portail
```

## ⚠ Ce qui nécessite une action manuelle (identité Microsoft)

Créer le tenant M365 (compte Azure + essai E5) + l'app registration Graph, la config initiale d'Entra
Connect, l'activation de l'inscription automatique + la création du profil **Autopilot** au portail
(l'écriture Autopilot refuse l'app-only) avec l'import du hash, et le portail Defender. Le reste est automatisé.
Secrets uniquement dans `secrets/lab.env` (gitignoré) — jamais commités.
