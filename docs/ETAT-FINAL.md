# État final du lab Entra ID / Intune / Defender — 2026-07-07

Résumé de ce qui est **fait** (et vérifié) et des **2 seules étapes** qui restent —
elles exigent un écran + ta connexion Microsoft avec MFA, donc **impossibles à
automatiser** (le MFA est fait exprès pour ça). Tout le reste est prêt et rejouable.

---

## ✅ FAIT & VÉRIFIÉ

### Socle on-prem (100 %)
| VM | État |
|----|------|
| **LAB-DC1** (192.168.100.40) | WS2022 · forêt `entra-lab.local` · **PKI ADCS** (CA `ENTRALAB-LAB-CA`, LDAPS, auto-enrôlement machine prouvé) |
| **LAB-AADC** (192.168.100.41) | WS2022 · joint au domaine · **Entra Connect Sync 2.4.129 installé** · accès cloud OK |
| **LAB-W11-01** (192.168.100.42) | **Win11 Pro · UEFI + vTPM 2.0** · joint au domaine · cert PKI |
| **LAB-W11-02** (192.168.100.43) | **Win11 Pro · UEFI + vTPM 2.0** · workgroup (Autopilot) · hash matériel exporté |

- Les 4 VMs : **WinRM OK** (pilotables par Ansible), snapshot `socle-onprem-2026-07-07`, **pas d'autostart**.
- Accès console : `virsh domdisplay LAB-<nom>` (VNC sur 127.0.0.1) ou RDP une fois activé.

### Identité cloud (P0 — 100 %)
- **Tenant** : `contoso-lab.onmicrosoft.com` (répertoire par défaut du compte Azure, crédit 150 $).
- **Tenant ID** : `00000000-0000-0000-0000-000000000000`.
- **App registration `lab-graph-automation`** créée automatiquement (device-code) : secret + **7 permissions Graph** + **consentement admin**. Jeton app-only **vérifié** (`Connected to Graph tenant`).
- **`secrets/lab.env`** rempli (les 4 valeurs cloud). `group_vars/all.yml` → `onmicrosoft_domain` renseigné.
- **UPN rattrapés** : suffixe de forêt ajouté + `jdupont/mlefevre/itadmin` repassés en `@contoso-lab.onmicrosoft.com`.

---

## ⏳ CE QU'IL RESTE — 2 étapes, sur un ORDINATEUR (pas le téléphone)

### Étape 1 — Config Entra Connect (fait apparaître tes users AD dans le cloud)
Marche **sans licence**. ~5 min. Sur un PC :
1. Prends la main sur **LAB-AADC** : depuis l'hôte `virt-viewer LAB-AADC` (ou active le RDP et connecte-toi à `192.168.100.41` en `ENTRALAB\Administrateur`).
2. Lance **Microsoft Entra Connect** (icône bureau) → **Customize**.
   - Sign-in : **Password Hash Synchronization** + coche **Enable single sign-on**.
   - **Connect to Entra ID** : connecte-toi avec **ton compte Global Admin** (`contoso-lab.onmicrosoft.com`) — **c'est ICI le MFA** que je ne peux pas faire à ta place.
   - Connect directories : forêt `entra-lab.local` (compte `ENTRALAB\Administrateur`).
   - Domain/OU filtering : **coche seulement `OU=Corp`**.
   - Identifying users : *userPrincipalName* (les UPN sont déjà au bon suffixe).
   - **Device options → Hybrid Azure AD join** (Win10/11).
   - Termine → sync initiale.
3. Vérif (sur AADC) : `Start-ADSyncSyncCycle -PolicyType Delta` → tes 3 users apparaissent dans le portail Entra → *Utilisateurs*.

### Étape 2 — Licences d'essai (débloque Intune / Conditional Access / Defender)
Le tenant nu n'a pas Intune/P2 (testé : l'API Intune répond « non provisionné »). Sur `admin.microsoft.com` :
1. **Billing → Purchase services**.
2. **Enterprise Mobility + Security E5** → *Start free trial* (= Intune + Entra P2).
3. **Microsoft 365 E5** (ou **Microsoft Defender**) → *Start free trial*.

Puis **je fais tout le reste en une commande** (côté hôte) :
```bash
cd /mnt/6D33430F1C940A7B/Documents/claude/lab-entra-hybride && source secrets/lab.env
ansible-playbook playbooks/50-run-cloud.yml -e script=all
```
→ conformité + baseline + **Autopilot** + **Conditional Access** (report-only) + **Defender**.
Je peux aussi assigner les licences aux 3 users automatiquement (Graph, permission déjà accordée).

---

## Commandes turnkey (mémo)
```bash
source secrets/lab.env                                                  # charge les secrets
ansible-playbook playbooks/50-run-cloud.yml -e script=lib/graph.ps1     # test jeton Graph
ansible-playbook playbooks/26-upn-suffix.yml                            # (déjà joué) rattrapage UPN
ansible-playbook playbooks/50-run-cloud.yml -e script=all               # phase Intune/Defender (après licences)
ansible windows -m ansible.windows.win_ping                            # santé des 4 VMs
```

> Recréer une VM depuis zéro : `scripts/build-one.sh {dc1|aadc|w11-01|w11-02}` (les clients
> Win11 repartent en UEFI+vTPM, la touche « Press any key » est envoyée automatiquement).
