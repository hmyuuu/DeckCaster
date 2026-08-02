#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: deckcaster-ntfs-preflight.sh --disk DEVICE \
       --expected-disk-bytes BYTES --expected-disk-guid GUID \
       --linux-data PARTITION --expected-linux-partuuid PARTUUID \
       --windows-ntfs PARTITION --expected-ntfs-bytes BYTES \
       --expected-ntfs-uuid UUID --expected-ntfs-partuuid PARTUUID \
       --expected-ntfs-label LABEL

Read-only, identity-bound post-install NTFS check. The Windows volume must be
physically after Linux, unmounted, and clean for read-write access. Run as root.
EOF
}

disk=
expected_disk_bytes=
expected_disk_guid=
linux_data=
expected_linux_partuuid=
windows_ntfs=
expected_ntfs_bytes=
expected_ntfs_uuid=
expected_ntfs_partuuid=
expected_ntfs_label=

while [[ $# -gt 0 ]]; do
  case $1 in
    --disk) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; disk=$2; shift 2 ;;
    --expected-disk-bytes) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; expected_disk_bytes=$2; shift 2 ;;
    --expected-disk-guid) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; expected_disk_guid=$2; shift 2 ;;
    --linux-data) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; linux_data=$2; shift 2 ;;
    --expected-linux-partuuid) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; expected_linux_partuuid=$2; shift 2 ;;
    --windows-ntfs) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; windows_ntfs=$2; shift 2 ;;
    --expected-ntfs-bytes) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; expected_ntfs_bytes=$2; shift 2 ;;
    --expected-ntfs-uuid) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; expected_ntfs_uuid=$2; shift 2 ;;
    --expected-ntfs-partuuid) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; expected_ntfs_partuuid=$2; shift 2 ;;
    --expected-ntfs-label) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; expected_ntfs_label=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[[ -n $disk && -n $expected_disk_bytes && -n $expected_disk_guid && \
   -n $linux_data && -n $expected_linux_partuuid && -n $windows_ntfs && \
   -n $expected_ntfs_bytes && -n $expected_ntfs_uuid && \
   -n $expected_ntfs_partuuid && -n $expected_ntfs_label ]] || { usage >&2; exit 2; }
[[ $expected_disk_bytes =~ ^[0-9]+$ ]] || { echo 'expected-disk-bytes must be an integer.' >&2; exit 2; }
[[ $expected_ntfs_bytes =~ ^[0-9]+$ ]] || { echo 'expected-ntfs-bytes must be an integer.' >&2; exit 2; }
[[ $(id -u) -eq 0 ]] || { echo 'Run as root so NTFS cleanliness can be proved.' >&2; exit 1; }

for required_command in lsblk findmnt blkid readlink ntfs-3g.probe; do
  command -v "$required_command" >/dev/null 2>&1 || {
    echo "Required command unavailable: $required_command" >&2
    exit 3
  }
done

[[ -b $disk ]] || { echo "Not a block device: $disk" >&2; exit 1; }
[[ -b $linux_data ]] || { echo "Not a block device: $linux_data" >&2; exit 1; }
[[ -b $windows_ntfs ]] || { echo "Not a block device: $windows_ntfs" >&2; exit 1; }

normalize_id() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
disk_real=$(readlink -f "$disk")
linux_real=$(readlink -f "$linux_data")
ntfs_real=$(readlink -f "$windows_ntfs")

actual_disk_bytes=$(lsblk -bdno SIZE "$disk_real" | tr -d ' ')
actual_disk_guid=$(blkid -s PTUUID -o value "$disk_real" 2>/dev/null || true)
[[ $actual_disk_bytes == "$expected_disk_bytes" ]] || {
  echo "Disk byte-size mismatch: expected $expected_disk_bytes, observed $actual_disk_bytes." >&2
  exit 1
}
[[ -n $actual_disk_guid && $(normalize_id "$actual_disk_guid") == $(normalize_id "$expected_disk_guid") ]] || {
  echo "GPT disk GUID mismatch: expected $expected_disk_guid, observed ${actual_disk_guid:-unavailable}." >&2
  exit 1
}

disk_kernel_name=$(lsblk -ndo KNAME "$disk_real")
linux_parent=$(lsblk -ndo PKNAME "$linux_real")
ntfs_parent=$(lsblk -ndo PKNAME "$ntfs_real")
[[ $linux_parent == "$disk_kernel_name" && $ntfs_parent == "$disk_kernel_name" ]] || {
  echo 'Linux and Windows targets are not direct partitions of the asserted disk.' >&2
  exit 1
}

actual_linux_partuuid=$(blkid -s PARTUUID -o value "$linux_real" 2>/dev/null || true)
actual_ntfs_bytes=$(lsblk -bdno SIZE "$ntfs_real" | tr -d ' ')
actual_ntfs_uuid=$(blkid -s UUID -o value "$ntfs_real" 2>/dev/null || true)
actual_ntfs_partuuid=$(blkid -s PARTUUID -o value "$ntfs_real" 2>/dev/null || true)
actual_ntfs_label=$(blkid -s LABEL -o value "$ntfs_real" 2>/dev/null || true)
actual_ntfs_type=$(blkid -s TYPE -o value "$ntfs_real" 2>/dev/null || true)

[[ -n $actual_linux_partuuid && $(normalize_id "$actual_linux_partuuid") == $(normalize_id "$expected_linux_partuuid") ]] || {
  echo 'Linux PARTUUID mismatch.' >&2
  exit 1
}
[[ $actual_ntfs_bytes == "$expected_ntfs_bytes" ]] || { echo 'NTFS byte-size mismatch.' >&2; exit 1; }
[[ -n $actual_ntfs_uuid && $(normalize_id "$actual_ntfs_uuid") == $(normalize_id "$expected_ntfs_uuid") ]] || { echo 'NTFS UUID mismatch.' >&2; exit 1; }
[[ -n $actual_ntfs_partuuid && $(normalize_id "$actual_ntfs_partuuid") == $(normalize_id "$expected_ntfs_partuuid") ]] || { echo 'NTFS PARTUUID mismatch.' >&2; exit 1; }
[[ $actual_ntfs_label == "$expected_ntfs_label" ]] || { echo "NTFS label mismatch: expected $expected_ntfs_label, observed $actual_ntfs_label." >&2; exit 1; }
[[ $actual_ntfs_type == ntfs ]] || { echo "Expected NTFS, observed ${actual_ntfs_type:-unavailable}." >&2; exit 1; }

linux_kernel_name=$(lsblk -ndo KNAME "$linux_real")
ntfs_kernel_name=$(lsblk -ndo KNAME "$ntfs_real")
for extent_file in \
  "/sys/class/block/$linux_kernel_name/start" \
  "/sys/class/block/$linux_kernel_name/size" \
  "/sys/class/block/$ntfs_kernel_name/start" \
  "/sys/class/block/$ntfs_kernel_name/size"; do
  [[ -r $extent_file ]] || { echo "Cannot read physical extent: $extent_file" >&2; exit 3; }
done
linux_start=$(<"/sys/class/block/$linux_kernel_name/start")
linux_sectors=$(<"/sys/class/block/$linux_kernel_name/size")
ntfs_start=$(<"/sys/class/block/$ntfs_kernel_name/start")
ntfs_sectors=$(<"/sys/class/block/$ntfs_kernel_name/size")
[[ $linux_start =~ ^[0-9]+$ && $linux_sectors =~ ^[0-9]+$ && \
   $ntfs_start =~ ^[0-9]+$ && $ntfs_sectors =~ ^[0-9]+$ ]] || {
  echo 'Invalid physical partition extent.' >&2
  exit 3
}
linux_end=$((linux_start + linux_sectors))
ntfs_end=$((ntfs_start + ntfs_sectors))
(( ntfs_start >= linux_end && ntfs_end > ntfs_start )) || {
  echo 'The asserted Windows NTFS partition is not physically after Linux.' >&2
  exit 1
}

ntfs_device_number=$(lsblk -ndo MAJ:MIN "$ntfs_real")
ntfs_mounts=$(findmnt -rn -o MAJ:MIN,SOURCE,TARGET,FSTYPE,OPTIONS | awk -v device_number="$ntfs_device_number" '$1 == device_number')
if [[ -n $ntfs_mounts ]]; then
  printf '%s\n' "$ntfs_mounts" >&2
  echo 'Windows NTFS must be unmounted before the cleanliness probe.' >&2
  exit 1
fi

set +e
ntfs-3g.probe --readwrite "$ntfs_real"
probe_rc=$?
set -e
[[ $probe_rc -eq 0 ]] || {
  echo "Windows NTFS read-write probe failed with status $probe_rc." >&2
  exit 1
}

echo 'Disk, Linux, and NTFS identity assertions: PASS'
echo 'Windows NTFS physical ordering and cleanliness probe: PASS'
lsblk -b -o NAME,PATH,START,SIZE,FSTYPE,LABEL,PARTTYPE,PARTUUID,UUID,MOUNTPOINTS "$linux_real" "$ntfs_real"
