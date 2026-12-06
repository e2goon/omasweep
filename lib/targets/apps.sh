#!/usr/bin/env bash

ELECTRON_CACHE_DIRS=("Cache" "Code Cache" "GPUCache" "DawnCache" "DawnGraphiteCache" "DawnWebGPUCache"
  "GrShaderCache" "ShaderCache" "CachedData" "CachedExtensionVSIXs" "CachedProfilesData" "Crashpad/completed")
BROWSER_CONFIG_DIRS=" chromium google-chrome google-chrome-beta google-chrome-unstable microsoft-edge BraveSoftware vivaldi opera "

target app-caches "Apps" safe 0 "Desktop app caches" "Electron and Chromium-based apps"
target flatpak-caches "Apps" safe 0 "Flatpak app caches" "cache folders under .var/app, app data and models stay"
target webkitgtk "Apps" safe 0 "WebKitGTK cache" "HTTP and media cache, site data stays" "WebKitNetworkProcess WebKitWebProcess"
paths webkitgtk "$CACHE/webkitgtk/WebKitCache" "$CACHE/webkitgtk/MediaCache"
target telegram "Apps" safe 0 "Telegram cache" "cached media, messages and logins stay" "telegram-desktop Telegram"
paths telegram "$DATA/TelegramDesktop/tdata/user_data*/cache" "$DATA/TelegramDesktop/tdata/user_data*/media_cache"
target thunderbird "Apps" safe 0 "Thunderbird cache" "network cache only, mail stays" "thunderbird thunderbird-bin betterbird"
paths thunderbird "$CACHE/thunderbird/*/cache2"
target spotify "Apps" review 0 "Spotify cache" "includes songs saved for offline listening" "spotify"
paths spotify "$CACHE/spotify"
target kdenlive "Apps" review 0 "Kdenlive render cache" "proxy clips and previews, rebuilt when a project opens" "kdenlive"
paths kdenlive "$CACHE/kdenlive"
target gpu-shaders "Apps" review 0 "GPU shader caches" "up to 4 GiB each on Omarchy 4.6, games stutter while rebuilding"
paths gpu-shaders "$CACHE/mesa_shader_cache" "$CACHE/mesa_shader_cache_db" "$CACHE/radv_builtin_shaders" \
  "$CACHE/nvidia/GLCache" "$HOME/.nv/GLCache" "$HOME/.nv/ComputeCache" "$CACHE/lutris/shaders"

APP_NAMES=()

discover_app_caches() {
  local dir app name process escaped arg_match sub busy
  for dir in "$CONFIG"/*/; do
    dir=${dir%/}
    app=${dir##*/}
    [[ $BROWSER_CONFIG_DIRS == *" $app "* ]] && continue
    [[ -d $dir/GPUCache || -d "$dir/Code Cache" ]] || continue
    path_confined "$dir" 0 || continue
    name=${app// /%20}
    process=${app,,}
    process=${process// /-}
    busy="name:$name $process $(lock_token "$dir/SingletonLock")"
    if ((${#app} >= 4)); then
      escaped=$(printf '%s' "$app" | sed 's/[][\.^$*+?(){}|]/\\&/g')
      arg_match=${escaped// /%20}
      busy="$busy imatch:(^|[/[:space:]_-])${arg_match}([/[:space:]._-]|$)"
    fi
    for sub in "${ELECTRON_CACHE_DIRS[@]}"; do
      app_path app-caches "$dir/$sub" "$app" "$busy"
    done
    APP_NAMES+=("$app")
  done
}

scan_app-caches() {
  scan_paths app-caches || return 1
  SCAN_NOTE=$(preview_list 3 "${APP_NAMES[@]}")
}

discover_flatpak_caches() {
  local dir app child cname sub
  shopt -s nullglob dotglob
  for dir in "$HOME"/.var/app/*/cache; do
    [[ -d $dir && ! -L $dir ]] || continue
    path_confined "$dir" 0 || continue
    app=${dir%/cache}
    app=${app##*/}
    for child in "$dir"/*; do
      [[ -e $child && ! -L $child ]] || continue
      cname=${child##*/}
      case $cname in
        ms-playwright | puppeteer | Cypress | huggingface | torch | whisper | lm-studio | ollama | \
        mesa_shader_cache | mesa_shader_cache_db | radv_builtin_shaders | nvidia)
          continue
          ;;
        JetBrains)
          app_path flatpak-caches "$child/*/log" "$app" "name:$app flatpak:$app"
          ;;
        Google)
          app_path flatpak-caches "$child/AndroidStudio*/log" "$app" "name:$app flatpak:$app"
          for sub in "$child"/*; do
            [[ -e $sub && ! -L $sub ]] || continue
            [[ ${sub##*/} == AndroidStudio* ]] && continue
            app_path flatpak-caches "$sub" "$app" "name:$app flatpak:$app"
          done
          ;;
        lutris)
          app_path flatpak-caches "$child/installer" "$app" "name:$app flatpak:$app"
          ;;
        deno)
          for sub in deps remote gen npm registries; do
            app_path flatpak-caches "$child/$sub" "$app" "name:$app flatpak:$app"
          done
          ;;
        *)
          app_path flatpak-caches "$child" "$app" "name:$app flatpak:$app"
          ;;
      esac
    done
  done
  shopt -u nullglob dotglob
}

clean_flatpak-caches() {
  local path failed=0
  reset_busy_cache
  resolve_paths flatpak-caches
  for path in "${PATH_LIST[@]}"; do
    if [[ -d $path && ! -L $path ]]; then
      clear_contents "$path" || failed=1
    else
      remove_path "$path" || failed=1
    fi
  done
  return "$failed"
}

before_scan discover_app_caches discover_flatpak_caches

# Qt Quick apps (Omarchy 4.6 apps: folio, omaview, plain, fantasi, flowtunes,
# signed, omawrite, omacalc, hype, monologue, omacut) keep compiled QML and
# shader caches they rebuild on the next start.
target qt-caches "Apps" safe 0 "Qt app caches" "compiled QML and shader caches for Omarchy and Qt apps"
paths qt-caches "$CACHE"/*/qmlcache "$CACHE"/*/*/qmlcache \
  "$CACHE"/*/qtshadercache-* "$CACHE"/*/*/qtshadercache-* \
  "$CACHE"/*/qtpipelinecache-* "$CACHE"/*/*/qtpipelinecache-*
target zed "Apps" safe 0 "Zed caches and logs" "temp files, logs, and its npm cache, extensions and settings stay" "zed zeditor zed-editor"
paths zed "$CACHE/zed" "$DATA/zed/logs" "$DATA/zed/node/cache" "$DATA/zed/node/node-v*/cache"
