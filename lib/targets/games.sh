#!/usr/bin/env bash

STEAM_DIR=$DATA/Steam

target steam-cache "Games" safe 0 "Steam web cache and logs" "store pages and logs, games stay" "steam steamwebhelper"
paths steam-cache "$STEAM_DIR/appcache/httpcache" "$STEAM_DIR/config/htmlcache" "$STEAM_DIR/logs"
target steam-shaders "Games" review 0 "Steam shader cache" "rebuilt on next launch with some stutter" "steam steamwebhelper fossilize_replay"
paths steam-shaders "$STEAM_DIR/steamapps/shadercache"
target wine-caches "Games" review 0 "Wine and launcher caches" "winetricks, Wine .msi, Lutris installers, Heroic images" "wine wine64 wineserver lutris heroic"
paths wine-caches "$CACHE/winetricks" "$HOME/.winetrickscache" "$CACHE/lutris/installer" "$CONFIG/heroic/images-cache"

WINE_MSI_FILES=()

scan_wine-caches() {
  local base_ok=0 base_bytes=0 msi msi_bytes=0
  WINE_MSI_FILES=()
  if scan_paths wine-caches; then
    base_ok=1
    base_bytes=$SCAN_BYTES
  fi
  if [[ -d $CACHE/wine && ! -L $CACHE/wine ]] && path_confined "$CACHE/wine" 0 && ! path_covered "$CACHE/wine" && ! has_nested_mount "$CACHE/wine"; then
    while IFS= read -r msi; do
      path_confined "$msi" 0 || continue
      path_covered "$msi" && continue
      WINE_MSI_FILES+=("$msi")
    done < <(find "$CACHE/wine" -maxdepth 1 -type f -name '*.msi' 2>/dev/null)
  fi
  ((base_ok || ${#WINE_MSI_FILES[@]})) || return 1
  if ((${#WINE_MSI_FILES[@]})); then
    msi_bytes=$(size_of "${WINE_MSI_FILES[@]}")
  fi
  SCAN_BYTES=$((base_bytes + msi_bytes))
}

clean_wine-caches() {
  local failed=0 msi
  clean_paths wine-caches || failed=1
  for msi in "${WINE_MSI_FILES[@]}"; do
    remove_path "$msi" || failed=1
  done
  return "$failed"
}
