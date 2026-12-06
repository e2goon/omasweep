#!/usr/bin/env bash

TARGET_IDS=()
declare -A T_SECTION T_TIER T_SUDO T_LABEL T_NOTE T_BUSY T_PATHS
declare -A R_BYTES R_STATUS R_NOTE R_TIER R_SUDO
SCANNED=()
BEFORE_SCAN=()

OMS_PACMAN_KEEP=${OMS_PACMAN_KEEP:-2}
OMS_JOURNAL_KEEP=${OMS_JOURNAL_KEEP:-4weeks}
OMS_STALE_DAYS=${OMS_STALE_DAYS:-30}
OMS_PROJECT_DIRS=${OMS_PROJECT_DIRS:-"$HOME/Projects:$HOME/projects:$HOME/Code:$HOME/code:$HOME/src:$HOME/dev:$HOME/Work:$HOME/work"}

validate_settings() {
  [[ $OMS_STALE_DAYS =~ ^[0-9]+$ ]] || die "OMS_STALE_DAYS must be a whole number of days, got '$OMS_STALE_DAYS'"
  [[ $OMS_PACMAN_KEEP =~ ^[0-9]+$ ]] || die "OMS_PACMAN_KEEP must be a whole number, got '$OMS_PACMAN_KEEP'"
  [[ $OMS_JOURNAL_KEEP =~ ^[0-9]+(d|days?|w|weeks?|months?)$ ]] ||
    die "OMS_JOURNAL_KEEP must look like 2weeks, 30days, or 1month, got '$OMS_JOURNAL_KEEP'"
}

join_by() {
  local separator=$1 out=${2:-}
  shift 2 || return 0
  local item
  for item in "$@"; do
    out+="$separator$item"
  done
  printf '%s' "$out"
}

plural() {
  local count=$1 word=$2
  if ((count == 1)); then
    printf '1 %s' "$word"
  else
    printf '%d %ss' "$count" "$word"
  fi
}

preview_list() {
  local limit=$1
  shift
  printf '%s' "$(join_by ", " "${@:1:limit}")"
  (($# > limit)) && printf ' +%d more' $(($# - limit))
  return 0
}

before_scan() {
  BEFORE_SCAN+=("$@")
}

prepare_scan() {
  local hook
  for hook in "${BEFORE_SCAN[@]}"; do
    "$hook"
  done
  BEFORE_SCAN=()
}

target() {
  local id=$1
  TARGET_IDS+=("$id")
  T_SECTION[$id]=$2
  T_TIER[$id]=$3
  T_SUDO[$id]=$4
  T_LABEL[$id]=$5
  T_NOTE[$id]=${6:-}
  T_BUSY[$id]=${7:-}
}

app_path() {
  local id=$1 pattern=$2 name=$3 busy=$4
  T_PATHS[$id]+="$pattern"$'\t'"$name"$'\t'"$busy"$'\n'
}

paths() {
  local id=$1 pattern
  shift
  for pattern in "$@"; do
    app_path "$id" "$pattern" "" ""
  done
}

lock_token() {
  printf 'lock:%s' "${1// /%20}"
}

declare -A LOCK_CACHE
FLATPAK_RUNNING=""
PROC_NAMES=""
PROC_ARGS=()
PROC_TAKEN=0
PROC_EXES=()
PROC_EXES_TAKEN=0

reset_busy_cache() {
  LOCK_CACHE=()
  FLATPAK_RUNNING=""
  PROC_TAKEN=0
  PROC_EXES_TAKEN=0
}

proc_exes_snapshot() {
  ((PROC_EXES_TAKEN)) && return 0
  PROC_EXES_TAKEN=1
  PROC_EXES=()
  if [[ ${OMS_TEST:-} == 1 && -n ${OMS_TEST_PROC_EXES:-} ]]; then
    local entry
    while IFS= read -r entry; do
      [[ -n $entry ]] && PROC_EXES+=("$entry")
    done < <(printf '%s\n' "${OMS_TEST_PROC_EXES//:/$'\n'}")
    return 0
  fi
  local pid_dir exe
  for pid_dir in /proc/[0-9]*; do
    [[ -O $pid_dir ]] || continue
    [[ ${pid_dir##*/} == "$$" ]] && continue
    exe=$(readlink -- "$pid_dir/exe" 2>/dev/null) || continue
    PROC_EXES+=("${exe% (deleted)}")
  done
  return 0
}

proc_snapshot() {
  ((PROC_TAKEN)) && return 0
  PROC_TAKEN=1
  local self pid args
  self=$(ps -o args= -p $$ 2>/dev/null)
  PROC_NAMES=$'\n'$(ps -u "$UID" -o comm= 2>/dev/null)$'\n'
  PROC_ARGS=()
  while read -r pid args; do
    [[ $pid == "$$" || $args == "$self" ]] && continue
    PROC_ARGS+=("$args")
  done < <(ps -u "$UID" -o pid=,args= 2>/dev/null)
}

lock_pid() {
  local lock=$1 target pid
  target=$(readlink "$lock" 2>/dev/null) || return 1
  pid=${target##*[-+]}
  [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null || return 1
  printf '%s' "$pid"
}

lock_alive() {
  lock_pid "$1" >/dev/null
}

token_busy() {
  local token=$1 lock
  case $token in
    lock:*)
      lock=${token#lock:}
      while IFS= read -r lock; do
        lock_alive "$lock" && return 0
      done < <(compgen -G "${lock//%20/ }" 2>/dev/null)
      return 1
      ;;
    match:*)
      local pattern=${token#match:} args
      pattern=${pattern//%20/ }
      proc_snapshot
      for args in "${PROC_ARGS[@]}"; do
        [[ $args =~ $pattern ]] && return 0
      done
      return 1
      ;;
    imatch:*)
      local pattern=${token#imatch:} args was_nocase=0
      pattern=${pattern//%20/ }
      proc_snapshot
      shopt -q nocasematch && was_nocase=1
      shopt -s nocasematch
      for args in "${PROC_ARGS[@]}"; do
        if [[ $args =~ $pattern ]]; then
          ((was_nocase)) || shopt -u nocasematch
          return 0
        fi
      done
      ((was_nocase)) || shopt -u nocasematch
      return 1
      ;;
    name:*)
      return 1
      ;;
    flatpak:*)
      if [[ -z $FLATPAK_RUNNING ]]; then
        FLATPAK_RUNNING=" $(flatpak ps --columns=application 2>/dev/null | tr '\n' ' ') "
      fi
      [[ $FLATPAK_RUNNING == *" ${token#flatpak:} "* ]]
      ;;
    *)
      proc_snapshot
      [[ $PROC_NAMES == *$'\n'"${token:0:15}"$'\n'* ]]
      ;;
  esac
}

busy_spec() {
  local spec=$1 token tokens=()
  [[ -n $spec ]] || return 1
  if [[ -n ${LOCK_CACHE[$spec]:-} ]]; then
    [[ ${LOCK_CACHE[$spec]} == 1 ]]
    return
  fi
  read -r -a tokens <<<"$spec"
  for token in "${tokens[@]}"; do
    if token_busy "$token"; then
      LOCK_CACHE[$spec]=1
      return 0
    fi
  done
  LOCK_CACHE[$spec]=0
  return 1
}

busy_label() {
  local spec=$1 token
  for token in $spec; do
    if [[ $token == name:* ]]; then
      token=${token#name:}
      printf '%s' "${token//%20/ }"
      return
    fi
  done
  for token in $spec; do
    case $token in
      lock:* | match:* | imatch:* | flatpak:*) continue ;;
      *)
        printf '%s' "$token"
        return
        ;;
    esac
  done
  printf 'the app'
}

PATH_LIST=()
PATH_SKIPPED=()

resolve_paths() {
  local id=$1 pattern name busy match matches
  PATH_LIST=()
  PATH_SKIPPED=()
  [[ -n ${T_PATHS[$id]:-} ]] || return 0
  while IFS=$'\t' read -r pattern name busy; do
    [[ -n $pattern ]] || continue
    if [[ $pattern == *[*?[]* ]]; then
      mapfile -t matches < <(compgen -G "$pattern")
    else
      matches=("$pattern")
    fi
    for match in "${matches[@]}"; do
      [[ -e $match && ! -L $match ]] || continue
      path_confined "$match" 0 || continue
      path_covered "$match" && continue
      has_nested_mount "$match" && continue
      if [[ -n $busy ]] && busy_spec "$busy"; then
        PATH_SKIPPED+=("${name:-$match}")
        continue
      fi
      PATH_LIST+=("$match")
    done
  done <<<"${T_PATHS[$id]}"
}

unique_names() {
  printf '%s\n' "$@" | awk 'NF && !seen[$0]++'
}

scan_paths() {
  local id=$1 match path kept=() open=()
  resolve_paths "$id"
  mapfile -t open < <(unique_names "${PATH_SKIPPED[@]}")
  if ((${#PATH_LIST[@]} == 0)); then
    ((${#open[@]})) || return 1
    SCAN_BYTES=0
    SCAN_BUSY=$(preview_list 2 "${open[@]}")
    return 0
  fi
  ((${#open[@]})) && SCAN_OPEN=$(preview_list 2 "${open[@]}")
  SCAN_BYTES=$(size_of "${PATH_LIST[@]}")
  for path in "${PATH_LIST[@]}"; do
    for match in "${WHITELIST_MATCHES[@]}"; do
      [[ $match == "$path"/* ]] && kept+=("$match")
    done
  done
  ((${#kept[@]})) && SCAN_BYTES=$((SCAN_BYTES - $(size_of "${kept[@]}")))
  ((SCAN_BYTES >= 0)) || SCAN_BYTES=0
  return 0
}

# Run a tool's own cleanup command unless it is missing or a whitelisted path
# sits inside its folder; then empty the target's paths around it instead.
tool_or_paths() {
  local id=$1 dir=$2
  shift 2
  if have "$1" && ! protected_inside "$dir"; then
    run "$@"
  else
    clean_paths "$id"
  fi
}

clean_paths() {
  local id=$1 path failed=0
  reset_busy_cache
  resolve_paths "$id"
  for path in "${PATH_LIST[@]}"; do
    clear_contents "$path" || failed=1
  done
  return "$failed"
}

SCAN_PREWARM=0

scan_target() {
  local id=$1
  SCAN_BYTES=0
  SCAN_NOTE=${T_NOTE[$id]}
  SCAN_BUSY=""
  SCAN_OPEN=""
  SCAN_TIER=${T_TIER[$id]}
  SCAN_SUDO=${T_SUDO[$id]}
  SCAN_PREWARM=0
  target_whitelisted "$id" && return 1
  if declare -F "scan_$id" >/dev/null; then
    "scan_$id" || return 1
  else
    scan_paths "$id" || return 1
  fi
  if ((SCAN_PREWARM == 0)) && [[ -z $SCAN_BUSY && -n ${T_BUSY[$id]} ]] && busy_spec "${T_BUSY[$id]}"; then
    SCAN_BUSY=$(busy_label "${T_BUSY[$id]}")
  fi
  if [[ -n $SCAN_BUSY ]]; then
    R_STATUS[$id]=busy
    SCAN_NOTE="close $SCAN_BUSY to include this"
  elif ((SCAN_BYTES == 0)); then
    return 1
  else
    R_STATUS[$id]=ready
    [[ -n $SCAN_OPEN ]] && SCAN_NOTE="${SCAN_NOTE:+$SCAN_NOTE · }skipping open: $SCAN_OPEN"
  fi
  R_BYTES[$id]=$SCAN_BYTES
  R_TIER[$id]=$SCAN_TIER
  R_SUDO[$id]=$SCAN_SUDO
  R_NOTE[$id]=${SCAN_NOTE//[$'\t\n']/ }
  SCANNED+=("$id")
}

CLEAN_SKIPPED=0

clean_target() {
  local id=$1
  CLEAN_SKIPPED=0
  reset_busy_cache
  if [[ ${BROWSER_PREWARM_READY[$id]:-} != 1 ]] && [[ -n ${T_BUSY[$id]} ]] && busy_spec "${T_BUSY[$id]}"; then
    oplog "SKIPPED $id, $(busy_label "${T_BUSY[$id]}") is running"
    CLEAN_SKIPPED=1
    return 0
  fi
  if declare -F "clean_$id" >/dev/null; then
    "clean_$id"
  else
    clean_paths "$id"
  fi
}

ranked_targets() {
  local id
  for id in "${SCANNED[@]}"; do
    local tier_rank=0 status_rank=0
    [[ ${R_TIER[$id]} == review ]] && tier_rank=1
    [[ ${R_STATUS[$id]} == busy ]] && status_rank=1
    printf '%d\t%d\t%d\t%s\n' "$status_rank" "$tier_rank" "$((-${R_BYTES[$id]}))" "$id"
  done | sort -t$'\t' -k1,1n -k2,2n -k3,3n | cut -f4
}
