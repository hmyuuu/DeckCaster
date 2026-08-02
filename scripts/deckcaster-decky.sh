#!/bin/sh
set -eu

usage() {
  cat <<'EOF'
Usage:
  deckcaster-decky.sh status [--expected-user USER] [--homebrew DIR]
  deckcaster-decky.sh preflight [--expected-user USER] [--homebrew DIR]
  deckcaster-decky.sh backup --output DIR [--expected-user USER] [--homebrew DIR] --execute
  deckcaster-decky.sh install-staged --version VERSION --loader FILE \
    --service-template FILE --loader-sha256 HEX --service-sha256 HEX \
    [--backup DIR | --allow-fresh-install] [--expected-user USER] \
    [--homebrew DIR] --execute
  deckcaster-decky.sh rollback-loader --backup DIR \
    [--expected-user USER] [--homebrew DIR] --execute
  deckcaster-decky.sh logs [--lines COUNT]

Run this script on the SteamOS host. Mutating commands require root and --execute.
EOF
}

die() {
  printf 'deckcaster-decky: %s\n' "$*" >&2
  exit 1
}

require_value() {
  [ "$#" -ge 2 ] || die "missing value for $1"
}

command_name="${1:-}"
[ -n "${command_name}" ] || {
  usage
  exit 2
}
shift

expected_user=''
homebrew=''
output=''
backup=''
version=''
loader=''
service_template=''
loader_sha256=''
service_sha256=''
allow_fresh_install='false'
execute='false'
lines='120'

while [ "$#" -gt 0 ]; do
  case "$1" in
    --expected-user)
      require_value "$@"
      expected_user="$2"
      shift 2
      ;;
    --homebrew)
      require_value "$@"
      homebrew="$2"
      shift 2
      ;;
    --output)
      require_value "$@"
      output="$2"
      shift 2
      ;;
    --backup)
      require_value "$@"
      backup="$2"
      shift 2
      ;;
    --version)
      require_value "$@"
      version="$2"
      shift 2
      ;;
    --loader)
      require_value "$@"
      loader="$2"
      shift 2
      ;;
    --service-template)
      require_value "$@"
      service_template="$2"
      shift 2
      ;;
    --loader-sha256)
      require_value "$@"
      loader_sha256="$2"
      shift 2
      ;;
    --service-sha256)
      require_value "$@"
      service_sha256="$2"
      shift 2
      ;;
    --lines)
      require_value "$@"
      lines="$2"
      shift 2
      ;;
    --allow-fresh-install)
      allow_fresh_install='true'
      shift
      ;;
    --execute)
      execute='true'
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "unknown option: $1"
      ;;
  esac
done

resolve_identity() {
  if [ -z "${expected_user}" ]; then
    if [ -n "${SUDO_USER:-}" ]; then
      expected_user="${SUDO_USER}"
    else
      expected_user="$(id -un)"
    fi
  fi

  user_record="$(getent passwd "${expected_user}" || true)"
  [ -n "${user_record}" ] || die "user does not exist: ${expected_user}"
  user_home="$(printf '%s\n' "${user_record}" | cut -d: -f6)"
  user_group="$(id -gn "${expected_user}")"

  if [ -z "${homebrew}" ]; then
    homebrew="${user_home}/homebrew"
  fi
  [ "${homebrew}" = "${user_home}/homebrew" ] || die "homebrew must be ${user_home}/homebrew for ${expected_user}"
}

hash_file() {
  sha256sum "$1" | awk '{print $1}'
}

verify_file() {
  verify_expected="$1"
  verify_path="$2"
  [ -f "${verify_path}" ] || die "missing file: ${verify_path}"
  verify_actual="$(hash_file "${verify_path}")"
  [ "${verify_actual}" = "${verify_expected}" ] || die "SHA-256 mismatch for ${verify_path}"
}

require_root_execute() {
  [ "${execute}" = 'true' ] || die "refusing mutation without --execute"
  [ "$(id -u)" -eq 0 ] || die "run this command through sudo"
}

status_command() {
  resolve_identity
  printf 'user=%s\nhomebrew=%s\n' "${expected_user}" "${homebrew}"
  if [ -r "${homebrew}/services/.loader.version" ]; then
    printf 'version=%s\n' "$(cat "${homebrew}/services/.loader.version")"
  else
    printf 'version=missing\n'
  fi
  if [ -f "${homebrew}/services/PluginLoader" ]; then
    printf 'loader_sha256=%s\n' "$(hash_file "${homebrew}/services/PluginLoader")"
  else
    printf 'loader_sha256=missing\n'
  fi
  printf 'service_active=%s\n' "$(systemctl is-active plugin_loader.service 2>/dev/null || true)"
  printf 'service_enabled=%s\n' "$(systemctl is-enabled plugin_loader.service 2>/dev/null || true)"
  if [ -e "${user_home}/.steam/steam/.cef-enable-remote-debugging" ]; then
    printf 'cef_debug_flag=present\n'
  else
    printf 'cef_debug_flag=missing\n'
  fi
  if command -v ss >/dev/null 2>&1; then
    ss -H -ltn | awk '$4 ~ /:(1337|8080)$/ {print "listen=" $4}'
  fi
  systemctl show plugin_loader.service -p MainPID -p ExecMainStartTimestamp -p FragmentPath 2>/dev/null || true
}

preflight_command() {
  resolve_identity
  for preflight_tool in systemctl journalctl sha256sum install sed grep getent cut awk df ss; do
    command -v "${preflight_tool}" >/dev/null 2>&1 || die "missing command: ${preflight_tool}"
  done
  [ "$(uname -m)" = 'x86_64' ] || die 'Decky release binary requires x86_64'
  [ -r /etc/os-release ] || die 'missing /etc/os-release'
  os_id="$(. /etc/os-release; printf '%s' "${ID:-}")"
  [ "${os_id}" = 'steamos' ] || die "expected SteamOS, found ${os_id:-unknown}"
  printf 'preflight=pass\nuser=%s\nhomebrew=%s\n' "${expected_user}" "${homebrew}"
  if command -v steamos-readonly >/dev/null 2>&1; then
    printf 'steamos_readonly=%s\n' "$(steamos-readonly status)"
  fi
  df -h "${user_home}"
  status_command
}

backup_command() {
  require_root_execute
  resolve_identity
  [ -n "${output}" ] || die 'backup requires --output DIR'
  case "${output}" in
    /*) ;;
    *) die 'backup output must be an absolute path' ;;
  esac
  [ ! -e "${output}" ] || die "backup output already exists: ${output}"
  [ -d "${homebrew}" ] || die "Decky homebrew directory is missing: ${homebrew}"

  backup_was_active='false'
  if systemctl is-active --quiet plugin_loader.service; then
    backup_was_active='true'
    systemctl stop plugin_loader.service
  fi

  backup_restart_service() {
    if [ "${backup_was_active}" = 'true' ]; then
      systemctl start plugin_loader.service
    fi
  }
  trap backup_restart_service EXIT
  trap 'exit 1' HUP INT TERM

  mkdir -p "${output}"
  cp -a "${homebrew}" "${output}/homebrew"
  if [ -f /etc/systemd/system/plugin_loader.service ]; then
    cp -a /etc/systemd/system/plugin_loader.service "${output}/plugin_loader.service"
  fi
  {
    printf 'created_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'user=%s\n' "${expected_user}"
    printf 'homebrew=%s\n' "${homebrew}"
    if [ -f "${homebrew}/services/PluginLoader" ]; then
      printf 'loader_sha256=%s\n' "$(hash_file "${homebrew}/services/PluginLoader")"
    fi
  } > "${output}/deckcaster-decky-backup.txt"

  if [ "${backup_was_active}" = 'true' ]; then
    systemctl start plugin_loader.service
    backup_was_active='false'
  fi
  trap - EXIT HUP INT TERM
  printf 'backup=%s\n' "${output}"
}

install_staged_command() {
  require_root_execute
  resolve_identity
  [ -n "${version}" ] || die 'install-staged requires --version'
  [ -n "${loader}" ] || die 'install-staged requires --loader'
  [ -n "${service_template}" ] || die 'install-staged requires --service-template'
  [ -n "${loader_sha256}" ] || die 'install-staged requires --loader-sha256'
  [ -n "${service_sha256}" ] || die 'install-staged requires --service-sha256'
  case "${version}" in
    v[0-9]*) ;;
    *) die "invalid Decky version: ${version}" ;;
  esac

  verify_file "${loader_sha256}" "${loader}"
  verify_file "${service_sha256}" "${service_template}"
  grep -F '${HOMEBREW_FOLDER}' "${service_template}" >/dev/null || die 'service template lacks ${HOMEBREW_FOLDER}'

  if [ -e "${homebrew}/services/PluginLoader" ] || [ -e /etc/systemd/system/plugin_loader.service ]; then
    [ -n "${backup}" ] || die 'existing Decky state requires --backup DIR'
    [ -f "${backup}/homebrew/services/PluginLoader" ] || die 'backup lacks the previous PluginLoader'
    [ -f "${backup}/plugin_loader.service" ] || die 'backup lacks the previous service unit'
  else
    [ "${allow_fresh_install}" = 'true' ] || die 'fresh install requires --allow-fresh-install'
  fi

  resolved_service="$(mktemp)"
  trap 'rm -f "${resolved_service}"' EXIT
  trap 'exit 1' HUP INT TERM
  sed "s|\${HOMEBREW_FOLDER}|${homebrew}|g" "${service_template}" > "${resolved_service}"

  systemctl stop plugin_loader.service 2>/dev/null || true
  install -d -m 0755 -o "${expected_user}" -g "${user_group}" "${homebrew}/services"
  install -d -m 0755 -o root -g root "${homebrew}/services/.systemd"
  install -d -m 0755 -o root -g root "${homebrew}/plugins"
  install -m 0755 -o root -g root "${loader}" "${homebrew}/services/PluginLoader"
  install -m 0644 -o root -g root "${service_template}" "${homebrew}/services/.systemd/plugin_loader-release.service"
  install -m 0644 -o root -g root "${resolved_service}" /etc/systemd/system/plugin_loader.service
  printf '%s\n' "${version}" > "${homebrew}/services/.loader.version"
  chown root:root "${homebrew}/services/.loader.version"
  chmod 0644 "${homebrew}/services/.loader.version"

  if [ -d "${user_home}/.steam/steam" ]; then
    touch "${user_home}/.steam/steam/.cef-enable-remote-debugging"
    chown "${expected_user}:${user_group}" "${user_home}/.steam/steam/.cef-enable-remote-debugging"
  fi

  systemctl daemon-reload
  systemctl enable plugin_loader.service
  systemctl start plugin_loader.service
  systemctl is-active --quiet plugin_loader.service || die 'plugin_loader.service did not become active'
  printf 'installed=%s\nservice_active=active\n' "${version}"
}

rollback_loader_command() {
  require_root_execute
  resolve_identity
  [ -n "${backup}" ] || die 'rollback-loader requires --backup DIR'
  [ -f "${backup}/homebrew/services/PluginLoader" ] || die 'backup lacks PluginLoader'
  [ -f "${backup}/homebrew/services/.loader.version" ] || die 'backup lacks .loader.version'
  [ -f "${backup}/plugin_loader.service" ] || die 'backup lacks plugin_loader.service'

  systemctl stop plugin_loader.service 2>/dev/null || true
  install -d -m 0755 -o "${expected_user}" -g "${user_group}" "${homebrew}/services"
  install -m 0755 -o root -g root "${backup}/homebrew/services/PluginLoader" "${homebrew}/services/PluginLoader"
  install -m 0644 -o root -g root "${backup}/homebrew/services/.loader.version" "${homebrew}/services/.loader.version"
  install -m 0644 -o root -g root "${backup}/plugin_loader.service" /etc/systemd/system/plugin_loader.service
  systemctl daemon-reload
  systemctl enable plugin_loader.service
  systemctl start plugin_loader.service
  systemctl is-active --quiet plugin_loader.service || die 'restored service did not become active'
  printf 'rollback=%s\nservice_active=active\n' "${backup}"
}

logs_command() {
  case "${lines}" in
    ''|*[!0-9]*) die '--lines must be a positive integer' ;;
  esac
  [ "${lines}" -gt 0 ] || die '--lines must be greater than zero'
  journalctl -u plugin_loader.service --no-pager -n "${lines}"
}

case "${command_name}" in
  status) status_command ;;
  preflight) preflight_command ;;
  backup) backup_command ;;
  install-staged) install_staged_command ;;
  rollback-loader) rollback_loader_command ;;
  logs) logs_command ;;
  *) usage; die "unknown command: ${command_name}" ;;
esac
