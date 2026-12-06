#!/usr/bin/env bash

MISE_CACHE_DIR_SAFE=$(valid_tool_home "${MISE_CACHE_DIR:-}" "$CACHE/mise")
COREPACK_DIR_SAFE=$(valid_tool_home "${COREPACK_HOME:-}" "$CACHE/node/corepack" v1 lastKnownGood.json)
CARGO_DIR_SAFE=$(valid_tool_home "${CARGO_HOME:-}" "$HOME/.cargo" registry/index)
RUSTUP_DIR_SAFE=$(valid_tool_home "${RUSTUP_HOME:-}" "$HOME/.rustup" toolchains settings.toml)

target mise "Developer tools" safe 0 "Old mise tool versions" "mise prune" "mise"
target mise-cache "Developer tools" safe 0 "mise download cache" "mise cache clear" "mise"
paths mise-cache "$MISE_CACHE_DIR_SAFE"
target ai-cli-versions "Developer tools" safe 0 "Old AI CLI versions" "keeps the active and one previous version" "claude codex cursor-agent copilot"
target aur "Developer tools" safe 0 "AUR build cache" "yay, paru, and pikaur clones" "yay paru pikaur makepkg"
paths aur "$CACHE/yay" "$CACHE/paru" "$CACHE/pikaur"

target npm "Developer tools" safe 0 "npm cache" "downloaded again on install" "npm npx"
paths npm "$HOME/.npm/_cacache" "$HOME/.npm/_logs" "$HOME/.npm/_prebuilds"
target pnpm "Developer tools" safe 0 "pnpm metadata cache" "registry metadata" "pnpm"
paths pnpm "$CACHE/pnpm"
target pnpm-store "Developer tools" safe 0 "pnpm store" "packages no project uses" "pnpm"
target yarn "Developer tools" safe 0 "Yarn cache" "downloaded again on install" "yarn"
paths yarn "$CACHE/yarn" "$HOME/.yarn/berry/cache"
target bun "Developer tools" safe 0 "Bun cache" "downloaded again on install" "bun bunx"
paths bun "$HOME/.bun/install/cache" "$CACHE/bun" "$CACHE/.bun"
target deno "Developer tools" safe 0 "Deno cache" "remote imports and compiled cache, storage stays" "deno"
paths deno "$CACHE/deno/deps" "$CACHE/deno/remote" "$CACHE/deno/gen" "$CACHE/deno/npm" "$CACHE/deno/registries"
target corepack "Developer tools" safe 0 "Corepack cache" "package manager downloads" "corepack node pnpm yarn"
paths corepack "$COREPACK_DIR_SAFE"

target uv "Developer tools" safe 0 "uv cache" "unused entries only, up to this size" "uv uvx"
paths uv "$CACHE/uv"
target pip "Developer tools" safe 0 "pip cache" "downloaded again on install" "pip pip3"
paths pip "$CACHE/pip"
target poetry "Developer tools" safe 0 "Poetry cache" "downloaded again on install" "poetry"
paths poetry "$CACHE/pypoetry/cache" "$CACHE/pypoetry/artifacts"

target go-build "Developer tools" safe 0 "Go build cache" "rebuilt on next build" "go gopls"
target go-mod "Developer tools" review 0 "Go module cache" "every module, downloaded again on build" "go gopls"
target cargo "Developer tools" safe 0 "Cargo download cache" "crate archives, sources stay" "cargo rustc rustdoc clippy-driver cargo-nextest"
paths cargo "$CARGO_DIR_SAFE/registry/cache"
target rustup "Developer tools" safe 0 "rustup downloads" "toolchains stay" "rustup rustup-init cargo rustc rustdoc clippy-driver cargo-nextest rustfmt cargo-clippy"
paths rustup "$RUSTUP_DIR_SAFE/downloads" "$RUSTUP_DIR_SAFE/tmp"

target gradle "Developer tools" safe 0 "Gradle build cache" "build cache and daemon logs, dependencies stay" "match:GradleDaemon"
paths gradle "$HOME/.gradle/caches/build-cache-*" "$HOME/.gradle/daemon" "$HOME/.gradle/notifications" "$HOME/.gradle/workers"
target composer "Developer tools" safe 0 "Composer cache" "downloaded again on install" "composer php"
paths composer "$CACHE/composer" "$HOME/.composer/cache"
target ruby "Developer tools" safe 0 "RubyGems and Bundler cache" "downloaded gem archives and specs" "gem ruby bundle"
paths ruby "$HOME/.gem/ruby/*/cache" "$HOME/.gem/specs" "$HOME/.bundle/cache" "$DATA/mise/installs/ruby/*/lib/ruby/gems/*/cache"
target dotnet "Developer tools" safe 0 "NuGet HTTP cache" "installed packages stay" "dotnet"
paths dotnet "$DATA/NuGet/http-cache" "$DATA/NuGet/v3-cache" "$DATA/NuGet/plugins-cache"
target beam "Developer tools" safe 0 "Hex and rebar3 cache" "Elixir and Erlang downloads" "mix elixir erl beam.smp"
paths beam "$HOME/.hex/packages" "$HOME/.hex/cache" "$CACHE/rebar3"
target zig "Developer tools" safe 0 "Zig global cache" "rebuilt on next build" "zig"
paths zig "$CACHE/zig"
target ccache "Developer tools" safe 0 "ccache" "compiler cache" "ccache"
paths ccache "$CACHE/ccache"
target opam "Developer tools" safe 0 "opam download cache" "OCaml package archives" "opam"
paths opam "$HOME/.opam/download-cache"
target android "Developer tools" safe 0 "Android build cache" "SDK and emulators stay" "match:gradle"
paths android "$HOME/.android/cache" "$HOME/.android/build-cache"
target tool-caches "Developer tools" safe 0 "Small tool caches" "build, lint, language server, and updater caches"
app_path tool-caches "$CACHE/node-gyp" "node-gyp" "node-gyp node"
app_path tool-caches "$HOME/.node-gyp" "node-gyp" "node-gyp node"
app_path tool-caches "$CACHE/electron" "Electron" ""
app_path tool-caches "$CACHE/electron-builder" "Electron" ""
app_path tool-caches "$CACHE/typescript" "TypeScript (editor/node)" "tsserver node code code-oss code-insiders codium vscodium cursor windsurf zed zed-editor match:tsserver match:vtsls match:typescript-language-server"
app_path tool-caches "$CACHE/vite" "Vite" "node"
app_path tool-caches "$CACHE/webpack" "webpack" "node"
app_path tool-caches "$CACHE/eslint" "ESLint" "node"
app_path tool-caches "$CACHE/prettier" "Prettier" "node"
app_path tool-caches "$HOME/.turbo/cache" "Turbo" "turbo node"
app_path tool-caches "$HOME/.parcel-cache" "Parcel" "parcel node"
app_path tool-caches "$HOME/.expo/expo-go" "Expo" "node"
app_path tool-caches "$HOME/.expo/android-apk-cache" "Expo" "node"
app_path tool-caches "$HOME/.expo/native-modules-cache" "Expo" "node"
app_path tool-caches "$HOME/.expo/schema-cache" "Expo" "node"
app_path tool-caches "$HOME/.expo/template-cache" "Expo" "node"
app_path tool-caches "$HOME/.expo/versions-cache" "Expo" "node"
app_path tool-caches "$CACHE/ruff" "Ruff" "ruff"
app_path tool-caches "$CACHE/mypy" "mypy" "mypy dmypy"
app_path tool-caches "$CACHE/pre-commit" "pre-commit" "pre-commit"
app_path tool-caches "$CACHE/prisma" "Prisma" "prisma node"
app_path tool-caches "$HOME/.pyenv/cache" "pyenv" "pyenv python-build"
app_path tool-caches "$HOME/.rbenv/cache" "rbenv" "rbenv ruby-build"
app_path tool-caches "$CACHE/sccache" "sccache" "sccache"
app_path tool-caches "$CACHE/terraform" "Terraform" "terraform"
app_path tool-caches "$HOME/.dartServer/.analysis-driver" "Dart" "dart"
app_path tool-caches "$HOME/.docker/buildx/cache" "Docker Buildx" "docker docker-buildx buildx buildkitd"
if [[ -n ${USER:-} ]]; then
  app_path tool-caches "$CACHE/bazel/_bazel_${USER}/cache/repos" "Bazel" "bazel bazelisk java"
fi
for mcp_leaf in Cache "Code Cache" GPUCache DawnGraphiteCache DawnWebGPUCache; do
  app_path tool-caches "$CACHE/ms-playwright/mcp-*/Default/$mcp_leaf" "Playwright MCP" "match:playwright"
  app_path tool-caches "$CACHE/ms-playwright-mcp/mcp-*/Default/$mcp_leaf" "Playwright MCP" "match:playwright"
done
unset mcp_leaf
app_path tool-caches "$CACHE/antigravity-updater" "App updaters" ""
app_path tool-caches "$CACHE/t3code-updater" "App updaters" ""

target gh "Developer tools" safe 0 "GitHub CLI cache" "gh config clear-cache" "gh"
paths gh "$CACHE/gh"
target cloud-cli "Developer tools" safe 0 "Cloud CLI caches and logs" "kubectl discovery/http cache, gcloud and Azure logs, credentials stay" "kubectl k9s az match:gcloud match:azure\\.cli"
paths cloud-cli "$HOME/.kube/cache/discovery" "$HOME/.kube/cache/http" "$CONFIG/gcloud/logs" "$HOME/.azure/logs"

target test-browsers "Developer tools" review 0 "Test browsers" "Playwright, Puppeteer, Cypress, downloaded again on next run" "match:playwright match:puppeteer Cypress"
paths test-browsers "$CACHE/ms-playwright/chromium*" "$CACHE/ms-playwright/firefox*" \
  "$CACHE/ms-playwright/webkit*" "$CACHE/ms-playwright/ffmpeg*" \
  "$CACHE/puppeteer" "$CACHE/Cypress"
target jetbrains "Developer tools" safe 0 "JetBrains IDE logs" "IDE logs, Local History and indexes stay" "idea pycharm webstorm goland clion rustrover rider phpstorm rubymine datagrip dataspell aqua fleet studio match:com\\.intellij"
paths jetbrains "$CACHE/JetBrains/*/log" "$CACHE/Google/AndroidStudio*/log"
target editor-extensions "Developer tools" safe 0 "Old editor extensions" "extensions marked obsolete after updates"
target oh-my-zsh "Developer tools" safe 0 "Oh My Zsh cache" "keeps completions/"

scan_mise() {
  have mise || return 1
  local output count list=()
  output=$(mise prune --dry-run 2>&1) || return 1
  count=$(grep -c 'is prunable' <<<"$output")
  ((count > 0)) || return 1
  mapfile -t list < <(sed -n 's/.*\[dryrun\] *remove \(.*\)$/\1/p' <<<"$output")
  SCAN_BYTES=$(size_of "${list[@]/#\~/$HOME}")
  SCAN_NOTE="$(plural "$count" version) no config needs"
}

clean_mise() {
  run mise prune -y
}

clean_mise-cache() {
  tool_or_paths mise-cache "$MISE_CACHE_DIR_SAFE" mise cache clear
}

OLD_VERSIONS=()

exe_in_use() {
  local entry=$1 resolved=$2 exe
  for exe in "${PROC_EXES[@]}"; do
    [[ $exe == "$entry" || $exe == "$entry/"* || $exe == "$resolved" || $exe == "$resolved/"* ]] && return 0
  done
  return 1
}

old_versions() {
  local dir=$1 link=$2 active top others=() entry resolved
  [[ -d $dir && -L $link ]] || return 0
  path_confined "$dir" 0 || return 0
  active=$(readlink -f "$link")
  [[ -e $active && $active == "$dir"/* ]] || return 0
  top=${active#"$dir"/}
  top=$dir/${top%%/*}
  mapfile -t others < <(find "$dir" -mindepth 1 -maxdepth 1 ! -path "$top" -printf '%T@\t%p\n' 2>/dev/null | sort -rn | cut -f2-)
  ((${#others[@]} > 1)) || return 0
  proc_exes_snapshot
  for entry in "${others[@]:1}"; do
    path_covered "$entry" && continue
    has_nested_mount "$entry" && continue
    resolved=$(readlink -f -- "$entry" 2>/dev/null || printf '%s' "$entry")
    exe_in_use "$entry" "$resolved" && continue
    OLD_VERSIONS+=("$entry")
  done
}

scan_ai-cli-versions() {
  OLD_VERSIONS=()
  old_versions "$DATA/claude/versions" "$HOME/.local/bin/claude"
  old_versions "$DATA/codex/versions" "$HOME/.local/bin/codex"
  old_versions "$DATA/cursor-agent/versions" "$HOME/.local/bin/cursor-agent"
  local copilot
  for copilot in "$HOME"/.copilot/pkg/*; do
    old_versions "$copilot" "$HOME/.local/bin/copilot"
  done
  ((${#OLD_VERSIONS[@]})) || return 1
  SCAN_BYTES=$(size_of "${OLD_VERSIONS[@]}")
  SCAN_NOTE="$(plural ${#OLD_VERSIONS[@]} version), keeps the active and one previous"
}

clean_ai-cli-versions() {
  local entry failed=0
  for entry in "${OLD_VERSIONS[@]}"; do
    remove_path "$entry" || failed=1
  done
  return "$failed"
}

scan_pnpm-store() {
  have pnpm || return 1
  local stores=()
  mapfile -t stores < <(compgen -G "$DATA/pnpm/store/v*/files")
  ((${#stores[@]})) || return 1
  SCAN_BYTES=$(file_bytes "${stores[@]}" -type f -links 1)
}

clean_pnpm-store() {
  run pnpm store prune
}

clean_uv() {
  have uv || return 0
  tool_or_paths uv "$CACHE/uv" uv cache prune
}

go_env_dir() {
  local name=$1 fallback=$2 dir=""
  have go && dir=$(go env "$name" 2>/dev/null)
  printf '%s' "${dir:-$fallback}"
}

go_mod_dir() {
  go_env_dir GOMODCACHE "$HOME/go/pkg/mod"
}

go_build_dir() {
  go_env_dir GOCACHE "$CACHE/go-build"
}

# Run go from / with the local toolchain and clean GOFLAGS, so a go.mod in the
# current directory or user flags cannot fail or download a toolchain.
go_clean() {
  local id=$1 flag=$2 bytes=${R_BYTES[$id]:-0} secs=60
  ((bytes > 0)) && secs=$((60 + bytes / 1073741824 * 15))
  ((secs > 300)) && secs=300
  run env -C / -u GOFLAGS GOTOOLCHAIN=local timeout "$secs" go clean "$flag"
}

go_cache_scan() {
  local dir=$1
  [[ -d $dir && ! -L $dir ]] && path_confined "$dir" 0 && ! path_covered "$dir" && ! has_nested_mount "$dir" || return 1
  SCAN_BYTES=$(size_of "$dir")
}

go_cache_clean() {
  local id=$1 dir=$2 flag=$3
  if have go && ! protected_inside "$dir"; then
    go_clean "$id" "$flag"
  else
    clear_contents "$dir"
  fi
}

scan_go-mod() {
  go_cache_scan "$(go_mod_dir)"
}

clean_go-mod() {
  go_cache_clean go-mod "$(go_mod_dir)" -modcache
}

scan_go-build() {
  go_cache_scan "$(go_build_dir)"
}

clean_go-build() {
  go_cache_clean go-build "$(go_build_dir)" -cache
}

clean_gh() {
  tool_or_paths gh "$CACHE/gh" gh config clear-cache
}

OBSOLETE_EXTENSIONS=()
OBSOLETE_EXT_BUSY=()
EDITOR_EXT_SPECS=(
  "$HOME/.vscode/extensions|VS Code|code"
  "$HOME/.vscode-insiders/extensions|VS Code Insiders|code-insiders"
  "$HOME/.vscode-oss/extensions|VSCodium|codium vscodium code-oss"
  "$HOME/.cursor/extensions|Cursor|cursor"
)

scan_editor-extensions() {
  OBSOLETE_EXTENSIONS=()
  OBSOLETE_EXT_BUSY=()
  local spec root label busy key open=()
  for spec in "${EDITOR_EXT_SPECS[@]}"; do
    IFS='|' read -r root label busy <<<"$spec"
    [[ -d $root && ! -L $root && -f $root/.obsolete && ! -L $root/.obsolete ]] || continue
    path_confined "$root" 0 || continue
    if busy_spec "$busy"; then
      open+=("$label")
      continue
    fi
    while IFS= read -r key; do
      [[ $key =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]] || continue
      [[ -d $root/$key && ! -L $root/$key ]] || continue
      path_confined "$root/$key" 0 || continue
      path_covered "$root/$key" && continue
      has_nested_mount "$root/$key" && continue
      OBSOLETE_EXTENSIONS+=("$root/$key")
      OBSOLETE_EXT_BUSY+=("$busy")
    done < <(grep -oE '"[^"\\]+"[[:space:]]*:[[:space:]]*true' "$root/.obsolete" 2>/dev/null | sed -E 's/^"([^"]+)".*/\1/')
  done
  if ((${#OBSOLETE_EXTENSIONS[@]} == 0)); then
    ((${#open[@]})) || return 1
    SCAN_BYTES=0
    SCAN_BUSY=$(preview_list 2 "${open[@]}")
    return 0
  fi
  ((${#open[@]})) && SCAN_OPEN=$(preview_list 2 "${open[@]}")
  SCAN_BYTES=$(size_of "${OBSOLETE_EXTENSIONS[@]}")
}

clean_editor-extensions() {
  local i ext failed=0
  for i in "${!OBSOLETE_EXTENSIONS[@]}"; do
    ext=${OBSOLETE_EXTENSIONS[$i]}
    if busy_spec "${OBSOLETE_EXT_BUSY[$i]}"; then
      oplog "SKIPPED $ext, $(busy_label "${OBSOLETE_EXT_BUSY[$i]}") is running"
      continue
    fi
    remove_path "$ext" || failed=1
  done
  return "$failed"
}

OH_MY_ZSH_ITEMS=()

scan_oh-my-zsh() {
  local dir="$HOME/.oh-my-zsh/cache" child
  OH_MY_ZSH_ITEMS=()
  [[ -d $dir && ! -L $dir ]] && path_confined "$dir" 0 && ! path_covered "$dir" && ! has_nested_mount "$dir" || return 1
  shopt -s nullglob dotglob
  for child in "$dir"/*; do
    [[ ${child##*/} == completions ]] && continue
    [[ ! -L $child ]] || continue
    path_covered "$child" && continue
    has_nested_mount "$child" && continue
    OH_MY_ZSH_ITEMS+=("$child")
  done
  shopt -u nullglob dotglob
  ((${#OH_MY_ZSH_ITEMS[@]})) || return 1
  SCAN_BYTES=$(size_of "${OH_MY_ZSH_ITEMS[@]}")
}

clean_oh-my-zsh() {
  local child failed=0
  for child in "${OH_MY_ZSH_ITEMS[@]}"; do
    remove_path "$child" || failed=1
  done
  return "$failed"
}
