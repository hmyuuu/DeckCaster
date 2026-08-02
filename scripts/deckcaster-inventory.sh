#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: deckcaster-inventory.sh --disk DEVICE

Print a read-only SteamOS/Linux handheld inventory. No mutation is used. If raw
disk evidence is unavailable, rerun with elevated read access.
EOF
}

disk=
while [[ $# -gt 0 ]]; do
  case $1 in
    --disk) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; disk=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[[ -n $disk ]] || { usage >&2; exit 2; }
if [[ ! -b $disk ]]; then
  echo "Not a block device: $disk" >&2
  exit 2
fi

echo 'NOTICE: raw inventory contains device and host identifiers; redact it before publication.'

for required_command in lsblk findmnt df blkid; do
  command -v "$required_command" >/dev/null 2>&1 || {
    echo "Required command unavailable: $required_command" >&2
    exit 3
  }
done

incomplete=0

section() { printf '\n## %s\n' "$1"; }
run_if_present() {
  local command_name=$1
  shift
  if command -v "$command_name" >/dev/null 2>&1; then
    "$@" || echo "Probe failed: $command_name"
  else
    echo "Unavailable: $command_name"
  fi
}

section Identity
date --iso-8601=seconds 2>/dev/null || date
hostnamectl 2>/dev/null || hostname
[[ -r /sys/class/dmi/id/product_name ]] && printf 'Product: %s\n' "$(< /sys/class/dmi/id/product_name)"
[[ -r /sys/class/dmi/id/product_version ]] && printf 'Version: %s\n' "$(< /sys/class/dmi/id/product_version)"
grep -E '^(NAME|PRETTY_NAME|VERSION|VERSION_ID|BUILD_ID)=' /etc/os-release 2>/dev/null || true
uname -a

section Disk
lsblk -b -e 7 -o NAME,PATH,MODEL,SERIAL,TRAN,SIZE,TYPE,FSTYPE,LABEL,PARTTYPE,PARTUUID,UUID,MOUNTPOINTS "$disk"
disk_guid=$(blkid -s PTUUID -o value "$disk" 2>/dev/null || true)
if [[ -n $disk_guid ]]; then
  printf 'GPT disk GUID: %s\n' "$disk_guid"
else
  echo 'GPT disk GUID unavailable; inventory is incomplete.'
  incomplete=1
fi

section GPT
if command -v sgdisk >/dev/null 2>&1; then
  sgdisk --print "$disk" 2>&1 || { echo 'sgdisk could not read the GPT without elevated access.'; incomplete=1; }
elif command -v fdisk >/dev/null 2>&1; then
  fdisk -l "$disk" 2>&1 || { echo 'fdisk could not read the disk without elevated access.'; incomplete=1; }
else
  echo 'Neither sgdisk nor fdisk is available.'
  incomplete=1
fi

section Mounts
while IFS= read -r block_path; do
  findmnt -rn -S "$block_path" -o SOURCE,TARGET,FSTYPE,OPTIONS 2>/dev/null || true
done < <(lsblk -nrpo PATH "$disk")
if ! findmnt -no SOURCE,FSTYPE,OPTIONS /home; then
  echo '/home mount evidence unavailable; inventory is incomplete.'
  incomplete=1
fi
if ! df -B1 /home; then
  echo '/home capacity evidence unavailable; inventory is incomplete.'
  incomplete=1
fi

section UEFI
if command -v efibootmgr >/dev/null 2>&1; then
  efibootmgr -v || { echo 'efibootmgr failed; inventory is incomplete.'; incomplete=1; }
else
  echo 'Unavailable: efibootmgr'
  incomplete=1
fi

section Security
if command -v mokutil >/dev/null 2>&1; then
  mokutil --sb-state || { echo 'Secure Boot state unavailable; inventory is incomplete.'; incomplete=1; }
else
  echo 'Unavailable: mokutil; Secure Boot state is required.'
  incomplete=1
fi
run_if_present steamos-readonly steamos-readonly status
run_if_present rpm-ostree rpm-ostree status

section Filesystem-identifiers
if command -v blkid >/dev/null 2>&1; then
  while IFS= read -r block_path; do
    if ! blkid "$block_path" 2>&1; then
      fallback_partuuid=$(lsblk -ndo PARTUUID "$block_path" | tr -d ' ')
      fallback_parttype=$(lsblk -ndo PARTTYPE "$block_path" | tr -d ' ')
      if [[ -n $fallback_partuuid && -n $fallback_parttype ]]; then
        printf '%s: no filesystem signature; PARTUUID="%s" PARTTYPE="%s"\n' \
          "$block_path" "$fallback_partuuid" "$fallback_parttype"
      else
        echo "Identifier probe failed: $block_path"
        incomplete=1
      fi
    fi
  done < <(lsblk -nrpo PATH "$disk")
fi

section Completeness
if (( incomplete == 0 )); then
  echo 'PASS: core disk, GPT, mount, filesystem, and UEFI inventory completed.'
else
  echo 'INCOMPLETE: resolve every message above before planning a mutation.'
  exit 3
fi
