#!/usr/bin/env bash
# teardown.sh — détruit les 4 VMs du lab + leurs disques et ISO unattend.
#
# ⚠ NE JAMAIS utiliser `virsh undefine --remove-all-storage` : ce flag supprime
# TOUS les volumes attachés, Y COMPRIS l'ISO d'installation Windows monté en
# CD-ROM (asset partagé de /ISO). On retire seulement les qcow2 NOMMÉS de la VM.
set -euo pipefail
VM=/mnt/6D33430F1C940A7B/VM
for n in LAB-DC1 LAB-AADC LAB-W11-01 LAB-W11-02; do
  virsh destroy "$n" 2>/dev/null || true
  virsh undefine "$n" --nvram 2>/dev/null || virsh undefine "$n" 2>/dev/null || true
  rm -f "$VM/$n.qcow2" "$VM/$n-unattend.iso"
done
echo "lab détruit (le tenant cloud se supprime au portail M365)."
