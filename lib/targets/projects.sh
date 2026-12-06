#!/usr/bin/env bash

target project-artifacts "Projects" review 0 "Stale project builds" "untouched for $OMS_STALE_DAYS+ days"

# Each build folder name and the project file that must sit next to it. Globs
# work. A folder only counts when one of its markers is present.
JS_MARKER=package.json
PY_MARKERS="pyproject.toml setup.py setup.cfg tox.ini noxfile.py"
declare -A ARTIFACT_MARKERS=(
  [node_modules]=$JS_MARKER [.next]=$JS_MARKER [.nuxt]=$JS_MARKER [.output]=$JS_MARKER
  [.svelte-kit]=$JS_MARKER [.astro]=$JS_MARKER [.expo]=$JS_MARKER [.turbo]=$JS_MARKER
  [.parcel-cache]=$JS_MARKER [.angular]=$JS_MARKER [coverage]=$JS_MARKER
  [.tox]=$PY_MARKERS [.nox]=$PY_MARKERS [.pytest_cache]=$PY_MARKERS
  [.mypy_cache]=$PY_MARKERS [.ruff_cache]=$PY_MARKERS
  [target]="Cargo.toml pom.xml"
  [.gradle]="build.gradle* settings.gradle*" [.cxx]="build.gradle*"
  [.zig-cache]=build.zig [zig-out]=build.zig
  [.dart_tool]=pubspec.yaml
  [vendor]=composer.json
  [_build]="mix.exs dune-project rebar.config"
  [.stack-work]=stack.yaml
  [.terragrunt-cache]=terragrunt.hcl
  [.build]=Package.swift
  [.venv]="" [venv]=""
)
unset JS_MARKER PY_MARKERS

ARTIFACT_MATCH=()
for name in "${!ARTIFACT_MARKERS[@]}"; do
  ARTIFACT_MATCH+=(${ARTIFACT_MATCH[0]+-o} -name "$name")
done
unset name

ARTIFACTS=()
ARTIFACT_ROOTS=()
PROJECT_PROC_PATHS=()
PROJECT_PROC_OK=0

project_proc_snapshot() {
  PROJECT_PROC_PATHS=()
  PROJECT_PROC_OK=0
  if [[ ${OMS_TEST:-} == 1 && -n ${OMS_TEST_PROJECT_PROC_PATHS+set} ]]; then
    local entry
    while IFS= read -r entry; do
      [[ -n $entry ]] && PROJECT_PROC_PATHS+=("$entry")
    done <<<"$OMS_TEST_PROJECT_PROC_PATHS"
    PROJECT_PROC_OK=1
    return 0
  fi
  [[ -d /proc/self ]] || return 1
  local pid_dir pid path arg
  local -A seen=()
  local -a fd_dirs=()
  for pid_dir in /proc/[0-9]*; do
    [[ -O $pid_dir ]] || continue
    pid=${pid_dir##*/}
    [[ $pid == "$$" ]] && continue
    for path in "$(readlink -- "$pid_dir/cwd" 2>/dev/null)" "$(readlink -- "$pid_dir/exe" 2>/dev/null)"; do
      path=${path% (deleted)}
      [[ $path == /* && -z ${seen[$path]:-} ]] || continue
      seen[$path]=1
      PROJECT_PROC_PATHS+=("$path")
    done
    if [[ -r $pid_dir/cmdline ]]; then
      {
        while IFS= read -r -d '' arg; do
          arg=${arg#--*=}
          [[ $arg == /* && -z ${seen[$arg]:-} ]] || continue
          seen[$arg]=1
          PROJECT_PROC_PATHS+=("$arg")
        done <"$pid_dir/cmdline"
      } 2>/dev/null || true
    fi
    if [[ -r $pid_dir/environ ]]; then
      {
        while IFS= read -r -d '' arg; do
          [[ $arg == VIRTUAL_ENV=/* ]] || continue
          arg=${arg#VIRTUAL_ENV=}
          [[ -z ${seen[$arg]:-} ]] || continue
          seen[$arg]=1
          PROJECT_PROC_PATHS+=("$arg")
        done <"$pid_dir/environ"
      } 2>/dev/null || true
    fi
    [[ -d $pid_dir/fd && -r $pid_dir/fd ]] && fd_dirs+=("$pid_dir/fd")
  done
  if ((${#fd_dirs[@]})); then
    while IFS= read -r path; do
      [[ $path == "$HOME"/* && -z ${seen[$path]:-} ]] || continue
      seen[$path]=1
      PROJECT_PROC_PATHS+=("$path")
    done < <(find "${fd_dirs[@]}" -maxdepth 1 -type l -printf '%l\n' 2>/dev/null)
  fi
  PROJECT_PROC_OK=1
  return 0
}

project_in_use() {
  local project=$1 root=$2 d path
  local -a workspaces=()
  ((PROJECT_PROC_OK)) || return 0
  d=$project
  while [[ $d == "$root" || $d == "$root"/* ]]; do
    if [[ -f $d/pnpm-workspace.yaml || -f $d/lerna.json || -f $d/nx.json || -f $d/turbo.json ]] ||
      { [[ -f $d/package.json ]] && grep -q '"workspaces"' "$d/package.json" 2>/dev/null; }; then
      workspaces+=("$d")
    fi
    [[ $d == "$root" ]] && break
    d=${d%/*}
  done
  for path in "${PROJECT_PROC_PATHS[@]}"; do
    [[ $path == "$project" || $path == "$project"/* ]] && return 0
    for d in "${workspaces[@]}"; do
      [[ $path == "$d" || $path == "$d"/* ]] && return 0
    done
  done
  return 1
}

artifact_kind() {
  local dir=$1 parent=${1%/*} name=${1##*/} markers=() marker
  [[ -n ${ARTIFACT_MARKERS[$name]+set} ]] || return 1
  case $name in
    .venv | venv)
      [[ -f $dir/pyvenv.cfg ]]
      return
      ;;
    target)
      # Solana keeps program keys in target/deploy.
      [[ -d $dir/deploy ]] && return 1
      ;;
  esac
  read -r -a markers <<<"${ARTIFACT_MARKERS[$name]}"
  for marker in "${markers[@]}"; do
    compgen -G "$parent/$marker" >/dev/null && return 0
  done
  return 1
}

# A folder git tracks files in is part of the project, whatever its name says
# (a committed coverage report, a vendored dependency). When git cannot answer,
# keep it.
git_tracked() {
  local dir=$1 parent=${1%/*} output
  have git || return 1
  if ! output=$(LC_ALL=C git -C "$parent" rev-parse --is-inside-work-tree 2>&1); then
    # Outside any repository nothing is tracked. Any other failure (dubious
    # ownership, a broken .git) is git unable to answer.
    [[ $output == *"not a git repository"* ]] && return 1
    return 0
  fi
  output=$(git -C "$parent" ls-files -- "${dir##*/}" 2>/dev/null) || return 0
  [[ -n $output ]]
}

changed_recently() {
  local found
  found=$(find "$@" \( -path '*/node_modules/.vite' -o -path '*/node_modules/.vitest' \) -prune -o \
    ! -name .DS_Store -newermt "-$OMS_STALE_DAYS days" -print -quit 2>/dev/null) || return 0
  [[ -n $found ]]
}

project_active() {
  local dir=$1
  changed_recently "$dir" -maxdepth 1 ||
    changed_recently "${dir%/*}" -maxdepth 3 \( "${ARTIFACT_MATCH[@]}" \) -prune -o
}

SKIP_REASON=""

artifact_removable() {
  local dir=$1 root=$2
  if ! path_confined "$dir" 0; then
    SKIP_REASON="path contains a symlink"
    return 1
  fi
  if has_nested_mount "$dir"; then
    SKIP_REASON="contains a mount point"
    return 1
  fi
  if is_cloud_sync_dir "$dir"; then
    SKIP_REASON="inside a cloud sync folder"
    return 1
  fi
  if project_in_use "${dir%/*}" "$root"; then
    SKIP_REASON="a running process uses this project"
    return 1
  fi
  if project_active "$dir"; then
    SKIP_REASON="the project changed recently"
    return 1
  fi
  if git_tracked "$dir"; then
    SKIP_REASON="git tracks files in it"
    return 1
  fi
}

scan_project-artifacts() {
  local roots=() root dir names=() kinds=()
  IFS=: read -r -a roots <<<"$OMS_PROJECT_DIRS"
  ARTIFACTS=()
  ARTIFACT_ROOTS=()
  project_proc_snapshot || return 1
  for root in "${roots[@]}"; do
    [[ -d $root && ! -L $root && $root != "$HOME" ]] || continue
    path_confined "$root" 0 || continue
    is_cloud_sync_dir "$root" && continue
    while IFS= read -r -d '' dir; do
      [[ ${dir%/*} == "$HOME" ]] && continue
      path_confined "$dir" 0 || continue
      path_covered "$dir" && continue
      artifact_kind "$dir" || continue
      artifact_removable "$dir" "$root" || continue
      ARTIFACTS+=("$dir")
      ARTIFACT_ROOTS+=("$root")
    done < <(find "$root" -xdev -maxdepth 6 -type d \( "${ARTIFACT_MATCH[@]}" \) -prune -print0 2>/dev/null)
  done
  ((${#ARTIFACTS[@]})) || return 1
  SCAN_BYTES=$(size_of "${ARTIFACTS[@]}")
  for dir in "${ARTIFACTS[@]}"; do
    names+=("${dir%/*}")
    kinds+=("${dir##*/}")
  done
  names=("${names[@]##*/}")
  mapfile -t names < <(unique_names "${names[@]}")
  mapfile -t kinds < <(unique_names "${kinds[@]}")
  SCAN_NOTE="$(plural ${#names[@]} project): $(preview_list 3 "${names[@]}") · $(join_by ", " "${kinds[@]}")"
}

clean_project-artifacts() {
  local i dir failed=0
  project_proc_snapshot || {
    oplog "SKIPPED project-artifacts, could not inspect running processes"
    return 0
  }
  for i in "${!ARTIFACTS[@]}"; do
    dir=${ARTIFACTS[$i]}
    if ! artifact_removable "$dir" "${ARTIFACT_ROOTS[$i]}"; then
      oplog "SKIPPED $dir, $SKIP_REASON"
      continue
    fi
    remove_path "$dir" || failed=1
  done
  return "$failed"
}
