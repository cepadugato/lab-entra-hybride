#!/usr/bin/env bash
# build-one.sh <role>   —  (re)construit UNE seule VM du lab sans toucher aux autres.
# role ∈ { dc1 | aadc | w11-01 | w11-02 }
# Prérequis : source secrets/lab.env  (LAB_ADMIN_PASSWORD).
# NB : si une VM du même nom est DÉFINIE, la détruire d'abord (hook garde-fou →
#      à lancer par l'humain) :  virsh destroy <NAME>; virsh undefine <NAME> --nvram
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
VM=/mnt/6D33430F1C940A7B/VM
: "${LAB_ADMIN_PASSWORD:?source secrets/lab.env avant tout}"

GW=192.168.100.1
WS2022_ISO='SERVER_EVAL_x64FRE_fr-fr.iso'
# ⚠ ISO client Win11 (ré)à-déposer dans ISO/ si absent (a disparu le 2026-07-06) :
WIN11_ISO='en-us_windows_11_25h2_x64.iso'   # média RETAIL multi-édition (Consumer, en-US)
WS2022_IDX=2   # 2 = Standard (expérience de bureau)
WIN11_IDX=3    # 3 = Windows 11 Pro (Entra-join/Intune/Defender ; Home ne peut pas) — cf. install.esd

case "${1:-}" in
  dc1)    NAME=LAB-DC1;    IP=192.168.100.40; DNS=127.0.0.1;      TPL=ws2022.xml.j2; IDX=$WS2022_IDX; ISO=$WS2022_ISO; RAM=4096; DISK=60; MAC=52:54:00:e5:40:01; OSV=win2k22 ;;
  aadc)   NAME=LAB-AADC;   IP=192.168.100.41; DNS=192.168.100.40; TPL=ws2022.xml.j2; IDX=$WS2022_IDX; ISO=$WS2022_ISO; RAM=6144; DISK=60; MAC=52:54:00:e5:41:01; OSV=win2k22 ;;
  w11-01) NAME=LAB-W11-01; IP=192.168.100.42; DNS=192.168.100.40; TPL=win11.xml.j2;  IDX=$WIN11_IDX;  ISO=$WIN11_ISO;  RAM=4096; DISK=64; MAC=52:54:00:e5:42:01; OSV=win10 ;;
  w11-02) NAME=LAB-W11-02; IP=192.168.100.43; DNS=192.168.100.1;  TPL=win11.xml.j2;  IDX=$WIN11_IDX;  ISO=$WIN11_ISO;  RAM=4096; DISK=64; MAC=52:54:00:e5:43:01; OSV=win10 ;;
  *) echo "usage: build-one.sh {dc1|aadc|w11-01|w11-02}" >&2; exit 2 ;;
esac

if [ ! -f "$VM/../ISO/$ISO" ] && [ ! -f "/mnt/6D33430F1C940A7B/ISO/$ISO" ]; then
  echo "ERREUR : ISO d'install introuvable : $ISO (à déposer dans /mnt/6D33430F1C940A7B/ISO/)" >&2
  exit 3
fi

echo ">> $NAME : rendu de l'ISO autounattend"
bash "$here/autounattend/build-unattend-iso.sh" "$here/autounattend/$TPL" "$VM/$NAME-unattend.iso" \
  "hostname=$NAME" "ip=$IP" "prefix=24" "gateway=$GW" "dns=$DNS" \
  "admin_password=$LAB_ADMIN_PASSWORD" "image_index=$IDX"

echo ">> $NAME : virt-install"
bash "$here/scripts/make-vm.sh" "$NAME" "$ISO" "$RAM" "$DISK" "$MAC" "$VM/$NAME-unattend.iso" "$OSV"

# Clients Win11 (UEFI) : le média affiche « Press any key to boot from CD or DVD »
# au 1er démarrage (disque vide). En headless, personne n'appuie → le boot
# échoue. On envoie des ENTER densément pour couvrir POST(~5-8s)+prompt(~5s).
# Aux redémarrages suivants le disque GPT est amorçable → le prompt expire et
# tombe sur le disque tout seul (pas de touche requise).
case "$OSV" in
  win11|win10)
    echo ">> $NAME : envoi d'ENTER pour passer « Press any key to boot from CD »…"
    for _ in $(seq 1 24); do virsh send-key "$NAME" --codeset linux 28 >/dev/null 2>&1; sleep 1; done
    ;;
esac
echo ">> $NAME lancée. Install unattended en cours (WS2022 ~15 min / Win11 ~20-40 min)."
echo "   Suivi WinRM :  ansible $NAME -i inventory/hosts.yml -m ansible.windows.win_ping"
