#!/usr/bin/env bash

CACHE=${XDG_CACHE_HOME:-$HOME/.cache}
DATA=${XDG_DATA_HOME:-$HOME/.local/share}
CONFIG=${XDG_CONFIG_HOME:-$HOME/.config}
STATE=${XDG_STATE_HOME:-$HOME/.local/state}

OMS_CONFIG_DIR=$CONFIG/omasweep
OMS_STATE_DIR=$STATE/omasweep
OMS_WHITELIST=$OMS_CONFIG_DIR/whitelist
OMS_OPLOG=$OMS_STATE_DIR/operations.log
OMS_OPLOG_MAX=5242880

DRY_RUN=${OMS_DRY_RUN:-0}
DEBUG=${OMS_DEBUG:-0}
WHITELIST=()
WHITELIST_MATCHES=()
WHITELIST_CANON=()
DRY_ACTIONS=()
TEMP_FILES=()
OPLOG_STATE=new

have() {
  command -v "$1" >/dev/null 2>&1
}

debug() {
  [[ $DEBUG == 1 ]] && printf '%s\n' "${C_DIM}  [debug] $*${C_RESET}" >&2
  return 0
}

load_whitelist() {
  WHITELIST=()
  WHITELIST_MATCHES=()
  WHITELIST_CANON=()
  [[ -f $OMS_WHITELIST ]] || return 0
  local line match canon
  local -a candidates=()
  local -A seen_canon=()
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line#"${line%%[![:space:]]*}"}
    [[ -n $line && $line != \#* ]] || continue
    line=${line%%[[:space:]]#*}
    line=${line%"${line##*[![:space:]]}"}
    line=${line/#\~/$HOME}
    WHITELIST+=("$line")
    if [[ $line == /* ]]; then
      candidates=()
      while IFS= read -r match; do
        [[ -n $match ]] || continue
        WHITELIST_MATCHES+=("$match")
        candidates+=("$match")
      done < <(compgen -G "$line")
      [[ $line != *[*?[]* ]] && candidates+=("$line")
      for match in "${candidates[@]}"; do
        canon=$(readlink -f -- "$match" 2>/dev/null || readlink -m -- "$match" 2>/dev/null || printf '%s' "$match")
        canon=${canon%/}
        if [[ -n $canon && -z ${seen_canon[$canon]:-} ]]; then
          seen_canon[$canon]=1
          WHITELIST_CANON+=("$canon")
        fi
      done
    fi
  done <"$OMS_WHITELIST"
  return 0
}

target_whitelisted() {
  local id=$1 entry
  for entry in "${WHITELIST[@]}"; do
    [[ $entry == "$id" ]] && return 0
  done
  return 1
}

canon_for_match() {
  local path=${1%/} parent_real
  if [[ -L $path ]]; then
    parent_real=$(readlink -f -- "${path%/*}" 2>/dev/null || readlink -m -- "${path%/*}" 2>/dev/null) || return 1
    printf '%s/%s' "${parent_real%/}" "${path##*/}"
    return 0
  fi
  readlink -f -- "$path" 2>/dev/null || readlink -m -- "$path" 2>/dev/null
}

path_covered() {
  local path=${1%/} entry real
  for entry in "${WHITELIST[@]}"; do
    [[ $entry == /* ]] || continue
    entry=${entry%/}
    if [[ $path == $entry || $path == $entry/* ]]; then
      return 0
    fi
  done
  if ((${#WHITELIST_CANON[@]})); then
    real=$(canon_for_match "$path") || return 1
    real=${real%/}
    for entry in "${WHITELIST_CANON[@]}"; do
      if [[ $real == "$entry" || $real == "$entry"/* ]]; then
        return 0
      fi
    done
  fi
  return 1
}

path_protected() {
  path_covered "$1" || protected_inside "$1"
}

path_safe() {
  local path=$1 norm
  [[ $path == /* ]] || return 1
  [[ ! ${path//$'\t'/} =~ [[:cntrl:]] ]] || return 1
  case "$path/" in
    */./* | */../* | *//*) return 1 ;;
  esac
  norm=${path%/}
  case $norm in
    "" | "$HOME" | /home | /root | /usr | /etc | /var | /boot | /opt | \
    "$CACHE" | "$DATA" | "$CONFIG" | "$STATE" | \
    "$HOME/.local" | "$HOME/.var" | "$HOME/.var/app" | \
    "$HOME/.ssh" | "$HOME/.gnupg" | "$HOME/.aws" | \
    "$HOME/.claude" | "$HOME/.codex" | "$HOME/.gemini" | "$HOME/.pi" | "$HOME/.openclaw" | \
    "$DATA/Trash" | "$DATA/omarchy/agent-local" | "$STATE/omarchy/agent-local" | \
    "$DATA/hex" | "$DATA/herdr-app")
      return 1
      ;;
  esac
  case $norm in
    "$DATA/omarchy/agent-local/"* | "$STATE/omarchy/agent-local/"* | \
    "$DATA/hex/"* | "$DATA/herdr-app/"* | "$HOME/.ssh/"* | "$HOME/.gnupg/"* | "$HOME/.aws/"*)
      return 1
      ;;
  esac
  [[ $path == "$HOME"/* ]]
}

home_real() {
  local h
  h=$(readlink -f -- "$HOME" 2>/dev/null) || return 1
  printf '%s' "${h%/}"
}

no_ancestor_symlinks() {
  local path=${1%/} allow_final=${2:-0}
  local home_norm=${HOME%/} rel cur part
  local -a parts=()
  [[ $path == "$home_norm"/* ]] || return 1
  rel=${path#"$home_norm"/}
  IFS=/ read -r -a parts <<<"$rel"
  ((${#parts[@]})) || return 1
  cur=$home_norm
  local last=$((${#parts[@]} - 1)) i
  for i in "${!parts[@]}"; do
    part=${parts[$i]}
    [[ -n $part && $part != . && $part != .. ]] || return 1
    cur="$cur/$part"
    if ((i < last || allow_final == 0)); then
      [[ ! -L $cur ]] || return 1
    fi
  done
  return 0
}

canonical_inside_home() {
  local path=${1%/} allow_final=${2:-0}
  local home_norm=${HOME%/} hreal check_path real
  hreal=$(home_real) || return 1
  [[ -n $hreal ]] || return 1
  if ((allow_final)) && [[ -L $path ]]; then
    check_path=${path%/*}
    [[ $check_path == "$home_norm" || $check_path == "$home_norm"/* ]] || return 1
  else
    check_path=$path
  fi
  real=$(readlink -f -- "$check_path" 2>/dev/null) || return 1
  real=${real%/}
  if [[ $check_path == "$home_norm" ]]; then
    [[ $real == "$hreal" ]] || return 1
    return 0
  fi
  [[ $real == "$hreal"/* ]] || return 1
  [[ $real == "${hreal}${check_path#"$home_norm"}" ]] || return 1
  path_safe "$home_norm${real#"$hreal"}"
}

path_confined() {
  local path=$1 allow_final=${2:-0}
  path_safe "$path" || return 1
  no_ancestor_symlinks "$path" "$allow_final" || return 1
  canonical_inside_home "$path" "$allow_final" || return 1
}

valid_tool_home() {
  local env_val=$1 fallback=$2 marker ok=0
  shift 2
  [[ -n $env_val ]] || {
    printf '%s' "$fallback"
    return 0
  }
  env_val=${env_val%/}
  if path_confined "$env_val" 0 && [[ -d $env_val ]]; then
    if (($# == 0)); then
      ok=1
    else
      for marker in "$@"; do
        if [[ -e "$env_val/$marker" && ! -L "$env_val/$marker" ]]; then
          ok=1
          break
        fi
      done
    fi
  fi
  if ((ok)); then
    printf '%s' "$env_val"
  else
    printf '%s' "$fallback"
  fi
}

MOUNT_POINTS=()
MOUNTS_LOADED=0

load_mounts() {
  ((MOUNTS_LOADED)) && return 0
  MOUNTS_LOADED=1
  MOUNT_POINTS=()
  local mountinfo=${OMS_TEST_MOUNTINFO:-/proc/self/mountinfo}
  [[ -r $mountinfo ]] || return 0
  local _a _b _c _d mp _rest
  while read -r _a _b _c _d mp _rest; do
    # Column 5 of mountinfo is the mount point (octal-escaped spaces/tabs/newlines/backslashes).
    [[ -n $mp ]] || continue
    mp=${mp//\\040/ }
    mp=${mp//\\011/$'\t'}
    mp=${mp//\\012/$'\n'}
    mp=${mp//\\134/\\}
    MOUNT_POINTS+=("${mp%/}")
  done <"$mountinfo"
  return 0
}

# Returns 0 when dir is a mount point, contains a nested mount, or sits below a mount under $HOME.
has_nested_mount() {
  local dir=${1%/} real hreal mp check_dev_path devs home_dev path_dev
  [[ -e $dir || -L $dir ]] || return 1
  hreal=$(home_real) || return 0
  if [[ -L $dir ]]; then
    real=$(canon_for_match "$dir") || return 0
    real=${real%/}
    check_dev_path=${real%/*}
    [[ -n $check_dev_path ]] || check_dev_path=/
  else
    real=$(readlink -f -- "$dir" 2>/dev/null) || return 0
    real=${real%/}
    check_dev_path=$real
  fi
  [[ -n $real ]] || return 1
  if [[ -n $hreal && $real == "$hreal"/* ]]; then
    if devs=$(stat -c %d -- "$hreal" "$check_dev_path" 2>/dev/null); then
      home_dev=${devs%%$'\n'*}
      path_dev=${devs#*$'\n'}
      [[ -n $home_dev && -n $path_dev && $path_dev != "$home_dev" ]] && return 0
    fi
  fi
  load_mounts
  ((${#MOUNT_POINTS[@]})) || return 1
  for mp in "${MOUNT_POINTS[@]}"; do
    [[ -n $mp && $mp != / ]] || continue
    if [[ $mp == "$real" || $mp == "$real"/* ]]; then
      return 0
    fi
    if [[ -n $hreal && $mp == "$hreal"/* && $real == "$mp"/* ]]; then
      return 0
    fi
  done
  return 1
}

is_cloud_sync_dir() {
  local path=${1%/} rel root
  [[ $path == "$HOME"/* ]] || return 1
  rel=${path#"$HOME"/}
  root=${rel%%/*}
  case $root in
    Dropbox | "Dropbox ("*")" | OneDrive | OneDrive* | \
      "Google Drive" | "Google Drive"* | "My Drive" | \
      Box | "Box Sync" | MEGA | MEGAsync | Nextcloud | \
      Nutstore | "Nutstore Files" | pCloudDrive)
      return 0
      ;;
  esac
  return 1
}

size_of() {
  local paths=() path total
  for path in "$@"; do
    [[ -e $path ]] && paths+=("$path")
  done
  if ((${#paths[@]})); then
    total=$(du -scB1 -- "${paths[@]}" 2>/dev/null)
    total=${total##*$'\n'}
    total=${total%%[[:space:]]*}
  fi
  printf '%s' "${total:-0}"
  return 0
}

# Size of things a scan found. Found but empty still counts as one block, so
# the target is offered instead of dropped as nothing to sweep.
found_bytes() {
  SCAN_BYTES=$(size_of "$@")
  ((SCAN_BYTES > 0)) || SCAN_BYTES=4096
}

file_bytes() {
  find "$@" -printf '%s\n' 2>/dev/null | awk '{ s += $1 } END { print s + 0 }'
  return 0
}

protected_inside() {
  local dir=${1%/} match dir_real
  for match in "${WHITELIST_MATCHES[@]}"; do
    [[ $match == "$dir"/* ]] && return 0
  done
  if ((${#WHITELIST_CANON[@]})); then
    dir_real=$(readlink -f -- "$dir" 2>/dev/null || readlink -m -- "$dir" 2>/dev/null || printf '%s' "$dir")
    dir_real=${dir_real%/}
    for match in "${WHITELIST_CANON[@]}"; do
      [[ $match == "$dir_real"/* ]] && return 0
    done
  fi
  return 1
}

iec_to_bytes() {
  local value=${1// /}
  value=${value%B}
  value=${value%i}
  [[ -n $value ]] || {
    printf '0'
    return
  }
  numfmt --from=iec "${value^^}" 2>/dev/null || printf '0'
}

si_to_bytes() {
  local value=${1%% *}
  value=${value%B}
  [[ -n $value ]] || {
    printf '0'
    return
  }
  value=${value/k/K}
  numfmt --from=si "$value" 2>/dev/null || printf '0'
}

# omarchy update refuses to start with less than this free on /.
OMS_UPDATE_FLOOR=10737418240
[[ ${OMS_TEST:-} == 1 ]] && OMS_UPDATE_FLOOR=${OMS_TEST_UPDATE_FLOOR:-$OMS_UPDATE_FLOOR}

free_bytes() {
  df -B1 --output=avail "${1:-$HOME}" 2>/dev/null | awk 'NR == 2 { print $1 + 0 } END { if (NR < 2) print 0 }'
}

open_oplog() {
  OPLOG_STATE=off
  mkdir -p "$OMS_STATE_DIR" 2>/dev/null || return 0
  [[ -L $OMS_OPLOG ]] && return 0
  if [[ -f $OMS_OPLOG ]] && (($(stat -c %s "$OMS_OPLOG") > OMS_OPLOG_MAX)); then
    mv -f "$OMS_OPLOG" "$OMS_OPLOG.1"
  fi
  OPLOG_STATE=on
}

oplog() {
  [[ $DRY_RUN == 1 || -n ${OMS_NO_OPLOG:-} ]] && return 0
  [[ $OPLOG_STATE == new ]] && open_oplog
  [[ $OPLOG_STATE == on ]] || return 0
  printf '[%(%Y-%m-%dT%H:%M:%S%z)T] %s\n' -1 "$*" >>"$OMS_OPLOG"
}

run() {
  debug "run: $*"
  if [[ $DRY_RUN == 1 ]]; then
    DRY_ACTIONS+=("$*")
    return 0
  fi
  local output status
  output=$("$@" 2>&1)
  status=$?
  [[ -n $output ]] && debug "$output"
  if ((status == 0)); then
    oplog "RAN $*"
  else
    oplog "FAILED ($status) $*"
  fi
  return "$status"
}

_safe_delete_nofollow() {
  local mode=$1 target=${2%/} hreal item
  hreal=$(home_real) || return 1
  load_mounts
  local -a prot_args=()
  for item in "${WHITELIST_MATCHES[@]}" "${WHITELIST_CANON[@]}"; do
    [[ -n $item ]] && prot_args+=("${item%/}")
  done
  for item in "${WHITELIST[@]}"; do
    [[ $item == /* && $item != *[*?[]* ]] && prot_args+=("${item%/}")
  done

  local line rc=0 pyfd pid
  exec {pyfd}< <(
    {
      for item in "${prot_args[@]}"; do
        printf 'P%s\0' "$item"
      done
      for item in "${MOUNT_POINTS[@]}"; do
        [[ -n $item && $item != / ]] && printf 'M%s\0' "${item%/}"
      done
    } | python3 -c '
import os, stat, sys

mode, home, hreal, target = sys.argv[1:5]
home = home.rstrip("/") or "/"
hreal = hreal.rstrip("/") or "/"
target = target.rstrip("/") or "/"

prot = set()
mounts = set()
for b in sys.stdin.buffer.read().split(b"\0"):
    if len(b) > 1:
        tag = b[:1]
        val = b[1:].decode("utf-8", "surrogateescape")
        if tag == b"P":
            prot.add(val)
        elif tag == b"M":
            mounts.add(val)

def is_protected(p):
    candidates = [p]
    if home != hreal and p.startswith(hreal + "/"):
        candidates.append(home + p[len(hreal):])
    for c in candidates:
        if c in prot:
            return True
        for entry in prot:
            if c.startswith(entry + "/"):
                return True
    return False

def has_mount(p):
    if p in mounts:
        return True
    p_prefix = p + "/"
    h_prefix = hreal + "/" if hreal != "/" else None
    for m in mounts:
        if m == p or m.startswith(p_prefix):
            return True
        if h_prefix and m.startswith(h_prefix) and p.startswith(m + "/"):
            return True
    return False

if not target.startswith(home + "/"):
    print(f"SKIPPED unsafe path {target}")
    sys.exit(1)

rel = target[len(home) + 1:]
parts = [p for p in rel.split("/") if p]
if not parts or any(p in (".", "..") for p in parts):
    print(f"SKIPPED unsafe path {target}")
    sys.exit(1)

DIR_FLAGS = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
PATH_FLAGS = os.O_PATH | os.O_DIRECTORY | os.O_NOFOLLOW

def make_writable_fd(fd):
    st_self = os.fstat(fd)
    os.fchmod(fd, (st_self.st_mode & 0o7777) | 0o700)

def retry_writable(parent_fd, /, fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except PermissionError:
        make_writable_fd(parent_fd)
        return fn(*args, **kwargs)

class MountBoundaryError(OSError):
    pass

def open_dir_nofollow(parent_fd, name, root_dev):
    try:
        return os.open(name, DIR_FLAGS, dir_fd=parent_fd)
    except PermissionError:
        pfd = os.open(name, PATH_FLAGS, dir_fd=parent_fd)
        try:
            st = os.fstat(pfd)
            if st.st_dev != root_dev:
                raise MountBoundaryError("crossed mount boundary")
            os.chmod(f"/proc/self/fd/{pfd}", (st.st_mode & 0o7777) | 0o700)
        finally:
            os.close(pfd)
        fd = os.open(name, DIR_FLAGS, dir_fd=parent_fd)
        fst = os.fstat(fd)
        if fst.st_dev != root_dev:
            os.close(fd)
            raise MountBoundaryError("crossed mount boundary")
        if fst.st_ino != st.st_ino:
            os.close(fd)
            raise OSError("directory changed during open")
        return fd

def fd_real(fd):
    return os.readlink(f"/proc/self/fd/{fd}")

def rmtree_fd(dir_fd, cur_real, root_dev, top_level=False):
    kept = False
    failed = False
    names = retry_writable(dir_fd, os.listdir, dir_fd)

    for name in names:
        child_real = f"{cur_real}/{name}"
        if is_protected(child_real):
            print(f"SKIPPED protected {child_real}")
            kept = True
            continue
        if child_real in mounts:
            print(f"SKIPPED mount point {child_real}")
            kept = True
            continue
        try:
            st = os.lstat(name, dir_fd=dir_fd)
        except FileNotFoundError:
            continue
        except OSError:
            if top_level:
                print(f"FAILED {child_real}")
            failed = True
            continue

        if st.st_dev != root_dev:
            print(f"SKIPPED mount point {child_real}")
            kept = True
            continue

        if not stat.S_ISDIR(st.st_mode):
            try:
                retry_writable(dir_fd, os.unlink, name, dir_fd=dir_fd)
            except OSError:
                if top_level:
                    print(f"FAILED {child_real}")
                failed = True
                continue
            if top_level:
                print(f"REMOVED {child_real}")
            continue

        if has_mount(child_real):
            print(f"SKIPPED mount point {child_real}")
            kept = True
            continue

        try:
            cfd = open_dir_nofollow(dir_fd, name, root_dev)
        except MountBoundaryError:
            print(f"SKIPPED mount point {child_real}")
            kept = True
            continue
        except OSError:
            if top_level:
                print(f"FAILED {child_real}")
            failed = True
            continue

        try:
            fst = os.fstat(cfd)
            if fst.st_dev != root_dev:
                print(f"SKIPPED mount point {child_real}")
                kept = True
                continue
            if fd_real(cfd) != child_real:
                print(f"SKIPPED unsafe path {child_real}")
                kept = True
                continue
            c_kept, c_failed = rmtree_fd(cfd, child_real, root_dev, False)
        finally:
            os.close(cfd)

        if c_failed:
            failed = True
        if c_kept or c_failed:
            kept = True
            continue

        try:
            retry_writable(dir_fd, os.rmdir, name, dir_fd=dir_fd)
        except OSError:
            if top_level:
                print(f"FAILED {child_real}")
            failed = True
            continue
        if top_level:
            print(f"REMOVED {child_real}")

    return kept, failed

fd = os.open(home, os.O_RDONLY | os.O_DIRECTORY)
cur_real = hreal
try:
    if fd_real(fd) != cur_real:
        print(f"SKIPPED unsafe path {target}")
        sys.exit(1)
    root_dev = os.fstat(fd).st_dev
    rel_real = "/".join(parts)
    target_real = f"{cur_real}/{rel_real}"
    if has_mount(target_real):
        print(f"SKIPPED mount point {target}")
        sys.exit(0)
    walk_parts = parts if mode == "clear" else parts[:-1]
    for part in walk_parts:
        next_real = f"{cur_real}/{part}"
        if next_real in mounts:
            print(f"SKIPPED mount point {target}")
            sys.exit(0)
        st = os.lstat(part, dir_fd=fd)
        if not stat.S_ISDIR(st.st_mode):
            print(f"SKIPPED unsafe path {target}")
            sys.exit(1)
        if st.st_dev != root_dev:
            print(f"SKIPPED mount point {target}")
            sys.exit(0)
        nfd = open_dir_nofollow(fd, part, root_dev)
        os.close(fd)
        fd = nfd
        cur_real = next_real
        if fd_real(fd) != cur_real:
            print(f"SKIPPED unsafe path {target}")
            sys.exit(1)
        if os.fstat(fd).st_dev != root_dev:
            print(f"SKIPPED mount point {target}")
            sys.exit(0)

    if mode == "clear":
        if has_mount(cur_real):
            print(f"SKIPPED mount point {target}")
            sys.exit(0)
        try:
            _, failed = rmtree_fd(fd, cur_real, root_dev, True)
        except OSError:
            print(f"FAILED {target}")
            sys.exit(1)
        sys.exit(1 if failed else 0)

    leaf = parts[-1]
    leaf_real = f"{cur_real}/{leaf}"
    if is_protected(leaf_real):
        print(f"SKIPPED protected {target}")
        sys.exit(0)
    if has_mount(leaf_real):
        print(f"SKIPPED mount point {target}")
        sys.exit(0)
    try:
        st = os.lstat(leaf, dir_fd=fd)
    except FileNotFoundError:
        sys.exit(0)

    if st.st_dev != root_dev:
        print(f"SKIPPED mount point {target}")
        sys.exit(0)

    if not stat.S_ISDIR(st.st_mode):
        try:
            retry_writable(fd, os.unlink, leaf, dir_fd=fd)
        except OSError:
            print(f"FAILED {target}")
            sys.exit(1)
        print(f"REMOVED {target}")
        sys.exit(0)

    lfd = open_dir_nofollow(fd, leaf, root_dev)
    try:
        fst = os.fstat(lfd)
        if fst.st_dev != root_dev:
            print(f"SKIPPED mount point {target}")
            sys.exit(0)
        if fd_real(lfd) != leaf_real:
            print(f"SKIPPED unsafe path {target}")
            sys.exit(1)
        kept, failed = rmtree_fd(lfd, leaf_real, root_dev, False)
    finally:
        os.close(lfd)

    if failed:
        print(f"FAILED {target}")
        sys.exit(1)
    if kept:
        sys.exit(0)
    try:
        retry_writable(fd, os.rmdir, leaf, dir_fd=fd)
    except OSError:
        print(f"FAILED {target}")
        sys.exit(1)
    print(f"REMOVED {target}")
except MountBoundaryError:
    print(f"SKIPPED mount point {target}")
    sys.exit(0)
except OSError:
    print(f"SKIPPED unsafe path {target}")
    sys.exit(1)
finally:
    os.close(fd)
' "$mode" "$HOME" "$hreal" "$target"
  )
  pid=$!
  while IFS= read -r -u "$pyfd" line; do
    [[ -n $line ]] && oplog "$line"
  done
  exec {pyfd}<&-
  wait "$pid" || rc=$?
  return "$rc"
}

clear_contents() {
  local dir=${1%/} child failed=0
  [[ -d $dir && ! -L $dir ]] || return 0
  path_confined "$dir" 0 || {
    oplog "SKIPPED unsafe path $dir"
    return 1
  }
  if path_covered "$dir"; then
    oplog "SKIPPED protected $dir"
    return 0
  fi
  if has_nested_mount "$dir"; then
    oplog "SKIPPED mount point $dir"
    return 0
  fi
  if [[ $DRY_RUN == 1 ]]; then
    DRY_ACTIONS+=("empty ${dir/#$HOME/\~}")
    return 0
  fi
  if have python3; then
    _safe_delete_nofollow clear "$dir"
    return $?
  fi
  shopt -s nullglob dotglob
  for child in "$dir"/*; do
    if path_protected "$child"; then
      oplog "SKIPPED protected $child"
      continue
    fi
    remove_path "$child" || failed=1
  done
  shopt -u nullglob dotglob
  return "$failed"
}

remove_path() {
  local path=${1%/}
  [[ -e $path || -L $path ]] || return 0
  path_confined "$path" 1 || {
    oplog "SKIPPED unsafe path $path"
    return 1
  }
  if path_protected "$path"; then
    oplog "SKIPPED protected $path"
    return 0
  fi
  if has_nested_mount "$path"; then
    oplog "SKIPPED mount point $path"
    return 0
  fi
  debug "remove: $path"
  if [[ $DRY_RUN == 1 ]]; then
    DRY_ACTIONS+=("rm -rf ${path/#$HOME/\~}")
    return 0
  fi
  if have python3; then
    _safe_delete_nofollow remove "$path"
    return $?
  fi
  path_confined "$path" 1 && ! has_nested_mount "$path" || {
    oplog "SKIPPED unsafe path $path"
    return 1
  }
  if rm -rf -- "$path" 2>/dev/null; then
    oplog "REMOVED $path"
  else
    [[ -L $path ]] || chmod -R u+w -- "$path" 2>/dev/null
    if rm -rf -- "$path" 2>/dev/null; then
      oplog "REMOVED $path"
    else
      oplog "FAILED $path"
      return 1
    fi
  fi
}

remove_temp_files() {
  ((${#TEMP_FILES[@]})) && rm -f -- "${TEMP_FILES[@]}"
  return 0
}

snapper_active() {
  [[ $(findmnt -no FSTYPE / 2>/dev/null) == btrfs ]] || return 1
  compgen -G "/etc/snapper/configs/*" >/dev/null
}
