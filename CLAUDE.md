# CLAUDE.md — lab-entra-hybride

Lab hybride Entra ID / Intune / Defender. Socle AD on-prem (KVM) + vrai tenant
M365 Developer E5. Angle **admin réaliste**, pas red team.

## Invariants (priment sur la commodité)

- **Rien dans le home.** Disques VM → `/mnt/6D33430F1C940A7B/VM`, ISO →
  `/mnt/6D33430F1C940A7B/ISO`. Projet sur le disque data.
- **Secrets jamais commités.** Uniquement `secrets/lab.env` (gitignoré). Mots de
  passe en clair tolérés (lab jetable), jamais versionnés.
- **On-prem = Ansible/WinRM ; cloud = PowerShell Graph.** Ne PAS prétendre
  automatiser Entra/Intune/Defender en Ansible (pas de modules sérieux). La config
  initiale d'Entra Connect est **semi-interactive** → runbook, pas « full ansible ».
- **IP statiques.** Le NAT partage le dnsmasq libvirt avec d'autres VMs : pas de
  DHCP Windows. IP hors plage `.128–.254` et hors réservations `.8/.10/.20/.50/.60`.

## Gotchas du poste

- `qemu-img` = **`/usr/bin/qemu-img`** (le `$PATH` pointe le SDK Android — faux).
- `virt-install --machine pc` (i440fx) ; images/PXE Windows ne montent pas le réseau
  en `q35` ici. Disques `bus=virtio`, monter `virtio-win.iso` à l'install.
- DNS : machines de domaine → `192.168.100.40` (DC), qui forwarde vers `.1`.
  `LAB-W11-02` (cloud-only) : DNS = `.1`.
- WinRM du lab : HTTP 5985, NTLM, `AllowUnencrypted=true` (lab uniquement).

## Structure

`playbooks/` (10-vms→20-dc→25-domain-join→30-aadconnect), `cloud/*.ps1` (Graph
idempotent), `autounattend/` (gabarits + build ISO), `scripts/` (virt-install,
teardown), `docs/` (RUNBOOK = étapes manuelles, CHECKS = validation par phase,
specs/, plans/).

## Tests = vérifications d'infra

Pas de pytest. Chaque étape finit par une commande concrète (WinRM répond, DC promu,
sync sain). Voir `docs/CHECKS.md`.
