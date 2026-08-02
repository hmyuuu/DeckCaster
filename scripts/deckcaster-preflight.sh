#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: deckcaster-preflight.sh --disk DEVICE --expected-disk-bytes BYTES \
       --expected-disk-guid GUID --linux-data PARTITION \
       --expected-linux-uuid UUID --expected-linux-partuuid PARTUUID \
       --target-linux-gib N [--headroom-gib N] [--mountpoint /home]

Read-only identity, capacity, and physical right-edge assertions before shrinking
Linux for dual boot. An offline filesystem check remains mandatory.
EOF
}

disk=
expected_disk_bytes=
expected_disk_guid=
linux_data=
expected_linux_uuid=
expected_linux_partuuid=
target_linux_gib=
mountpoint=/home
headroom_gib=20

while [[ $# -gt 0 ]]; do
  case $1 in
    --disk) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; disk=$2; shift 2 ;;
    --expected-disk-bytes) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; expected_disk_bytes=$2; shift 2 ;;
    --expected-disk-guid) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; expected_disk_guid=$2; shift 2 ;;
    --linux-data) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; linux_data=$2; shift 2 ;;
    --expected-linux-uuid) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; expected_linux_uuid=$2; shift 2 ;;
    --expected-linux-partuuid) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; expected_linux_partuuid=$2; shift 2 ;;
    --target-linux-gib) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; target_linux_gib=$2; shift 2 ;;
    --mountpoint) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; mountpoint=$2; shift 2 ;;
    --headroom-gib) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; headroom_gib=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[[ -n $disk && -n $expected_disk_bytes && -n $expected_disk_guid && \
   -n $linux_data && -n $expected_linux_uuid && -n $expected_linux_partuuid && \
   -n $target_linux_gib ]] || { usage >&2; exit 2; }
[[ $expected_disk_bytes =~ ^[0-9]+$ ]] || { echo 'expected-disk-bytes must be an integer.' >&2; exit 2; }
[[ $target_linux_gib =~ ^[0-9]+$ && $target_linux_gib -gt 0 ]] || { echo 'target-linux-gib must be a positive integer.' >&2; exit 2; }
[[ $headroom_gib =~ ^[0-9]+$ ]] || { echo 'headroom-gib must be an integer.' >&2; exit 2; }

for required_command in lsblk findmnt df blkid readlink; do
  command -v "$required_command" >/dev/null 2>&1 || {
    echo "Required command unavailable: $required_command" >&2
    exit 3
  }
done

[[ -b $disk ]] || { echo "Not a block device: $disk" >&2; exit 1; }
[[ -b $linux_data ]] || { echo "Not a block device: $linux_data" >&2; exit 1; }

disk_real=$(readlink -f "$disk")
linux_data_real=$(readlink -f "$linux_data")
normalize_id() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
actual_disk_bytes=$(lsblk -bdno SIZE "$disk_real" | tr -d ' ')
[[ $actual_disk_bytes == "$expected_disk_bytes" ]] || {
  echo "Disk byte-size mismatch: expected $expected_disk_bytes, observed $actual_disk_bytes." >&2
  exit 1
}
actual_disk_guid=$(blkid -s PTUUID -o value "$disk_real" 2>/dev/null || true)
[[ -n $actual_disk_guid && $(normalize_id "$actual_disk_guid") == $(normalize_id "$expected_disk_guid") ]] || {
  echo "GPT disk GUID mismatch: expected $expected_disk_guid, observed ${actual_disk_guid:-unavailable}." >&2
  exit 1
}

disk_parent=$(lsblk -ndo PKNAME "$linux_data_real")
[[ -n $disk_parent ]] || {
  echo "Could not determine the parent disk for $linux_data." >&2
  exit 1
}
[[ $(readlink -f "/dev/$disk_parent") == "$disk_real" ]] || {
  echo "$linux_data is not a partition of $disk." >&2
  exit 1
}

actual_linux_uuid=$(blkid -s UUID -o value "$linux_data_real" 2>/dev/null || true)
actual_linux_partuuid=$(blkid -s PARTUUID -o value "$linux_data_real" 2>/dev/null || true)
[[ -n $actual_linux_uuid && $(normalize_id "$actual_linux_uuid") == $(normalize_id "$expected_linux_uuid") ]] || {
  echo "Linux filesystem UUID mismatch: expected $expected_linux_uuid, observed ${actual_linux_uuid:-unavailable}." >&2
  exit 1
}
[[ -n $actual_linux_partuuid && $(normalize_id "$actual_linux_partuuid") == $(normalize_id "$expected_linux_partuuid") ]] || {
  echo "Linux PARTUUID mismatch: expected $expected_linux_partuuid, observed ${actual_linux_partuuid:-unavailable}." >&2
  exit 1
}

mounted_source=$(findmnt -n -o SOURCE -T "$mountpoint")
mounted_device_number=$(findmnt -n -o MAJ:MIN -T "$mountpoint")
linux_device_number=$(lsblk -ndo MAJ:MIN "$linux_data_real")
[[ -n $mounted_device_number && $mounted_device_number == "$linux_device_number" ]] || {
  echo "$mountpoint is mounted from $mounted_source, not $linux_data." >&2
  exit 1
}

mount_options=$(findmnt -n -o OPTIONS -T "$mountpoint")
grep -Eq '(^|,)rw(,|$)' <<<"$mount_options" || {
  echo "$mountpoint is not mounted read-write." >&2
  exit 1
}

linux_fstype=$(blkid -s TYPE -o value "$linux_data_real" 2>/dev/null || true)
case $linux_fstype in
  ext4|btrfs) ;;
  xfs) echo 'XFS cannot be shrunk; choose another design.' >&2; exit 1 ;;
  *) echo "Unsupported or unknown shrink filesystem: ${linux_fstype:-unavailable}." >&2; exit 1 ;;
esac

current_linux_bytes=$(lsblk -bdno SIZE "$linux_data_real" | tr -d ' ')
used_bytes=$(df -B1 --output=used "$mountpoint" | tail -n 1 | tr -d ' ')
available_bytes=$(df -B1 --output=avail "$mountpoint" | tail -n 1 | tr -d ' ')
target_bytes=$((target_linux_gib * 1024 * 1024 * 1024))
headroom_bytes=$((headroom_gib * 1024 * 1024 * 1024))
(( target_bytes <= current_linux_bytes )) || {
  echo "Target $target_linux_gib GiB exceeds the current Linux partition." >&2
  exit 1
}
(( used_bytes + headroom_bytes <= target_bytes )) || {
  echo "Target $target_linux_gib GiB cannot hold current use plus $headroom_gib GiB headroom." >&2
  exit 1
}

last_partition=
greatest_end=-1
while read -r partition_path partition_type; do
  [[ $partition_type == part ]] || continue
  partition_kernel_name=$(lsblk -ndo KNAME "$partition_path")
  start_file=/sys/class/block/$partition_kernel_name/start
  size_file=/sys/class/block/$partition_kernel_name/size
  [[ -r $start_file && -r $size_file ]] || {
    echo "Cannot read the physical extent for $partition_path." >&2
    exit 3
  }
  partition_start=$(<"$start_file")
  partition_sectors=$(<"$size_file")
  [[ $partition_start =~ ^[0-9]+$ && $partition_sectors =~ ^[0-9]+$ ]] || {
    echo "Invalid physical extent for $partition_path." >&2
    exit 3
  }
  partition_end=$((partition_start + partition_sectors))
  if (( partition_end > greatest_end )); then
    greatest_end=$partition_end
    last_partition=$partition_path
  fi
done < <(lsblk -nrpo PATH,TYPE "$disk_real")
[[ -n $last_partition && $(readlink -f "$last_partition") == "$linux_data_real" ]] || {
  echo "$linux_data is not the physically final partition; a right-edge-only shrink will not create a safe tail." >&2
  exit 1
}

echo 'Disk and Linux identity assertions: PASS'
echo 'Online capacity and physical right-edge assertions: PASS'
lsblk -b -o NAME,PATH,START,SIZE,FSTYPE,LABEL,PARTTYPE,PARTUUID,UUID,MOUNTPOINTS "$linux_data"
printf 'Current Linux partition bytes: %s\n' "$current_linux_bytes"
printf 'Planned Linux target bytes: %s\n' "$target_bytes"
printf 'Used bytes at %s: %s\n' "$mountpoint" "$used_bytes"
printf 'Available bytes at %s: %s\n' "$mountpoint" "$available_bytes"
printf 'Required post-resize headroom bytes: %s\n' "$headroom_bytes"
echo 'OFFLINE GATE STILL REQUIRED: run the filesystem check and perform the shrink from offline media.'

if command -v efibootmgr >/dev/null 2>&1; then
  echo
  efibootmgr
fi
