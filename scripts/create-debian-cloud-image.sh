#!/bin/bash
# Create a Debian 13 (trixie) cloud-init template on Proxmox VE.
#
# ## How to run it
# > ./create-debian-cloud-image.sh -u bobdi -d 10G -m 2048 -s zfsa
#
# Legacy positional style still works:
# > ./create-debian-cloud-image.sh bobdi 10G 2048 zfsa
#
# All options:
#   -u USER        cloud-init user (required)
#   -d DISK        disk size, e.g. 10G or 50G          (default: 10G)
#   -m MB          memory in MB                        (default: 2048)
#   -s STORAGE     Proxmox storage ID for the disk     (default: zfsa)
#   -c CORES       CPU cores                           (default: 2)
#   -v VMID        template VMID                       (default: 9913)
#   -n NAME        template name                       (default: debian13-cloud)
#   -b BRIDGE      network bridge                      (default: vmbr0)
#   -k SSH_PUB     path to authorized pubkey           (default: ~USER/.ssh/id_ed25519.pub)
#   -R             no resize / no virt-customize (fast re-run with cached image)

set -euo pipefail

## ---------------------------------------------------------------- defaults
USER_HOME_NAME=""
HD_SIZE="10G"
MEM="2048"
DISK_STOR="zfsa"
CORES="2"
VMID="9913"
TEMPL_NAME="debian13-cloud"
NET_BRIDGE="vmbr0"
SSH_PUB=""
SKIP_CUSTOMIZE=0

usage() { sed -n '2,20p' "$0"; exit 1; }

## ------------------------------------------------- parse flags or positional
if [[ "${1:-}" == -* ]]; then
    while getopts ":u:d:m:s:c:v:n:b:k:Rh" opt; do
        case "$opt" in
            u) USER_HOME_NAME="$OPTARG" ;;
            d) HD_SIZE="$OPTARG" ;;
            m) MEM="$OPTARG" ;;
            s) DISK_STOR="$OPTARG" ;;
            c) CORES="$OPTARG" ;;
            v) VMID="$OPTARG" ;;
            n) TEMPL_NAME="$OPTARG" ;;
            b) NET_BRIDGE="$OPTARG" ;;
            k) SSH_PUB="$OPTARG" ;;
            R) SKIP_CUSTOMIZE=1 ;;
            *) usage ;;
        esac
    done
elif [[ $# -ge 1 ]]; then
    # positional: user [disk] [mem] [storage]
    USER_HOME_NAME="$1"
    HD_SIZE="${2:-$HD_SIZE}"
    MEM="${3:-$MEM}"
    DISK_STOR="${4:-$DISK_STOR}"
fi

[[ -n "$USER_HOME_NAME" ]] || usage
HOME_USER="/home/$USER_HOME_NAME"
SSH_PUB="${SSH_PUB:-$HOME_USER/.ssh/id_ed25519.pub}"

RELEASE="trixie"
IMG_FILE="debian-13-genericcloud-amd64.qcow2"
BASE_URL="https://cloud.debian.org/images/cloud/$RELEASE/latest"
DOWNLOAD_URL="$BASE_URL/$IMG_FILE"

WORK_DIR="/var/tmp/cloudImage-debian13"
MY_DNS="192.168.20.2"
MY_DOMAIN="ui24.mywire.com"

## ------------------------------------------------------------ sanity checks
[[ $EUID -eq 0 ]] || { echo "ERROR: run as root (needs qm/virt-customize)" >&2; exit 1; }
[[ "$HD_SIZE" =~ ^[0-9]+(\.[0-9]+)?[KMGT]?$ ]] || { echo "ERROR: bad disk size: $HD_SIZE (e.g. 10G)" >&2; exit 1; }
[[ "$MEM" =~ ^[0-9]+$ ]] && (( MEM >= 256 )) || { echo "ERROR: memory must be >= 256 MB" >&2; exit 1; }
[[ "$VMID" =~ ^[0-9]+$ ]] || { echo "ERROR: bad VMID: $VMID" >&2; exit 1; }
command -v qm >/dev/null || { echo "ERROR: not a Proxmox VE host (qm not found)" >&2; exit 1; }
if qm status "$VMID" >/dev/null 2>&1; then
    echo "ERROR: VMID $VMID already exists. Use -v to pick another one." >&2
    exit 1
fi
pvesm status -storage "$DISK_STOR" >/dev/null 2>&1 || { echo "ERROR: storage '$DISK_STOR' not found (pvesm status)" >&2; exit 1; }
[[ -r "$SSH_PUB" ]] || { echo "ERROR: ssh public key not readable: $SSH_PUB (use -k)" >&2; exit 1; }

cleanup_on_error() {
    echo "ERROR: aborted, removing partial VM $VMID" >&2
    qm stop "$VMID" >/dev/null 2>&1 || true
    qm destroy "$VMID" --purge >/dev/null 2>&1 || true
}
trap cleanup_on_error ERR

## ---------------------------------------- Step 1: download (and verify) image
echo "==> Step 1: cloud image"
mkdir -p "$WORK_DIR"
cd "$WORK_DIR"
if [[ ! -f "$IMG_FILE" ]]; then
    echo "downloading $DOWNLOAD_URL"
    wget -q --show-progress -O "$IMG_FILE" "$DOWNLOAD_URL"
    # verify against the published checksums when reachable
    if wget -q -O SHA256SUMS "$BASE_URL/SHA256SUMS"; then
        grep " $IMG_FILE\$" SHA256SUMS | sha256sum --check --status \
            && echo "checksum OK" \
            || { echo "ERROR: checksum mismatch for $IMG_FILE" >&2; exit 1; }
        rm -f SHA256SUMS
    else
        echo "WARNING: could not fetch SHA256SUMS, skipping verification" >&2
    fi
else
    echo "reusing cached $WORK_DIR/$IMG_FILE"
fi

## -------------------------------- Step 2: customize image (guest agent, etc.)
if [[ $SKIP_CUSTOMIZE -eq 0 ]]; then
    echo "==> Step 2: virt-customize (qemu-guest-agent, machine-id)"
    command -v virt-customize >/dev/null || { apt-get update -qq && apt-get install -y -qq libguestfs-tools; }
    virt-customize --no-copy \
        -a "$IMG_FILE" \
        --install qemu-guest-agent \
        --run-command 'truncate -s 0 /etc/machine-id' \
        --run-command 'rm -f /var/lib/cloud/instance /var/lib/cloud/instances/*'
else
    echo "==> Step 2: skipped (-R)"
fi

## ------------------------- Step 3: create VM, attach disk + cloud-init drive
echo "==> Step 3: create VM $VMID '$TEMPL_NAME' on storage $DISK_STOR"
qm create "$VMID" \
    --name "$TEMPL_NAME" \
    --description "Debian 13 cloud-init template ($(date +%F))" \
    --ostype l26 \
    --memory "$MEM" \
    --balloon "$MEM" \
    --cores "$CORES" \
    --cpu host \
    --net0 "virtio,bridge=$NET_BRIDGE,firewall=1" \
    --localtime 1 \
    --nameserver "$MY_DNS" \
    --searchdomain "$MY_DOMAIN"

qm importdisk "$VMID" "$IMG_FILE" "$DISK_STOR"

# virtio-scsi-single + iothread + discard is the best-fit for ZFS/thin storage
qm set "$VMID" \
    --scsihw virtio-scsi-single \
    --scsi0 "$DISK_STOR:vm-$VMID-disk-0,discard=on,ssd=1,iothread=1" \
    --ide2 "$DISK_STOR:cloudinit" \
    --boot order=scsi0 \
    --serial0 socket --vga serial0 \
    --agent enabled=1,fstrim_cloned_disks=1

## --------------------------------- Step 4: cloud-init config + resize + lock
echo "==> Step 4: cloud-init and disk resize to $HD_SIZE"
qm set "$VMID" \
    --ciuser "$USER_HOME_NAME" \
    --ipconfig0 "ip=dhcp,ip6=auto" \
    --sshkey "$SSH_PUB"

qm resize "$VMID" scsi0 "$HD_SIZE"

echo "==> Step 5: convert to template"
qm template "$VMID"
trap - ERR

echo
echo "Done. Template $VMID '$TEMPL_NAME' ready."
echo "Clone it with, e.g.:"
echo "  qm clone $VMID <NEWID> --full --name myvm --storage $DISK_STOR"
echo "  qm set  <NEWID> --ciuser $USER_HOME_NAME --sshkey $SSH_PUB --ipconfig0 ip=dhcp"
echo "  qm resize <NEWID> scsi0 $HD_SIZE && qm start <NEWID>"
