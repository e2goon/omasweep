#!/usr/bin/env bash

CHROMIUM_CACHE_DIRS=(
  "GrShaderCache" "ShaderCache" "GraphiteDawnCache" "GPUPersistentCache"
  "component_crx_cache" "Crash Reports/completed" "Crashpad/completed"
  "*/Code Cache" "*/GPUCache" "*/DawnCache" "*/DawnGraphiteCache" "*/DawnWebGPUCache"
)

# Chrome and Edge keep on-device AI models (Gemini Nano and friends) at the top
# of the profile. They download again, often several GB, so they stay opt-in.
target browser-ai-models "Browsers" review 0 "Browser AI models" "on-device models, several GB downloaded again when needed"

declare -A BROWSER_LOCK_PATH BROWSER_PREWARM_READY

chromium_browser() {
  local id=$1 label=$2 cache_dir=$3 config_dir=$4 process=$5 name lock model_dir
  lock=$(lock_token "$config_dir/SingletonLock")
  BROWSER_LOCK_PATH[$id]=$config_dir/SingletonLock
  target "$id" "Browsers" safe 0 "$label cache" "web cache only, logins and history stay" "name:$label $process $lock"
  paths "$id" "$cache_dir"
  for name in "${CHROMIUM_CACHE_DIRS[@]}"; do
    paths "$id" "$config_dir/$name"
  done
  for model_dir in OptGuideOnDeviceModel OptGuideOnDeviceClassifierModel optimization_guide_model_store; do
    app_path browser-ai-models "$config_dir/$model_dir" "$label" "$lock"
  done
}

default_browser_id() {
  have omarchy-cmd-default-browser || return 1
  case $(omarchy-cmd-default-browser 2>/dev/null) in
    chromium.desktop) printf 'chromium' ;;
    google-chrome.desktop) printf 'chrome' ;;
    brave-browser.desktop) printf 'brave' ;;
    brave-origin.desktop) printf 'brave-origin' ;;
    microsoft-edge.desktop) printf 'edge' ;;
    *) return 1 ;;
  esac
}

browser_prewarm_only() {
  local id=$1 lock_file=${BROWSER_LOCK_PATH[$1]:-} pid
  [[ -n $lock_file ]] || return 1
  pid=$(lock_pid "$lock_file") || return 1
  if [[ ${OMS_TEST:-} == 1 ]]; then
    [[ ${OMS_TEST_PREWARM_PID:-} == "$pid" ]] || return 1
  else
    [[ -r /proc/$pid/cmdline ]] || return 1
    tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null | grep -q -- '--keep-alive-for-test' || return 1
  fi
  [[ $(default_browser_id) == "$id" ]] || return 1
  have systemctl && systemctl --user is-active --quiet omarchy-browser-prewarm.service || return 1
  have omarchy-runs-browser && ! omarchy-runs-browser || return 1
  return 0
}

scan_chromium_browser() {
  local id=$1
  BROWSER_PREWARM_READY[$id]=0
  scan_paths "$id" || return 1
  if browser_prewarm_only "$id"; then
    SCAN_PREWARM=1
    BROWSER_PREWARM_READY[$id]=1
    SCAN_NOTE="${SCAN_NOTE:+$SCAN_NOTE · }will pause browser prewarm"
  fi
}

clean_chromium_browser() {
  local id=$1 lock_file=${BROWSER_LOCK_PATH[$1]:-} rc=0 wait_i
  if lock_alive "$lock_file"; then
    if ! browser_prewarm_only "$id"; then
      oplog "SKIPPED $id, $(busy_label "${T_BUSY[$id]}") is running"
      CLEAN_SKIPPED=1
      return 0
    fi
    run systemctl --user stop omarchy-browser-prewarm.service || {
      oplog "SKIPPED $id, could not pause browser prewarm"
      CLEAN_SKIPPED=1
      return 0
    }
    if [[ $DRY_RUN != 1 ]]; then
      for wait_i in {1..30}; do
        lock_alive "$lock_file" || break
        sleep 0.1
      done
      if lock_alive "$lock_file"; then
        run systemctl --user start omarchy-browser-prewarm.service || true
        oplog "SKIPPED $id, browser stayed open after stopping prewarm"
        CLEAN_SKIPPED=1
        return 0
      fi
    fi
    clean_paths "$id" || rc=$?
    run systemctl --user start omarchy-browser-prewarm.service || true
    return "$rc"
  fi
  clean_paths "$id"
}

scan_chromium() { scan_chromium_browser chromium; }
clean_chromium() { clean_chromium_browser chromium; }
scan_chrome() { scan_chromium_browser chrome; }
clean_chrome() { clean_chromium_browser chrome; }
scan_edge() { scan_chromium_browser edge; }
clean_edge() { clean_chromium_browser edge; }
scan_brave() { scan_chromium_browser brave; }
clean_brave() { clean_chromium_browser brave; }
scan_brave-origin() { scan_chromium_browser brave-origin; }
clean_brave-origin() { clean_chromium_browser brave-origin; }

firefox_browser() {
  local id=$1 label=$2 cache_dir=$3 profiles=$4 process=$5
  target "$id" "Browsers" safe 0 "$label cache" "web cache only, logins and history stay" "name:$label $(lock_token "$profiles/*/lock") $process"
  paths "$id" "$cache_dir"
}

chromium_browser chromium "Chromium" "$CACHE/chromium" "$CONFIG/chromium" ""
chromium_browser chrome "Chrome" "$CACHE/google-chrome" "$CONFIG/google-chrome" ""
chromium_browser edge "Edge" "$CACHE/microsoft-edge" "$CONFIG/microsoft-edge" ""
chromium_browser brave "Brave" "$CACHE/BraveSoftware/Brave-Browser" "$CONFIG/BraveSoftware/Brave-Browser" ""
chromium_browser brave-origin "Brave Origin" "$CACHE/BraveSoftware/Brave-Origin" "$CONFIG/BraveSoftware/Brave-Origin" ""
chromium_browser vivaldi "Vivaldi" "$CACHE/vivaldi" "$CONFIG/vivaldi" ""
chromium_browser opera "Opera" "$CACHE/opera" "$CONFIG/opera" "opera"
target ladybird "Browsers" safe 0 "Ladybird cache" "web cache only, logins and history stay" "Ladybird WebContent"
paths ladybird "$CACHE/Ladybird"
firefox_browser firefox "Firefox" "$CACHE/mozilla/firefox" "$HOME/.mozilla/firefox" "firefox"
firefox_browser zen "Zen" "$CACHE/zen" "$HOME/.zen" "zen zen-bin"
firefox_browser librewolf "LibreWolf" "$CACHE/librewolf" "$HOME/.librewolf" "librewolf"
