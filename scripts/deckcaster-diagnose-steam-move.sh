#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: deckcaster-diagnose-steam-move.sh --appid ID \
       [--steam-root PATH] [--target-library PATH]

Read-only diagnosis for Steam Move Folder and Content file locked failures.
EOF
}

appid=
steam_root=${HOME}/.local/share/Steam
target_library=

while [[ $# -gt 0 ]]; do
  case $1 in
    --appid) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; appid=$2; shift 2 ;;
    --steam-root) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; steam_root=$2; shift 2 ;;
    --target-library) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; target_library=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[[ $appid =~ ^[0-9]+$ ]] || { echo 'A numeric --appid is required.' >&2; exit 2; }
[[ -d $steam_root ]] || { echo "Steam root not found: $steam_root" >&2; exit 1; }
steam_root=$(cd "$steam_root" && pwd -P)
if [[ -n $target_library ]]; then
  [[ -d $target_library ]] || { echo "Target library not found: $target_library" >&2; exit 1; }
  target_library=$(cd "$target_library" && pwd -P)
fi

steamapps=$steam_root/steamapps
log=$steam_root/logs/content_log.txt
vdf=$steamapps/libraryfolders.vdf

declare -a library_roots=("$steam_root")
if [[ -f $vdf ]]; then
  while IFS= read -r library_path; do
    [[ -d $library_path/steamapps ]] || continue
    library_path=$(cd "$library_path" && pwd -P)
    duplicate=0
    for known_root in "${library_roots[@]}"; do
      [[ $known_root == "$library_path" ]] && duplicate=1
    done
    (( duplicate == 0 )) && library_roots+=("$library_path")
  done < <(sed -nE 's/^[[:space:]]*"path"[[:space:]]+"([^"]+)".*/\1/p' "$vdf")
fi

declare -a source_steamapps=()
for library_root in "${library_roots[@]}"; do
  candidate_steamapps=$library_root/steamapps
  [[ -f $candidate_steamapps/appmanifest_${appid}.acf ]] && source_steamapps+=("$candidate_steamapps")
done

echo '## Library mapping'
if [[ -f $vdf ]]; then
  grep -n -F -C 4 "\"$appid\"" "$vdf" || echo "App $appid is absent from libraryfolders.vdf."
else
  echo "Missing: $vdf"
fi

echo
echo '## Source manifest'
if (( ${#source_steamapps[@]} == 0 )); then
  echo "No appmanifest_${appid}.acf was found in the registered library roots."
else
  for source_path in "${source_steamapps[@]}"; do
    ls -l "$source_path/appmanifest_${appid}.acf"
  done
  if (( ${#source_steamapps[@]} > 1 )); then
    echo 'WARNING: multiple source manifests exist; resolve the authoritative library before changing anything.'
  fi
fi

if [[ -n $target_library ]]; then
  echo
  echo '## Target state'
  ls -ld "$target_library" "$target_library/steamapps" 2>&1 || true
  ls -l "$target_library/steamapps/appmanifest_${appid}.acf" 2>&1 || true
  compat=$target_library/steamapps/compatdata
  if [[ -L $compat ]]; then
    printf 'compatdata symlink: %s -> %s\n' "$compat" "$(readlink "$compat")"
    printf 'resolved target: %s\n' "$(readlink -f "$compat")"
  else
    ls -ld "$compat" 2>&1 || true
  fi
  findmnt -no SOURCE,TARGET,FSTYPE,OPTIONS -T "$target_library" 2>/dev/null || true
fi

echo
echo '## Recent content log'
if [[ -f $log ]]; then
  if command -v rg >/dev/null 2>&1; then
    rg -n -i "$appid|content file locked|file locked|can't overwrite|invalid (source|install)" "$log" | tail -n 120 || true
  else
    grep -Ein "$appid|content file locked|file locked|can't overwrite|invalid (source|install)" "$log" | tail -n 120 || true
  fi
else
  echo "Missing: $log"
fi

if [[ -n $target_library && -L $target_library/steamapps/compatdata ]]; then
  resolved=$(readlink -f "$target_library/steamapps/compatdata")
  collision_source=
  for source_path in "${source_steamapps[@]}"; do
    [[ $resolved == "$source_path/compatdata" ]] && collision_source=$source_path
  done
  lock_signature=0
  if [[ -f $log ]] && \
     grep -Ei "compatdata[/\\\\]+${appid}[/\\\\]+config_info" "$log" | \
       grep -Eiq "can't overwrite existing file|content file locked"; then
    lock_signature=1
  fi
  if [[ -n $collision_source && $lock_signature -eq 1 ]]; then
    echo
    echo '## Diagnosis'
    echo 'The destination compatdata link resolves to the source Linux-filesystem compatdata directory.'
    echo 'Steam Move Folder is trying to copy the app prefix onto itself; this is not a normal permission lock.'
    echo 'Do not retry the UI move. Use the transactional migration in references/steam-ntfs.md.'
  elif [[ -n $collision_source ]]; then
    echo
    echo '## Warning'
    echo 'The destination compatdata link resolves to a source library compatdata directory.'
    echo 'This creates a self-copy risk even though the expected config_info lock signature was not found.'
  fi
fi
