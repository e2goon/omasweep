#!/usr/bin/env bash

target docker-build "Containers" safe 0 "Docker build cache" "docker builder prune"
target docker-images "Containers" review 0 "Unused Docker images" "every image no container uses, pulled again when needed"
target podman-images "Containers" review 0 "Unused Podman images" "unused images (keeps Omarchy local AI runtimes)"

declare -A ENGINE_DF ENGINE_JOB ENGINE_OUT ENGINE_MODE

DOCKER_SOCKET=/run/docker.sock
DOCKER_ROOT=/var/lib/docker
if [[ ${OMS_TEST:-} == 1 ]]; then
  DOCKER_SOCKET=${OMS_DOCKER_SOCKET:-$DOCKER_SOCKET}
  DOCKER_ROOT=${OMS_DOCKER_ROOT:-$DOCKER_ROOT}
fi

# Omarchy 4.5 leaves the user out of the docker group, so the plain CLI cannot
# reach the daemon. The first line says how it was reached: as the user,
# through sudo that needs no password right now, or not at all. "Not at all"
# is only reported for a socket the user cannot write in front of a daemon
# that has stored data; Omarchy enables the socket even where Docker never ran.
engine_df() {
  local engine=$1 cmd=("$1")
  if timeout 5 "$engine" info >/dev/null 2>&1; then
    printf 'mode\tuser\n'
  elif [[ $engine == docker ]] && timeout 5 sudo -n docker info >/dev/null 2>&1; then
    cmd=(sudo -n docker)
    printf 'mode\tsudo\n'
  else
    [[ $engine == docker && -S $DOCKER_SOCKET && ! -w $DOCKER_SOCKET && -d $DOCKER_ROOT ]] && printf 'mode\tdenied\n'
    return 0
  fi
  timeout 20 "${cmd[@]}" system df --format '{{.Type}}\t{{.Reclaimable}}' 2>/dev/null
}

prefetch_engines() {
  local file
  have docker || return 0
  file=$(mktemp -t omasweep.XXXXXX) || return 0
  TEMP_FILES+=("$file")
  ENGINE_OUT[docker]=$file
  engine_df docker >"$file" &
  ENGINE_JOB[docker]=$!
}

engine_ready() {
  local engine=$1
  have "$engine" || return 1
  if [[ -z ${ENGINE_DF[$engine]+set} ]]; then
    if [[ -n ${ENGINE_JOB[$engine]:-} ]]; then
      wait "${ENGINE_JOB[$engine]}" 2>/dev/null
      ENGINE_DF[$engine]=$(<"${ENGINE_OUT[$engine]}")
    else
      ENGINE_DF[$engine]=$(engine_df "$engine")
    fi
    local line=${ENGINE_DF[$engine]%%$'\n'*}
    [[ $line == mode$'\t'* ]] && ENGINE_MODE[$engine]=${line#*$'\t'}
  fi
  [[ -n ${ENGINE_MODE[$engine]:-} ]]
}

before_scan prefetch_engines

engine_reclaimable() {
  local engine=$1 type=$2 value
  engine_ready "$engine" || return 1
  [[ ${ENGINE_MODE[$engine]} == user ]] || SCAN_SUDO=1
  if [[ ${ENGINE_MODE[$engine]} == denied ]]; then
    # Unmeasurable without a password: offer it, but never preselect a sudo
    # prompt nobody asked for.
    SCAN_TIER=review
    SCAN_BYTES=-1
    SCAN_NOTE="Docker runs without the docker group, size known after pruning"
    return 0
  fi
  value=$(awk -F'\t' -v t="$type" '$1 == t { print $2 }' <<<"${ENGINE_DF[$engine]}")
  [[ -n $value ]] || return 1
  SCAN_BYTES=$(si_to_bytes "$value")
}

scan_docker-build() {
  engine_reclaimable docker "Build Cache"
}

engine_run() {
  local engine=$1 cmd=()
  shift
  [[ ${ENGINE_MODE[$engine]:-} == user ]] || cmd=(sudo -n)
  run "${cmd[@]}" "$engine" "$@"
}

clean_docker-build() {
  engine_run docker builder prune -af
}

scan_docker-images() {
  engine_reclaimable docker "Images"
}

clean_docker-images() {
  engine_run docker image prune -af
}

PODMAN_PRUNE_IDS=()

local_ai_protected_refs() {
  have jq || return 0
  local files=() file
  shopt -s nullglob
  files=("$STATE/omarchy/agent-local/models/"*.json "$STATE/omarchy/agent-local/installing/"*.json)
  shopt -u nullglob
  for file in "${files[@]}"; do
    [[ -f $file ]] || continue
    jq -r '.image // empty' "$file" 2>/dev/null
  done
}

podman_collect_prunable() {
  have podman && have jq || return 1
  PODMAN_PRUNE_IDS=()
  local used_ids protected_refs images_json line id size total=0
  used_ids=$(timeout 10 podman ps -a --no-trunc --format '{{.ImageID}}' 2>/dev/null) || return 1
  images_json=$(timeout 15 podman images --format json 2>/dev/null) || return 1
  [[ -n $images_json ]] || return 1
  protected_refs=$(local_ai_protected_refs)

  while IFS=$'\t' read -r id size; do
    [[ -n $id ]] || continue
    PODMAN_PRUNE_IDS+=("$id")
    [[ $size =~ ^[0-9]+$ ]] && total=$((total + size))
  done < <(jq -r \
    --arg used "$used_ids" \
    --arg refs "$protected_refs" '
      ($used | split("\n") | map(select(length > 0) | sub("^sha256:"; ""))) as $used_list |
      ($refs | split("\n") | map(select(length > 0))) as $ref_list |
      def norm_id: sub("^sha256:"; "");
      def ref_match($r):
        ($r | split("@")[1] // "") as $rdigest |
        (startswith("ghcr.io/omacom/omarchy-local-ai/") or . == $r or ($rdigest != "" and endswith("@" + $rdigest)));
      def is_local_ai:
        ((.Names // []) + (.RepoDigests // []) + (.RepoTags // []) + ([.Repository // empty])
          | map(select(type == "string" and length > 0))) as $all |
        any($all[]; startswith("ghcr.io/omacom/omarchy-local-ai/")) or
        any($ref_list[]; . as $r | any($all[]; ref_match($r)));
      (. // [])[] |
      ((.Id // "") | norm_id) as $nid |
      select($nid != "" and ($used_list | index($nid) | not) and (is_local_ai | not)) |
      "\(.Id)\t\(.Size // 0)"
    ' <<<"$images_json" 2>/dev/null)

  ((${#PODMAN_PRUNE_IDS[@]})) || return 1
  SCAN_BYTES=$total
  return 0
}

scan_podman-images() {
  podman_collect_prunable || return 1
  ((SCAN_BYTES > 0)) || return 1
}

clean_podman-images() {
  if ! podman_collect_prunable; then
    return 0
  fi
  ((${#PODMAN_PRUNE_IDS[@]})) || return 0
  run podman rmi "${PODMAN_PRUNE_IDS[@]}"
}
