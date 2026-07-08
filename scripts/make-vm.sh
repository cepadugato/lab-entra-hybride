#!/usr/bin/env bash
# make-vm.sh <name> <os_iso> <ram_mb> <disk_gb> <mac> <unattend_iso> <os_variant>
# Crée une VM KVM avec install Windows unattended.
# Choix fiabilité : disque SATA + NIC e1000e (pilotes inbox Windows) — pas de
# dépendance aux pilotes virtio au stade WinPE.
set -euo pipefail
NAME="$1"; OSISO="$2"; RAM="$3"; DISK="$4"; MAC="$5"; UNATT="$6"; OSVAR="${7:-win2k22}"
VM=/mnt/6D33430F1C940A7B/VM
ISO=/mnt/6D33430F1C940A7B/ISO

# os-variant : repli si l'entrée n'existe pas dans osinfo
if ! osinfo-query os 2>/dev/null | awk -F'|' '{gsub(/ /,"",$1);print $1}' | grep -qx "$OSVAR"; then
  OSVAR="win2k22"
fi

/usr/bin/qemu-img create -f qcow2 "$VM/$NAME.qcow2" "${DISK}G" >/dev/null

# Plateforme firmware :
#  - Clients Win11 (osvar win10/win11) → q35 + UEFI Secure Boot + vTPM 2.0
#    (exigences matérielles réelles de Windows 11 ; débloque Autopilot, la
#    conformité BitLocker/TPM, l'attestation d'appareil et Windows Hello).
#    Firmware .ms.fd = clés Secure Boot Microsoft déjà enrôlées.
#  - WS2022 (osvar win2k22) → i440fx/BIOS, config éprouvée (DC/AADC).
PLATFORM=()
case "$OSVAR" in
  win11|win10)
    # Firmware Secure-Boot-CAPABLE mais SANS clés enrôlées (VARS vierge = mode
    # Setup, pas d'enforcement) : la VM démarre le média Win11 25H2 (dont le
    # bootloader est signé « Windows UEFI CA 2023 », REJETÉ par les clés MS 2011
    # de OVMF_VARS_4M.ms.fd → « Access Denied »). On garde q35 + UEFI + vTPM 2.0
    # réels : c'est ce dont Autopilot / la conformité / l'attestation ont besoin.
    # (Secure Boot activable plus tard en enrôlant des clés 2023.)
    PLATFORM+=( --machine q35 --features smm.state=on
      --boot "loader=/usr/share/OVMF/OVMF_CODE_4M.secboot.fd,loader.readonly=yes,loader.type=pflash,loader.secure=no,nvram.template=/usr/share/OVMF/OVMF_VARS_4M.fd"
      --tpm "backend.type=emulator,backend.version=2.0,model=tpm-crb" ) ;;
  *)
    PLATFORM+=( --machine pc ) ;;
esac

# Méthode d'install = --cdrom (ISO Windows). L'ISO autounattend est un 2e CD-ROM
# (Windows setup scanne tous les lecteurs pour autounattend.xml). Disque SATA +
# NIC e1000e = pilotes inbox, pas de virtio requis au stade WinPE.
virt-install --name "$NAME" --memory "$RAM" --vcpus 2 \
  --cpu host-passthrough "${PLATFORM[@]}" \
  --disk path="$VM/$NAME.qcow2",bus=sata,format=qcow2 \
  --disk path="$UNATT",device=cdrom \
  --network network=NAT,model=e1000e,mac="$MAC" \
  --os-variant "$OSVAR" \
  --cdrom "$ISO/$OSISO" \
  --graphics vnc,listen=127.0.0.1 \
  --noautoconsole
echo "started $NAME  (RAM=${RAM} disk=${DISK}G mac=${MAC} os=${OSVAR})"
