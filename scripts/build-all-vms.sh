#!/usr/bin/env bash
# build-all-vms.sh — rend les 4 ISO autounattend puis crée les 4 VMs.
# Prérequis : source secrets/lab.env (LAB_ADMIN_PASSWORD).
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
VM=/mnt/6D33430F1C940A7B/VM
: "${LAB_ADMIN_PASSWORD:?source secrets/lab.env avant tout}"

GW=192.168.100.1
# Sélection d'image par INDEX (robuste, insensible à la langue) :
#   WS2022 eval : 1=Std Core, 2=Std Desktop, 3=DC Core, 4=DC Desktop  -> 2
#   Win11 RETAIL multi-édition (Consumer) : 3=Pro (Home ne peut pas Entra-join)  -> 3
WS2022_IDX=2
WIN11_IDX=3
WS2022_ISO='SERVER_EVAL_x64FRE_fr-fr.iso'
WIN11_ISO='en-us_windows_11_25h2_x64.iso'

mk() {  # name ip dns tpl image_index osiso ram disk mac osvar
  local name="$1" ip="$2" dns="$3" tpl="$4" idx="$5" osiso="$6" ram="$7" disk="$8" mac="$9" osvar="${10}"
  bash "$here/autounattend/build-unattend-iso.sh" "$here/autounattend/$tpl" "$VM/$name-unattend.iso" \
    "hostname=$name" "ip=$ip" "prefix=24" "gateway=$GW" "dns=$dns" \
    "admin_password=$LAB_ADMIN_PASSWORD" "image_index=$idx"
  bash "$here/scripts/make-vm.sh" "$name" "$osiso" "$ram" "$disk" "$mac" "$VM/$name-unattend.iso" "$osvar"
}

# DC1 : DNS = lui-même (127.0.0.1) ; devient serveur DNS
mk LAB-DC1    192.168.100.40 127.0.0.1     ws2022.xml.j2 "$WS2022_IDX" "$WS2022_ISO" 4096 60 52:54:00:e5:40:01 win2k22
# AADC : DNS = DC (.40)
mk LAB-AADC   192.168.100.41 192.168.100.40 ws2022.xml.j2 "$WS2022_IDX" "$WS2022_ISO" 6144 60 52:54:00:e5:41:01 win2k22
# W11-01 : hybrid join → DNS = DC (.40)
# os-variant = win10 (et non win11) pour éviter que libvirt force l'UEFI :
# on installe en BIOS/MBR, checks HW Win11 bypassés via LabConfig.
mk LAB-W11-01 192.168.100.42 192.168.100.40 win11.xml.j2  "$WIN11_IDX"  "$WIN11_ISO"  4096 64 52:54:00:e5:42:01 win10
# W11-02 : cloud-only → DNS = passerelle (.1)
mk LAB-W11-02 192.168.100.43 192.168.100.1  win11.xml.j2  "$WIN11_IDX"  "$WIN11_ISO"  4096 64 52:54:00:e5:43:01 win10

echo
echo "== 4 VMs lancées. L'install Windows unattended tourne (15-40 min). =="
echo "   Suivi console : virt-viewer <nom>   |   WinRM : nc -z 192.168.100.<40..43> 5985"
