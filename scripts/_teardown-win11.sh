#!/usr/bin/env bash
# Détruit UNIQUEMENT les 2 VMs clientes Win11 (pour reconstruction en BIOS).
# Lancé par l'opérateur via '!' (le hook réserve virsh destroy/undefine à l'humain).
# ⚠ PAS de --remove-all-storage (supprimerait l'ISO d'install partagé de /ISO).
for n in LAB-W11-01 LAB-W11-02; do
  virsh destroy "$n" >/dev/null 2>&1
  virsh undefine "$n" --nvram >/dev/null 2>&1 || virsh undefine "$n" >/dev/null 2>&1
  rm -f "/mnt/6D33430F1C940A7B/VM/$n.qcow2" "/mnt/6D33430F1C940A7B/VM/$n-unattend.iso"
done
echo "=== restant (attendu : DC1 + AADC seulement) ==="
virsh list --all | grep LAB- || echo "aucune"
