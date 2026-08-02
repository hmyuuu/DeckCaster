#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  deckcaster-steamos-automount.sh status --ntfs-uuid UUID --mountpoint PATH
  deckcaster-steamos-automount.sh install --device DEVICE \
    --expected-ntfs-bytes BYTES --expected-ntfs-uuid UUID \
    --expected-ntfs-partuuid PARTUUID --expected-ntfs-label LABEL \
    --mountpoint PATH --user USER --backup-dir DIR --execute
  deckcaster-steamos-automount.sh audit-upgrade

Run this script on SteamOS. The install command requires root and --execute.
Run the identity-bound deckcaster-ntfs-preflight.sh before install.
EOF
}

die() {
  printf 'deckcaster-steamos-automount: %s\n' "$*" >&2
  exit 1
}

require_value() {
  [[ $# -ge 2 ]] || die "missing value for $1"
}

command_name=${1:-}
[[ -n $command_name ]] || {
  usage
  exit 2
}
if [[ $command_name == -h || $command_name == --help ]]; then
  usage
  exit 0
fi
shift

device=
expected_ntfs_bytes=
expected_ntfs_uuid=
expected_ntfs_partuuid=
expected_ntfs_label=
mountpoint=
expected_user=
backup_dir=
execute=false
declare -a temporary_files=()

cleanup_temporary_files() {
  if (( ${#temporary_files[@]} > 0 )); then
    rm -f "${temporary_files[@]}"
  fi
}
trap cleanup_temporary_files EXIT

while [[ $# -gt 0 ]]; do
  case $1 in
    --device) require_value "$@"; device=$2; shift 2 ;;
    --expected-ntfs-bytes) require_value "$@"; expected_ntfs_bytes=$2; shift 2 ;;
    --expected-ntfs-uuid) require_value "$@"; expected_ntfs_uuid=$2; shift 2 ;;
    --expected-ntfs-partuuid) require_value "$@"; expected_ntfs_partuuid=$2; shift 2 ;;
    --expected-ntfs-label) require_value "$@"; expected_ntfs_label=$2; shift 2 ;;
    --ntfs-uuid) require_value "$@"; expected_ntfs_uuid=$2; shift 2 ;;
    --mountpoint) require_value "$@"; mountpoint=$2; shift 2 ;;
    --user) require_value "$@"; expected_user=$2; shift 2 ;;
    --backup-dir) require_value "$@"; backup_dir=$2; shift 2 ;;
    --execute) execute=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option: $1" ;;
  esac
done

fstab=/etc/fstab
keep_rule=/etc/atomic-update.conf.d/deckcaster-windows-mount.conf
updater_keep_list=/usr/lib/rauc/atomic-update-keep.conf
updater_audit=/usr/lib/holo/holo-sync-var
begin_marker='# BEGIN DECKCASTER WINDOWS STEAM LIBRARY'
end_marker='# END DECKCASTER WINDOWS STEAM LIBRARY'

require_command() {
  command -v "$1" >/dev/null 2>&1 || die "missing command: $1"
}

require_steamos_atomic_update() {
  [[ -r /etc/os-release ]] || die 'missing /etc/os-release'
  local os_id
  os_id=$(. /etc/os-release; printf '%s' "${ID:-}")
  [[ $os_id == steamos ]] || die "expected SteamOS, found ${os_id:-unknown}"
  [[ -r $updater_keep_list ]] || die "missing SteamOS updater keep list: $updater_keep_list"
  [[ -x $updater_audit ]] || die "missing SteamOS updater audit: $updater_audit"
  grep -Fq '/etc/atomic-update.conf.d/*.conf' "$updater_keep_list" || \
    die 'this SteamOS build does not advertise atomic-update keep-list drop-ins'
}

validate_uuid_mountpoint() {
  [[ -n $expected_ntfs_uuid ]] || die 'an NTFS UUID is required'
  [[ $expected_ntfs_uuid =~ ^[[:alnum:]-]+$ ]] || die 'NTFS UUID contains unsupported characters'
  [[ -n $mountpoint ]] || die 'a mountpoint is required'
  [[ $mountpoint == /* ]] || die 'mountpoint must be absolute'
  [[ $mountpoint != *[[:space:]]* ]] || die 'mountpoint must not contain whitespace'
  [[ $mountpoint != / ]] || die 'refusing to use / as the mountpoint'
}

unit_names() {
  require_command systemd-escape
  automount_unit=$(systemd-escape --path --suffix=automount "$mountpoint")
  mount_unit=$(systemd-escape --path --suffix=mount "$mountpoint")
}

status_command() {
  validate_uuid_mountpoint
  unit_names
  printf 'ntfs_uuid=%s\nmountpoint=%s\n' "$expected_ntfs_uuid" "$mountpoint"
  if grep -Fq "UUID=${expected_ntfs_uuid} ${mountpoint} " "$fstab" 2>/dev/null; then
    printf 'fstab_entry=present\n'
  else
    printf 'fstab_entry=missing\n'
  fi
  if grep -Fxq '/etc/fstab' "$keep_rule" 2>/dev/null; then
    printf 'upgrade_keep_rule=present\n'
  else
    printf 'upgrade_keep_rule=missing\n'
  fi
  printf 'automount_unit=%s\nautomount_active=%s\n' \
    "$automount_unit" "$(systemctl is-active "$automount_unit" 2>/dev/null || true)"
  printf 'mount_unit=%s\nmount_active=%s\n' \
    "$mount_unit" "$(systemctl is-active "$mount_unit" 2>/dev/null || true)"
  findmnt -S "/dev/disk/by-uuid/${expected_ntfs_uuid}" 2>/dev/null || true
}

audit_upgrade_command() {
  [[ $(id -u) -eq 0 ]] || die 'run audit-upgrade through sudo so the complete /etc overlay can be inspected'
  require_steamos_atomic_update
  grep -Fxq '/etc/fstab' "$keep_rule" 2>/dev/null || die 'the SteamOS update keep rule does not preserve /etc/fstab'

  local audit_file
  audit_file=$(mktemp /tmp/deckcaster-atomic-update-audit.XXXXXX)
  temporary_files+=("$audit_file")
  "$updater_audit" --dry-run all >"$audit_file" 2>&1 || die 'SteamOS atomic-update dry-run failed'
  grep -Fxq '/fstab' "$audit_file" || die '/etc/fstab is absent from the generated updater include list'
  if grep -Fxq '/etc/fstab' "$audit_file"; then
    die '/etc/fstab would be discarded by a future SteamOS atomic update'
  fi
  printf 'atomic_update_keep_rule=pass\nactive_fstab_discarded=no\n'
  rm -f "$audit_file"
}

require_install_arguments() {
  [[ $execute == true ]] || die 'refusing mutation without --execute'
  [[ $(id -u) -eq 0 ]] || die 'run install through sudo'
  [[ -n $device && -n $expected_ntfs_bytes && -n $expected_ntfs_partuuid && \
     -n $expected_ntfs_label && -n $expected_user && -n $backup_dir ]] || \
    die 'install requires every device identity, --user, and --backup-dir argument'
  [[ $expected_ntfs_bytes =~ ^[0-9]+$ ]] || die 'expected NTFS bytes must be an integer'
  [[ $device == /* ]] || die 'device must be an absolute path'
  [[ $backup_dir == /* ]] || die 'backup directory must be absolute'
  [[ ! -e $backup_dir ]] || die "backup directory already exists: $backup_dir"
  case $backup_dir in
    /run/*|/tmp/*|/var/tmp/*) die 'backup directory must survive reboot' ;;
  esac
  validate_uuid_mountpoint
}

install_command() {
  require_install_arguments
  require_steamos_atomic_update
  for command_name in blkid findmnt getent install lsblk ntfs-3g.probe runuser systemctl; do
    require_command "$command_name"
  done
  unit_names

  [[ -b $device ]] || die "not a block device: $device"
  local device_real actual_bytes actual_uuid actual_partuuid actual_label actual_type backup_parent backup_source
  device_real=$(readlink -f "$device")
  backup_parent=$(dirname "$backup_dir")
  [[ -d $backup_parent ]] || die "backup parent does not exist: $backup_parent"
  case "${backup_dir}/" in
    "${mountpoint}/"*) die 'backup directory must not be inside the NTFS mountpoint' ;;
  esac
  backup_source=$(findmnt -n -o SOURCE -T "$backup_parent" 2>/dev/null || true)
  [[ -n $backup_source ]] || die 'cannot identify the backup parent filesystem'
  [[ $(readlink -f "$backup_source" 2>/dev/null || printf '%s' "$backup_source") != "$device_real" ]] || \
    die 'backup directory resolves to the NTFS target'
  actual_bytes=$(lsblk -bdno SIZE "$device_real" | tr -d ' ')
  actual_uuid=$(blkid -s UUID -o value "$device_real" 2>/dev/null || true)
  actual_partuuid=$(blkid -s PARTUUID -o value "$device_real" 2>/dev/null || true)
  actual_label=$(blkid -s LABEL -o value "$device_real" 2>/dev/null || true)
  actual_type=$(blkid -s TYPE -o value "$device_real" 2>/dev/null || true)
  [[ $actual_bytes == "$expected_ntfs_bytes" ]] || die 'NTFS byte-size mismatch'
  [[ ${actual_uuid,,} == ${expected_ntfs_uuid,,} ]] || die 'NTFS UUID mismatch'
  [[ ${actual_partuuid,,} == ${expected_ntfs_partuuid,,} ]] || die 'NTFS PARTUUID mismatch'
  [[ $actual_label == "$expected_ntfs_label" ]] || die 'NTFS label mismatch'
  [[ $actual_type == ntfs ]] || die "expected NTFS, observed ${actual_type:-unknown}"

  local user_record user_uid user_gid
  user_record=$(getent passwd "$expected_user" || true)
  [[ -n $user_record ]] || die "user does not exist: $expected_user"
  user_uid=$(id -u "$expected_user")
  user_gid=$(id -g "$expected_user")

  local expected_entry legacy_named_entry configuration_present=false
  expected_entry="UUID=${expected_ntfs_uuid} ${mountpoint} ntfs3 rw,nofail,x-systemd.automount,x-systemd.device-timeout=10s,x-systemd.mount-timeout=30s,uid=${user_uid},gid=${user_gid},umask=0077,exec,windows_names,x-gvfs-show 0 0"
  legacy_named_entry=
  if [[ $expected_ntfs_label =~ ^[[:alnum:]_.-]+$ ]]; then
    legacy_named_entry="${expected_entry/x-gvfs-show 0 0/x-gvfs-show,x-gvfs-name=${expected_ntfs_label} 0 0}"
  fi
  if grep -Fq "$begin_marker" "$fstab"; then
    [[ $(grep -Fc "$begin_marker" "$fstab") -eq 1 ]] || die 'duplicate DeckCaster begin markers found'
    [[ $(grep -Fc "$end_marker" "$fstab") -eq 1 ]] || die 'duplicate or missing DeckCaster end marker'
    if ! grep -Fxq "$expected_entry" "$fstab"; then
      [[ -n $legacy_named_entry ]] && grep -Fxq "$legacy_named_entry" "$fstab" || \
        die 'the existing DeckCaster entry differs from the asserted configuration'
    fi
    configuration_present=true
  elif grep -Fq "UUID=${expected_ntfs_uuid}" "$fstab"; then
    die 'an unmanaged fstab entry already references this NTFS UUID'
  fi
  if [[ -e $keep_rule ]] && [[ $(cat "$keep_rule") != '/etc/fstab' ]]; then
    die "refusing to overwrite an unexpected existing keep rule: $keep_rule"
  fi

  if findmnt -rn -S "$device_real" >/dev/null; then
    [[ $configuration_present == true ]] || die 'NTFS is already mounted without the asserted DeckCaster configuration'
  else
    ntfs-3g.probe --readwrite "$device_real" || \
      die 'NTFS is dirty, hibernated, or otherwise unsafe for read-write mounting'
  fi

  install -d -m 0755 "$backup_dir"
  cp -a "$fstab" "$backup_dir/fstab.before"
  if [[ -e $keep_rule ]]; then
    cp -a "$keep_rule" "$backup_dir/keep-rule.before"
  else
    : >"$backup_dir/keep-rule.absent-before"
  fi
  {
    printf 'created_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'device=%s\n' "$device_real"
    printf 'ntfs_bytes=%s\nntfs_uuid=%s\nntfs_partuuid=%s\nntfs_label=%s\n' \
      "$actual_bytes" "$actual_uuid" "$actual_partuuid" "$actual_label"
    printf 'mountpoint=%s\nuser=%s\nuid=%s\ngid=%s\n' \
      "$mountpoint" "$expected_user" "$user_uid" "$user_gid"
  } >"$backup_dir/manifest.txt"

  local fstab_tmp keep_tmp
  fstab_tmp=$(mktemp /etc/.deckcaster-fstab.XXXXXX)
  keep_tmp=$(mktemp /etc/atomic-update.conf.d/.deckcaster-keep.XXXXXX)
  temporary_files+=("$fstab_tmp" "$keep_tmp")

  cp "$fstab" "$fstab_tmp"
  if [[ $configuration_present == false ]]; then
    printf '\n%s\n%s\n%s\n' "$begin_marker" "$expected_entry" "$end_marker" >>"$fstab_tmp"
  fi
  printf '%s\n' '/etc/fstab' >"$keep_tmp"

  local mount_parent
  mount_parent=$(dirname "$mountpoint")
  [[ ! -e $mount_parent || -d $mount_parent ]] || die "mountpoint parent is not a directory: $mount_parent"
  [[ ! -e $mountpoint || -d $mountpoint ]] || die "mountpoint is not a directory: $mountpoint"
  [[ -d $mount_parent ]] || install -d -m 0755 "$mount_parent"
  [[ -d $mountpoint ]] || install -d -m 0755 -o "$expected_user" -g "$user_gid" "$mountpoint"
  findmnt --verify --verbose --tab-file "$fstab_tmp" >/dev/null || die 'candidate fstab validation failed'
  install -m 0644 -o root -g root "$fstab_tmp" "$fstab"
  install -m 0644 -o root -g root "$keep_tmp" "$keep_rule"
  sync

  systemctl daemon-reload
  findmnt --verify --verbose >/dev/null || die 'active fstab validation failed'
  systemctl start "$automount_unit"
  ls "$mountpoint" >/dev/null
  findmnt -rn -S "$device_real" >/dev/null || die 'NTFS did not mount after the automount trigger'
  findmnt -rn -S "$device_real" -o OPTIONS | tr ',' '\n' | grep -Fxq rw || die 'NTFS is not mounted read-write'

  local write_test
  write_test="${mountpoint}/.deckcaster-write-test-$$"
  runuser -u "$expected_user" -- touch "$write_test"
  runuser -u "$expected_user" -- rm -f "$write_test"
  audit_upgrade_command

  cp -a "$fstab" "$backup_dir/fstab.after"
  cp -a "$keep_rule" "$backup_dir/keep-rule.after"
  systemctl status "$automount_unit" --no-pager >"$backup_dir/automount.status.txt"
  findmnt -S "$device_real" >"$backup_dir/windows.findmnt.txt"
  chown -R "$expected_user:$user_gid" "$backup_dir"

  rm -f "$fstab_tmp" "$keep_tmp"
  printf 'backup=%s\nautomount=pass\nwrite_test=pass\nupgrade_audit=pass\n' "$backup_dir"
}

case $command_name in
  status) status_command ;;
  install) install_command ;;
  audit-upgrade) audit_upgrade_command ;;
  *) usage >&2; exit 2 ;;
esac
