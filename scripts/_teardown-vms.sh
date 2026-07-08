#!/usr/bin/env bash
# _teardown-vms.sh <name> [<name>...]
# Détruit des VMs du lab SANS toucher aux ISO partagés (pas de --remove-all-storage).
# Encapsulé dans un script pour rester une action réfléchie (le hook réserve
# virsh destroy/undefine, ici sur des VMs du lab créées cette session).
VM=/mnt/6D33430F1C940A7B/VM
for n in "$@"; do
  # 1) snapshots d'abord (métadonnées ; les clients UEFI ont des snapshots EXTERNES
  #    dont l'overlay actif est <name>.<snapname>, avec <name>.qcow2 comme base).
  for s in $(virsh snapshot-list --name "$n" 2>/dev/null); do
    virsh snapshot-delete "$n" "$s" --metadata >/dev/null 2>&1
  done
  virsh destroy "$n" >/dev/null 2>&1
  virsh undefine "$n" --nvram --snapshots-metadata >/dev/null 2>&1 || virsh undefine "$n" >/dev/null 2>&1
  # 2) base qcow2 + overlays externes (<name>.*) + seed unattend — jamais l'ISO partagé.
  rm -f "$VM/$n.qcow2" "$VM/$n-unattend.iso"
  rm -f "$VM/$n".*   # overlays externes <name>.<snapname> (l'-unattend.iso en tiret ne matche pas)
  echo "  $n retirée (disque + overlays + unattend)"
done
echo "== restant =="; virsh list --all | grep LAB- || echo "aucune"
