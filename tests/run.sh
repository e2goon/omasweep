#!/usr/bin/env bash

set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
OMS=$ROOT/bin/oms
WORK=$(mktemp -d)
SANDBOX=$WORK/home
OUTSIDE=$WORK/outside
STUBS=$WORK/stubs
CALLS=$WORK/calls
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT

passed=0
failed=0

ok() {
  printf '  \e[32m✓\e[0m %s\n' "$1"
  passed=$((passed + 1))
}

fail() {
  printf '  \e[31m✗\e[0m %s\n' "$1"
  failed=$((failed + 1))
}

check() {
  local name=$1
  shift
  if "$@" >/dev/null 2>&1; then ok "$name"; else fail "$name"; fi
}

target_is() {
  jq -e --arg id "$1" ".targets[] | select(.id == \$id) | $2" <<<"$json"
}

called() {
  grep -qxF -- "$1" "$CALLS"
}

not_called() {
  ! grep -qF -- "$1" "$CALLS"
}

oms() {
  : >"$CALLS"
  env HOME="$SANDBOX" PATH="$STUBS:$PATH" \
    XDG_CACHE_HOME="$SANDBOX/.cache" XDG_DATA_HOME="$SANDBOX/.local/share" \
    XDG_CONFIG_HOME="$SANDBOX/.config" XDG_STATE_HOME="$SANDBOX/.local/state" \
    OMS_PROJECT_DIRS="$SANDBOX/Work" OMS_JOURNAL_DIR="$SANDBOX/journal" \
    OMS_COREDUMP_DIR="$SANDBOX/coredump" OMS_PACMAN_CACHE_DIR="$SANDBOX/pkg" \
    OMS_DOCKER_SOCKET="$WORK/docker.sock" \
    OMS_DOCKER_ROOT="$SANDBOX/docker-root" \
    OMS_TEST=1 OMS_TEST_CALLS="$CALLS" \
    OMS_TEST_PROJECT_PROC_PATHS="${OMS_TEST_PROJECT_PROC_PATHS-}" \
    NO_COLOR=1 \
    "$OMS" "$@"
}

rejects() {
  ! oms "$@" </dev/null >/dev/null 2>&1
}

prints_version() {
  oms "$1" | grep -q '^omasweep '
}

stub() {
  {
    printf '#!/usr/bin/env bash\n'
    cat
  } >"$STUBS/$1"
  chmod +x "$STUBS/$1"
}

make_stubs() {
  mkdir -p "$STUBS"
  stub sudo <<'EOF'
echo "sudo $*" >>"$OMS_TEST_CALLS"
[[ ${FAKE_SUDO:-allow} == deny ]] && exit 1
export FAKE_ROOT=1
[[ $1 == -n ]] && shift
[[ $1 == -v || $1 == true ]] && exit 0
exec "$@"
EOF
  stub paccache <<'EOF'
if [[ " $* " == *" -d"* ]]; then
  echo "==> finished dry run: 3 candidates (disk space saved: 1.50 MiB)"
else
  echo "paccache $*" >>"$OMS_TEST_CALLS"
fi
EOF
  stub pacman <<'EOF'
echo "pacman $*" >>"$OMS_TEST_CALLS"
EOF
  stub journalctl <<'EOF'
echo "journalctl $*" >>"$OMS_TEST_CALLS"
EOF
  stub mise <<'EOF'
if [[ "$*" == "prune --dry-run" ]]; then
  echo "mise node@20.0.0 is prunable: not required by any config"
  echo "mise node@20.0.0 [dryrun]    remove ~/.local/share/mise/installs/node/20.0.0"
else
  echo "mise $*" >>"$OMS_TEST_CALLS"
  exit "${FAKE_MISE_EXIT:-0}"
fi
EOF
  stub docker <<'EOF'
[[ ${FAKE_DOCKER_GROUP:-yes} == no && -z ${FAKE_ROOT:-} ]] && exit 1
case $1 in
  info) exit 0 ;;
  system) printf "Images\t1.5GB (10%%)\nBuild Cache\t2GB\n" ;;
  *) echo "docker $*" >>"$OMS_TEST_CALLS" ;;
esac
EOF
  stub uv <<'EOF'
echo "uv $*" >>"$OMS_TEST_CALLS"
EOF
  stub go <<'EOF'
if [[ "$*" == "env GOMODCACHE" ]]; then
  echo "$HOME/go/pkg/mod"
elif [[ "$*" == "env GOCACHE" ]]; then
  echo "$HOME/.cache/go-build"
else
  echo "go $*" >>"$OMS_TEST_CALLS"
fi
EOF
  stub flatpak <<'EOF'
case $1 in
  ps) printf "%s\n" ${FAKE_FLATPAK_RUNNING:-} ;;
  list) echo org.freedesktop.Platform ;;
  *) echo "flatpak $*" >>"$OMS_TEST_CALLS" ;;
esac
EOF
  stub gh <<'EOF'
echo "gh $*" >>"$OMS_TEST_CALLS"
EOF
  stub fuser <<'EOF'
[[ -n ${FAKE_REAL_FUSER:-} ]] && exec /usr/bin/fuser "$@"
for file in ${FAKE_OPEN:-}; do
  [[ " $* " == *" $file "* ]] && exit 0
done
exit 1
EOF
  stub omarchy-show-done <<'EOF'
echo "omarchy-show-done $*" >>"$OMS_TEST_CALLS"
EOF
  stub pnpm <<'EOF'
echo "pnpm $*" >>"$OMS_TEST_CALLS"
EOF
  stub ps <<'EOF'
if [[ -n ${FAKE_REAL_PS:-} || " $* " == *" -p "* ]]; then
  exec /usr/bin/ps "$@"
fi
case "$*" in
  *comm=*) printf "%s\n" ${FAKE_RUNNING:-} ;;
  *args=*)
    for name in ${FAKE_RUNNING:-}; do echo "100 $name"; done
    [[ -n ${FAKE_ARGS:-} ]] && echo "101 $FAKE_ARGS"
    ;;
esac
exit 0
EOF
}

blob() {
  mkdir -p "$(dirname "$1")"
  head -c "$2" /dev/urandom >"$1"
}

seed() {
  chmod -R u+w "$SANDBOX" "$OUTSIDE" 2>/dev/null
  rm -rf "$SANDBOX" "$OUTSIDE"
  mkdir -p "$SANDBOX/.config/omasweep" "$OUTSIDE"

  blob "$SANDBOX/.npm/_cacache/content/blob" 400000
  chmod 444 "$SANDBOX/.npm/_cacache/content/blob"
  chmod 555 "$SANDBOX/.npm/_cacache/content"
  blob "$SANDBOX/.npm/_cacache/keep me/file" 100000
  blob "$SANDBOX/.cache/thumbnails/large/a.png" 100000
  blob "$SANDBOX/.cache/uv/wheels/a.whl" 100000
  blob "$SANDBOX/.cache/chromium/Default/Cache/data" 100000
  blob "$SANDBOX/.local/share/Trash/files/a.txt" 10
  blob "$SANDBOX/.local/share/mise/installs/node/20.0.0/bin/node" 200000
  blob "$SANDBOX/.local/share/mise/installs/node/22.0.0/bin/node" 200000
  blob "$SANDBOX/Work/old/node_modules/pkg/index.js" 100000
  touch -d '90 days ago' "$SANDBOX/Work/old/node_modules/pkg/index.js" "$SANDBOX/Work/old/node_modules/pkg" \
    "$SANDBOX/Work/old/node_modules" "$SANDBOX/Work/old"
  blob "$SANDBOX/Work/new/node_modules/pkg/index.js" 10
  blob "$SANDBOX/.local/share/pnpm/store/v11/files/00/unused" 300000
  blob "$SANDBOX/.local/share/pnpm/store/v11/files/01/linked" 200000
  blob "$SANDBOX/.local/share/pnpm/store/v11/index.db" 50000
  ln "$SANDBOX/.local/share/pnpm/store/v11/files/01/linked" "$SANDBOX/Work/new/node_modules/pkg/linked.js"
  blob "$SANDBOX/journal/abc/system@0001.journal" 100000
  touch -d '60 days ago' "$SANDBOX/journal/abc/system@0001.journal"
  mkdir -p "$SANDBOX/journal/locked"
  chmod 000 "$SANDBOX/journal/locked"
  blob "$SANDBOX/.cache/uv/keep/pinned.whl" 10
  blob "$SANDBOX/Work/tab$(printf '\t')proj/package.json" 10
  blob "$SANDBOX/Work/tab$(printf '\t')proj/node_modules/pkg/index.js" 10
  find "$SANDBOX/Work/tab$(printf '\t')proj" -exec touch -h -d '90 days ago' {} +
  blob "$SANDBOX/coredump/core.app.1000.zst" 100000
  blob "$SANDBOX/pkg/download-abc/partial.part" 1000

  blob "$SANDBOX/.cargo/registry/cache/index/serde.crate" 100000
  blob "$SANDBOX/.cargo/registry/src/index/serde/lib.rs" 100000
  blob "$SANDBOX/.gradle/caches/build-cache-1/entry" 100000
  blob "$SANDBOX/.gradle/caches/modules-2/files/dep.jar" 100000
  blob "$SANDBOX/go/pkg/mod/example.com/m/go.mod" 100000

  blob "$SANDBOX/.config/Obsidian/GPUCache/data_0" 100000
  blob "$SANDBOX/.config/Obsidian/Local Storage/leveldb/000003.log" 10
  blob "$SANDBOX/.config/Obsidian/Cookies" 10
  blob "$SANDBOX/.config/Busy App/Code Cache/js/index" 100000
  ln -s "$(hostname)-$$" "$SANDBOX/.config/Busy App/SingletonLock"
  blob "$SANDBOX/.config/chromium/Default/GPUCache/data_0" 100000
  blob "$SANDBOX/.config/chromium/Default/History" 10
  blob "$SANDBOX/.config/chromium/Default/Login Data" 10
  blob "$SANDBOX/.var/app/org.example.Idle/cache/c" 100000
  blob "$SANDBOX/.var/app/org.example.Idle/data/keep" 10
  blob "$SANDBOX/.var/app/org.example.Open/cache/c" 100000

  blob "$SANDBOX/.local/share/claude/versions/1.0.0" 100000
  blob "$SANDBOX/.local/share/claude/versions/1.1.0" 100000
  blob "$SANDBOX/.local/share/claude/versions/1.2.0" 100000
  touch -d '3 days ago' "$SANDBOX/.local/share/claude/versions/1.0.0"
  touch -d '2 days ago' "$SANDBOX/.local/share/claude/versions/1.1.0"
  mkdir -p "$SANDBOX/.local/bin"
  ln -s "$SANDBOX/.local/share/claude/versions/1.1.0" "$SANDBOX/.local/bin/claude"

  blob "$SANDBOX/Downloads/old-tool.deb" 100000
  blob "$SANDBOX/Downloads/new-tool.deb" 100000
  blob "$SANDBOX/Downloads/notes.pdf" 100000
  touch -d '90 days ago' "$SANDBOX/Downloads/old-tool.deb" "$SANDBOX/Downloads/notes.pdf"

  blob "$SANDBOX/Work/rusty/Cargo.toml" 10
  blob "$SANDBOX/Work/rusty/target/debug/app" 100000
  blob "$SANDBOX/Work/anchor/Cargo.toml" 10
  blob "$SANDBOX/Work/anchor/target/deploy/key.json" 10
  blob "$SANDBOX/Work/py/pyproject.toml" 10
  blob "$SANDBOX/Work/py/.venv/pyvenv.cfg" 10
  blob "$SANDBOX/Work/goapp/go.mod" 10
  blob "$SANDBOX/Work/goapp/vendor/mod/x.go" 10
  blob "$SANDBOX/Work/old/package.json" 10
  blob "$SANDBOX/Work/deep/package.json" 10
  blob "$SANDBOX/Work/deep/node_modules/pkg/index.js" 10
  blob "$SANDBOX/Work/deep/src/app/old.js" 10
  find "$SANDBOX/Work/deep" -exec touch -h -d '90 days ago' {} +
  blob "$SANDBOX/Work/deep/src/app/main.js" 10
  find "$SANDBOX"/Work/{rusty,anchor,py,goapp} -exec touch -h -d '90 days ago' {} +
  touch -d '90 days ago' "$SANDBOX/Work/old/package.json" "$SANDBOX/Work/old"

  blob "$OUTSIDE/victim/keep.txt" 10
  ln -s "$OUTSIDE/victim" "$SANDBOX/.cache/thumbnails/link-dir"
  ln -s "$OUTSIDE/victim/keep.txt" "$SANDBOX/.cache/thumbnails/link-file"
  blob "$OUTSIDE/bun/cache/pkg" 10
  mkdir -p "$SANDBOX/.bun/install"
  ln -s "$OUTSIDE/bun/cache" "$SANDBOX/.bun/install/cache"

  blob "$SANDBOX/.cache/thumbnails/normal/keep/thumb.png" 10
  blob "$SANDBOX/.cache/huggingface/hub/models--x/blob" 100000
  blob "$SANDBOX/Work/c#app/package.json" 10
  blob "$SANDBOX/Work/c#app/node_modules/pkg/index.js" 10
  find "$SANDBOX/Work/c#app" -exec touch -h -d '90 days ago' {} +

  cat >"$SANDBOX/.config/omasweep/whitelist" <<'EOF'
# comment
  # indented comment
~/.npm/_cacache/keep*
~/.cache/thumbnails/*/keep   # keep pinned thumbnails
~/.cache/uv/keep
~/Work/c#app/node_modules
trash
EOF
}

make_stubs

printf '\nStatic checks\n'
for file in "$OMS" "$ROOT"/lib/*.sh "$ROOT"/lib/targets/*.sh "$ROOT"/tests/*.sh "$ROOT"/hooks/*; do
  check "bash -n ${file#"$ROOT"/}" bash -n "$file"
done
if command -v shellcheck >/dev/null 2>&1; then
  check "shellcheck" shellcheck -x "$OMS" "$ROOT"/lib/*.sh "$ROOT"/lib/targets/*.sh "$ROOT"/tests/*.sh "$ROOT"/hooks/*
fi
if command -v omarchy >/dev/null 2>&1; then
  check "omarchy plugin validate" omarchy plugin validate "$ROOT"
fi
QMLLINT=""
for candidate in /usr/lib/qt6/bin/qmllint "$(command -v qmllint-qt6 || true)" "$(command -v qmllint6 || true)" "$(command -v qmllint || true)"; do
  [[ -n $candidate && -x $candidate ]] || continue
  if "$candidate" --version 2>/dev/null | grep -qE '^qmllint ([6-9]|[1-9][0-9])\.'; then
    QMLLINT=$candidate
    break
  fi
done
if [[ -n $QMLLINT && -d ${OMARCHY_PATH:-/usr/share/omarchy}/shell ]]; then
  mkdir -p "$WORK/qml"
  ln -s "${OMARCHY_PATH:-/usr/share/omarchy}/shell" "$WORK/qml/qs"
  qmllint_rc=0
  qmllint_out=$("$QMLLINT" -I "$WORK/qml" "$ROOT/BarWidget.qml" 2>&1) || qmllint_rc=$?
  lint=$(printf '%s\n' "$qmllint_out" | grep -E '^(Error|Warning):' | grep -vE '^Warning:.*\[(missing-property|signal-handler-parameters)\]$' || true)
  check "qmllint finds nothing beyond the shell's untyped bar object" test "$qmllint_rc" -eq 0 -a -z "$lint"
fi
long_labels=$(bash -c 'source "$1/lib/ui.sh"; source "$1/lib/core.sh"; source "$1/lib/engine.sh"
  for module in "$1"/lib/targets/*.sh; do source "$module"; done
  for id in "${TARGET_IDS[@]}"; do ((${#T_LABEL[$id]} > 26)) && echo "$id"; done' _ "$ROOT")
check "target labels fit the table" test -z "$long_labels"
check "manifest version matches oms" test "$(jq -r .version "$ROOT/manifest.json")" = "$("$OMS" version | cut -d' ' -f2)"
for lang in en ko; do
  check "i18n/$lang.json is valid JSON" jq -e . "$ROOT/i18n/$lang.json"
done
plain_missing=$(awk '/Text \{/{in_text=1; ok=0} in_text && /textFormat:[[:space:]]*Text\.PlainText/{ok=1} in_text && /\}/{if(!ok) print NR; in_text=0}' "$ROOT/BarWidget.qml")
check "BarWidget Text elements set Text.PlainText" test -z "$plain_missing"
for fn in opened popoutSwitchClosing "function open" "function close" "function toggle" "function closeForPopoutSwitch"; do
  check "bar widget exposes ${fn#function }" grep -q "$fn" "$ROOT/BarWidget.qml"
done

printf '\nScan\n'
seed
json=$(oms scan --json)
check "scan --json is valid JSON" jq -e '.targets | type == "array"' <<<"$json"
check "npm size leaves out whitelisted paths" target_is npm '.bytes < 500000 and .bytes > 300000'
check "whitelisted target is hidden" jq -e '[.targets[] | select(.id == "trash")] | length == 0' <<<"$json"
check "stale project artifacts are found" target_is project-artifacts '.note | startswith("4 projects:")'
check "a tab in a project name keeps the JSON intact" target_is project-artifacts '.note | contains("tab proj")'
check "an unreadable folder does not hide the journal" jq -e '[.targets[] | select(.id == "journal")] | length == 1' <<<"$json"
check "symlinked cache directory is not measured" jq -e '[.targets[] | select(.id == "bun")] | length == 0' <<<"$json"
check "only the mise version no config needs is counted" target_is mise '.bytes < 300000'
check "scan leaves no temporary files behind" test -z "$(find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'omasweep.*' -newer "$CALLS" 2>/dev/null)"
check "docker sizes come from docker system df" jq -e '[.targets[] | select(.id == "docker-build" or .id == "docker-images") | .bytes] == [2000000000, 1500000000]' <<<"$json"
check "unused docker images need review" target_is docker-images '.tier == "review"'
check "Electron apps are discovered from ~/.config" target_is app-caches '.note | contains("Obsidian")'
check "an app holding its SingletonLock is skipped" target_is app-caches '.note | contains("skipping open: Busy App")'
check "an installer with an old mtime but a fresh ctime is not offered" jq -e '[.targets[] | select(.id == "installers")] | length == 0' <<<"$json"
check "AI CLI keeps the active and previous version" target_is ai-cli-versions '.note | startswith("1 version")'
check "a stray chromium process does not block the browser cache" jq -e '.targets[] | select(.id == "chromium") | .status == "ready"' <<<"$(FAKE_RUNNING=chromium oms scan --json)"
ln -s "$(hostname)-$$" "$SANDBOX/.config/chromium/SingletonLock"
check "a running process marks its target busy" jq -e '.targets[] | select(.id == "uv") | .status == "busy"' <<<"$(FAKE_RUNNING=uv oms scan --json)"
check "a matching command line marks its target busy" jq -e '.targets[] | select(.id == "gradle") | .status == "busy"' <<<"$(FAKE_ARGS="java org.gradle.launcher.daemon.bootstrap.GradleDaemon 8.10" oms scan --json)"
check "browser cache is skipped while its profile is open" jq -e '.targets[] | select(.id == "chromium") | .status == "busy"' <<<"$(oms scan --json)"

check "pnpm store counts only files no project links to" target_is pnpm-store '.bytes == 300000'
rm "$SANDBOX/.local/share/pnpm/store/v11/files/00/unused"
check "a pnpm store fully linked to projects is not offered" jq -e '[.targets[] | select(.id == "pnpm-store")] | length == 0' <<<"$(oms scan --json)"

printf '\nDry run\n'
seed
oms clean --dry-run --yes --all >/dev/null 2>&1
check "dry run keeps npm cache" test -f "$SANDBOX/.npm/_cacache/content/blob"
check "dry run keeps stale node_modules" test -d "$SANDBOX/Work/old/node_modules"
check "dry run keeps crash dumps" test -f "$SANDBOX/coredump/core.app.1000.zst"
check "dry run runs no cleanup command" test ! -s "$CALLS"
check "dry run writes no log" test ! -e "$SANDBOX/.local/state/omasweep/operations.log"

printf '\nSweep safe items\n'
seed
FAKE_FLATPAK_RUNNING=org.example.Open oms clean --yes >/dev/null 2>&1
check "pacman cache keeps two versions" called "paccache -c $SANDBOX/pkg -rk2"
check "uninstalled packages leave the cache" called "paccache -c $SANDBOX/pkg -ruk0"
check "journal is vacuumed through sudo" called "sudo -n journalctl --vacuum-time=4weeks"
check "crash dumps are removed" test ! -e "$SANDBOX/coredump/core.app.1000.zst"
check "mise prunes through its own command" called "mise prune -y"
check "docker build cache is pruned" called "docker builder prune -af"
check "uv cache with a whitelisted path is emptied around it" not_called "uv cache prune"
check "whitelisted uv path survives" test -f "$SANDBOX/.cache/uv/keep/pinned.whl"
check "unprotected uv cache is emptied" test ! -e "$SANDBOX/.cache/uv/wheels"
check "interrupted pacman downloads are removed" test ! -e "$SANDBOX/pkg/download-abc"
check "unused flatpak runtimes are removed" called "flatpak uninstall --user --unused --noninteractive"
check "cargo keeps extracted sources" test -f "$SANDBOX/.cargo/registry/src/index/serde/lib.rs"
check "cargo archives are removed" test ! -e "$SANDBOX/.cargo/registry/cache/index/serde.crate"
check "gradle keeps downloaded dependencies" test -f "$SANDBOX/.gradle/caches/modules-2/files/dep.jar"
check "gradle build cache is emptied" test ! -e "$SANDBOX/.gradle/caches/build-cache-1/entry"
check "go module cache needs review" test -f "$SANDBOX/go/pkg/mod/example.com/m/go.mod"
check "Electron GPU cache is removed" test ! -e "$SANDBOX/.config/Obsidian/GPUCache/data_0"
check "Electron local storage and cookies stay" test -f "$SANDBOX/.config/Obsidian/Cookies" -a -f "$SANDBOX/.config/Obsidian/Local Storage/leveldb/000003.log"
check "an app holding its lock keeps its cache" test -f "$SANDBOX/.config/Busy App/Code Cache/js/index"
check "browser profile cache is removed" test ! -e "$SANDBOX/.config/chromium/Default/GPUCache/data_0"
check "browser history and logins stay" test -f "$SANDBOX/.config/chromium/Default/History" -a -f "$SANDBOX/.config/chromium/Default/Login Data"
check "idle flatpak app cache is removed" test ! -e "$SANDBOX/.var/app/org.example.Idle/cache/c"
check "flatpak app data stays" test -f "$SANDBOX/.var/app/org.example.Idle/data/keep"
check "running flatpak app keeps its cache" test -f "$SANDBOX/.var/app/org.example.Open/cache/c"
check "oldest AI CLI version is removed" test ! -e "$SANDBOX/.local/share/claude/versions/1.0.0"
check "active AI CLI version stays" test -f "$SANDBOX/.local/share/claude/versions/1.1.0"
check "newest other AI CLI version stays" test -f "$SANDBOX/.local/share/claude/versions/1.2.0"
check "pnpm store is pruned" called "pnpm store prune"
check "review items are not swept by default" not_called "docker image prune"
check "no package is ever removed" not_called "pacman -Rns"
check "read-only npm cache is removed" test ! -e "$SANDBOX/.npm/_cacache/content"
check "whitelisted glob survives" test -f "$SANDBOX/.npm/_cacache/keep me/file"
check "whitelisted glob two levels down survives" test -f "$SANDBOX/.cache/thumbnails/normal/keep/thumb.png"
check "cache directory itself stays" test -d "$SANDBOX/.cache/thumbnails"
check "thumbnails are emptied" test ! -e "$SANDBOX/.cache/thumbnails/large"
check "symlink inside a cache is removed as a link" test ! -L "$SANDBOX/.cache/thumbnails/link-dir"
check "directory a symlink pointed to survives" test -f "$OUTSIDE/victim/keep.txt"
check "symlinked cache directory is left alone" test -f "$OUTSIDE/bun/cache/pkg"
check "stale node_modules is not swept by default" test -d "$SANDBOX/Work/old/node_modules"
check "trash is untouched" test -f "$SANDBOX/.local/share/Trash/files/a.txt"
check "operation log records removals" grep -q REMOVED "$SANDBOX/.local/state/omasweep/operations.log"

printf '\nSweep with --all\n'
seed
oms clean --yes --all >/dev/null 2>&1
check "unused docker images are pruned" called "docker image prune -af"
check "stale node_modules is removed" test ! -e "$SANDBOX/Work/old/node_modules"
check "recent node_modules stays" test -f "$SANDBOX/Work/new/node_modules/pkg/index.js"
check "whitelisted path containing # survives" test -f "$SANDBOX/Work/c#app/node_modules/pkg/index.js"
check "stale Rust target is removed" test ! -e "$SANDBOX/Work/rusty/target"
check "target with deploy keys stays" test -f "$SANDBOX/Work/anchor/target/deploy/key.json"
check "stale virtualenv is removed" test ! -e "$SANDBOX/Work/py/.venv"
check "Go vendor directory stays" test -f "$SANDBOX/Work/goapp/vendor/mod/x.go"
check "go module cache is cleaned by go" called "go clean -modcache"
check "installers and documents stay" test -f "$SANDBOX/Downloads/old-tool.deb" -a -f "$SANDBOX/Downloads/notes.pdf"
check "a project edited deep inside keeps its node_modules" test -f "$SANDBOX/Work/deep/node_modules/pkg/index.js"
check "whitelisted target stays even with --all" test -f "$SANDBOX/.local/share/Trash/files/a.txt"

printf '\nOmarchy 4.5 targets\n'
seed
blob "$SANDBOX/.cache/go-build/aa/obj" 100000
blob "$SANDBOX/.cache/gh/api/x" 100000
blob "$SANDBOX/.kube/cache/discovery/x" 100000
blob "$SANDBOX/.kube/config" 10
blob "$SANDBOX/.cache/opencode/node_modules/x" 100000
blob "$SANDBOX/.local/share/opencode/storage/session/s.json" 10
blob "$SANDBOX/.config/google-chrome/OptGuideOnDeviceModel/weights.bin" 100000
blob "$SANDBOX/.config/chromium/Default/Service Worker/CacheStorage/app/cache" 100000
blob "$SANDBOX/Downloads/stale.crdownload" 100000
blob "$SANDBOX/Downloads/held.part" 100000
blob "$SANDBOX/Downloads/fresh.part" 100000
touch -d '30 days ago' "$SANDBOX/Downloads/stale.crdownload" "$SANDBOX/Downloads/held.part"
blob "$SANDBOX/Work/pyproj/pyproject.toml" 10
blob "$SANDBOX/Work/pyproj/.tox/py312/lib/x" 100000
blob "$SANDBOX/Work/gitproj/package.json" 10
blob "$SANDBOX/Work/gitproj/coverage/report.html" 10
blob "$SANDBOX/Work/gitproj/.turbo/cache/x" 100000
git -C "$SANDBOX/Work/gitproj" init -q
git -C "$SANDBOX/Work/gitproj" add package.json coverage
git -C "$SANDBOX/Work/gitproj" -c user.name=t -c user.email=t@t commit -qm init
find "$SANDBOX"/Work/{pyproj,gitproj} -exec touch -h -d '90 days ago' {} +
blob "$SANDBOX/.cache/Omacom/omawrite/qmlcache/a.qmlc" 100000
blob "$SANDBOX/.cache/Omacom/omawrite/settings.ini" 10
blob "$SANDBOX/.local/share/zed/logs/Zed.log" 100000
blob "$SANDBOX/.local/share/zed/extensions/installed/x" 10
for v in 1.0.0 1.1.0 1.2.0; do blob "$SANDBOX/.copilot/pkg/linux-x64/$v/copilot" 100000; done
touch -d '3 days ago' "$SANDBOX/.copilot/pkg/linux-x64/1.0.0"
touch -d '2 days ago' "$SANDBOX/.copilot/pkg/linux-x64/1.1.0"
ln -s "$SANDBOX/.copilot/pkg/linux-x64/1.1.0/copilot" "$SANDBOX/.local/bin/copilot"
FAKE_OPEN="$SANDBOX/Downloads/held.part" oms clean --yes >/dev/null 2>&1
check "go build cache is cleaned by go" called "go clean -cache"
check "Qt QML caches are emptied" test ! -e "$SANDBOX/.cache/Omacom/omawrite/qmlcache/a.qmlc"
check "Qt app settings next to the cache stay" test -f "$SANDBOX/.cache/Omacom/omawrite/settings.ini"
check "Zed logs are emptied" test ! -e "$SANDBOX/.local/share/zed/logs/Zed.log"
check "Zed extensions stay" test -f "$SANDBOX/.local/share/zed/extensions/installed/x"
check "oldest Copilot CLI version is removed" test ! -e "$SANDBOX/.copilot/pkg/linux-x64/1.0.0"
check "active and newest Copilot CLI versions stay" test -f "$SANDBOX/.copilot/pkg/linux-x64/1.1.0/copilot" -a -f "$SANDBOX/.copilot/pkg/linux-x64/1.2.0/copilot"
check "GitHub CLI cache is cleared by gh" called "gh config clear-cache"
check "kubectl cache is emptied" test ! -e "$SANDBOX/.kube/cache/discovery/x"
check "kubectl config stays" test -f "$SANDBOX/.kube/config"
check "OpenCode cache is emptied" test ! -e "$SANDBOX/.cache/opencode/node_modules"
check "OpenCode sessions stay" test -f "$SANDBOX/.local/share/opencode/storage/session/s.json"
check "browser AI models need review" test -f "$SANDBOX/.config/google-chrome/OptGuideOnDeviceModel/weights.bin"
check "service worker storage is never touched" test -f "$SANDBOX/.config/chromium/Default/Service Worker/CacheStorage/app/cache"
check "a stale unfinished download is removed" test ! -e "$SANDBOX/Downloads/stale.crdownload"
check "an unfinished download still open stays" test -f "$SANDBOX/Downloads/held.part"
check "a recent unfinished download stays" test -f "$SANDBOX/Downloads/fresh.part"
if [[ -x /usr/bin/fuser ]]; then
  blob "$SANDBOX/Downloads/real-open.part" 1000
  touch -d '30 days ago' "$SANDBOX/Downloads/real-open.part"
  exec 9<"$SANDBOX/Downloads/real-open.part"
  FAKE_REAL_FUSER=1 oms clean --yes --only partial-downloads >/dev/null 2>&1
  exec 9<&-
  check "a download held open is kept with the real fuser" test -f "$SANDBOX/Downloads/real-open.part"
fi
mkdir -p "$SANDBOX/Work/broken"
blob "$SANDBOX/Work/broken/package.json" 10
blob "$SANDBOX/Work/broken/coverage/report.html" 10
printf 'not a gitdir\n' >"$SANDBOX/Work/broken/.git"
find "$SANDBOX/Work/broken" -exec touch -h -d '90 days ago' {} +
oms clean --yes --all >/dev/null 2>&1
check "a project git cannot read keeps its folders" test -f "$SANDBOX/Work/broken/coverage/report.html"
check "browser AI models go with --all" test ! -e "$SANDBOX/.config/google-chrome/OptGuideOnDeviceModel/weights.bin"
check "service worker storage survives --all" test -f "$SANDBOX/.config/chromium/Default/Service Worker/CacheStorage/app/cache"
check "stale tox environments are removed" test ! -e "$SANDBOX/Work/pyproj/.tox"
check "an untracked build folder in a git project is removed" test ! -e "$SANDBOX/Work/gitproj/.turbo"
check "a folder git tracks is kept whatever its name" test -f "$SANDBOX/Work/gitproj/coverage/report.html"

printf '\nOmarchy 4.6 & Mole safety\n'
seed
blob "$SANDBOX/.npm/_npx/pkg/index.js" 10000
blob "$SANDBOX/.cache/bun/install/pkg.tgz" 10000
blob "$SANDBOX/.cache/deno/deps/http/x" 10000
blob "$SANDBOX/.cache/deno/location_data/kv.sqlite" 10000
blob "$SANDBOX/.cache/JetBrains/IntelliJIdea2026.1/log/idea.log" 10000
blob "$SANDBOX/.cache/JetBrains/IntelliJIdea2026.1/LocalHistory/changes.storageData" 10000
blob "$SANDBOX/.cache/coursier/v1/scala.jar" 10000
blob "$SANDBOX/.kube/cache/exec-cred/token" 10
blob "$SANDBOX/.cache/lutris/installer/game.tar.gz" 10000
blob "$SANDBOX/.cache/lutris/tokens/gog.token" 10
blob "$SANDBOX/.cache/wine/gecko.msi" 10000
blob "$SANDBOX/.cache/wine/notes.txt" 10
blob "$SANDBOX/.var/app/org.example.Idle/cache/ms-playwright/chromium/bin" 10000
blob "$SANDBOX/.var/app/org.example.Idle/cache/mesa_shader_cache/s" 10000
blob "$SANDBOX/.var/app/org.example.Idle/cache/JetBrains/Idea/log/a.log" 10000
blob "$SANDBOX/.var/app/org.example.Idle/cache/JetBrains/Idea/LocalHistory/h.dat" 10000
blob "$SANDBOX/.config/BraveSoftware/Brave-Origin/Default/GPUCache/data_0" 10000
blob "$SANDBOX/.cache/Ladybird/Cache/a" 10000
blob "$SANDBOX/.config/google-chrome/OptGuideOnDeviceClassifierModel/m.bin" 10000
blob "$SANDBOX/.config/google-chrome/optimization_guide_model_store/m.bin" 10000
blob "$SANDBOX/.oh-my-zsh/cache/completions/_git" 10
blob "$SANDBOX/.oh-my-zsh/cache/gitstatus/cache" 10000
blob "$SANDBOX/.cache/webkitgtk/WebKitCache/d" 10000
blob "$SANDBOX/.cache/webkitgtk/CacheStorage/db" 10
blob "$SANDBOX/.local/share/TelegramDesktop/tdata/user_data/cache/c" 10000
blob "$SANDBOX/.cache/thunderbird/prof1.default/cache2/entries/e" 10000
mkdir -p "$SANDBOX/.vscode/extensions/old.ext-1.0.0" "$SANDBOX/.vscode/extensions/keep.ext-2.0.0"
printf '{"old.ext-1.0.0":true,"keep.ext-2.0.0":false}\n' >"$SANDBOX/.vscode/extensions/.obsolete"
blob "$SANDBOX/.vscode/extensions/old.ext-1.0.0/index.js" 10000
blob "$SANDBOX/.vscode/extensions/keep.ext-2.0.0/index.js" 10000
blob "$SANDBOX/Dropbox/proj/package.json" 10
blob "$SANDBOX/Dropbox/proj/node_modules/x.js" 10000
find "$SANDBOX/Dropbox" -exec touch -h -d '90 days ago' {} +
blob "$SANDBOX/Work/busyproj/package.json" 10
blob "$SANDBOX/Work/busyproj/node_modules/x.js" 10000
find "$SANDBOX/Work/busyproj" -exec touch -h -d '90 days ago' {} +
blob "$SANDBOX/Work/mountproj/package.json" 10
blob "$SANDBOX/Work/mountproj/node_modules/x.js" 10000
find "$SANDBOX/Work/mountproj" -exec touch -h -d '90 days ago' {} +
blob "$SANDBOX/Work/cleanproj/package.json" 10
blob "$SANDBOX/Work/cleanproj/node_modules/x.js" 10000
find "$SANDBOX/Work/cleanproj" -exec touch -h -d '90 days ago' {} +
blob "$SANDBOX/Work/monorepo/packages/web/package.json" 10
blob "$SANDBOX/Work/monorepo/packages/web/node_modules/x.js" 10000
printf 'workspaces:\n  - packages/*\n' >"$SANDBOX/Work/monorepo/pnpm-workspace.yaml"
find "$SANDBOX/Work/monorepo" -exec touch -h -d '90 days ago' {} +
blob "$SANDBOX/.cache/thumbnails/mounted/file" 10000
printf '1 1 0:1 / %s rw - ext4 /dev/sda1 rw\n' "$SANDBOX/Work/mountproj/node_modules" >"$WORK/mountinfo"
printf '2 1 0:1 / %s rw - ext4 /dev/sda1 rw\n' "$SANDBOX/.cache/thumbnails/mounted" >>"$WORK/mountinfo"

# Podman local-ai protection test
mkdir -p "$SANDBOX/.local/state/omarchy/agent-local/models"
printf '{"image":"ghcr.io/custom/my-local-model@sha256:aaaa1111"}\n' >"$SANDBOX/.local/state/omarchy/agent-local/models/custom.json"
stub podman <<'EOF'
if [[ $1 == ps ]]; then
  echo "usedimage111"
elif [[ $1 == images ]]; then
  cat <<'JSON'
[
  {"Id":"sha256:usedimage111","Names":["docker.io/library/alpine:latest"],"RepoDigests":[],"Repository":"docker.io/library/alpine","Size":5000000},
  {"Id":"sha256:localai222","Names":["ghcr.io/omacom/omarchy-local-ai/llamacpp:latest"],"RepoDigests":["ghcr.io/omacom/omarchy-local-ai/llamacpp@sha256:beef"],"Repository":"ghcr.io/omacom/omarchy-local-ai/llamacpp","Size":2000000000},
  {"Id":"sha256:customai333","Names":["ghcr.io/custom/my-local-model:latest"],"RepoDigests":["ghcr.io/custom/my-local-model@sha256:aaaa1111"],"Repository":"ghcr.io/custom/my-local-model","Size":1500000000},
  {"Id":"sha256:staleimg444","Names":["docker.io/library/ubuntu:24.04"],"RepoDigests":[],"Repository":"docker.io/library/ubuntu","Size":80000000}
]
JSON
else
  echo "podman $*" >>"$OMS_TEST_CALLS"
fi
EOF

OMS_TEST_MOUNTINFO="$WORK/mountinfo" \
  OMS_TEST_PROJECT_PROC_PATHS="$SANDBOX/Work/busyproj"$'\n'"$SANDBOX/Work/monorepo" \
  OMS_TEST_PROC_EXES="$SANDBOX/.local/share/claude/versions/1.0.0" \
  OMS_PROJECT_DIRS="$SANDBOX/Work:$SANDBOX/Dropbox" \
  GOFLAGS="-mod=readonly" \
  oms clean --yes --all >/dev/null 2>&1

check "podman-images prunes only unused non-local-AI images" called "podman rmi sha256:staleimg444"
check "podman-images never runs podman image prune -af" not_called "podman image prune"
check "npm/_npx survives cleanup" test -f "$SANDBOX/.npm/_npx/pkg/index.js"
check "~/.cache/bun is cleaned" test ! -e "$SANDBOX/.cache/bun/install"
check "deno/deps is cleaned" test ! -e "$SANDBOX/.cache/deno/deps/http"
check "deno/location_data survives" test -f "$SANDBOX/.cache/deno/location_data/kv.sqlite"
check "JetBrains log is cleaned" test ! -e "$SANDBOX/.cache/JetBrains/IntelliJIdea2026.1/log/idea.log"
check "JetBrains LocalHistory survives" test -f "$SANDBOX/.cache/JetBrains/IntelliJIdea2026.1/LocalHistory/changes.storageData"
check "retired jvm-tools leaves Coursier untouched" test -f "$SANDBOX/.cache/coursier/v1/scala.jar"
check "kubectl exec-cred cache survives" test -f "$SANDBOX/.kube/cache/exec-cred/token"
check "lutris installer cache is cleaned" test ! -e "$SANDBOX/.cache/lutris/installer/game.tar.gz"
check "lutris login tokens survive" test -f "$SANDBOX/.cache/lutris/tokens/gog.token"
check "wine .msi installers are cleaned" test ! -e "$SANDBOX/.cache/wine/gecko.msi"
check "wine non-msi files survive" test -f "$SANDBOX/.cache/wine/notes.txt"
check "flatpak keeps ms-playwright, shaders, and JetBrains LocalHistory" test -f "$SANDBOX/.var/app/org.example.Idle/cache/ms-playwright/chromium/bin" -a -f "$SANDBOX/.var/app/org.example.Idle/cache/mesa_shader_cache/s" -a -f "$SANDBOX/.var/app/org.example.Idle/cache/JetBrains/Idea/LocalHistory/h.dat"
check "flatpak cleans JetBrains log inside cache" test ! -e "$SANDBOX/.var/app/org.example.Idle/cache/JetBrains/Idea/log/a.log"
check "brave-origin cache is cleaned" test ! -e "$SANDBOX/.config/BraveSoftware/Brave-Origin/Default/GPUCache/data_0"
check "ladybird cache is cleaned" test ! -e "$SANDBOX/.cache/Ladybird/Cache"
check "extended browser AI model dirs are cleaned with --all" test ! -e "$SANDBOX/.config/google-chrome/OptGuideOnDeviceClassifierModel/m.bin" -a ! -e "$SANDBOX/.config/google-chrome/optimization_guide_model_store/m.bin"
check "oh-my-zsh cache is cleaned except completions" test ! -e "$SANDBOX/.oh-my-zsh/cache/gitstatus" -a -f "$SANDBOX/.oh-my-zsh/cache/completions/_git"
check "webkitgtk HTTP cache is cleaned while CacheStorage stays" test ! -e "$SANDBOX/.cache/webkitgtk/WebKitCache/d" -a -f "$SANDBOX/.cache/webkitgtk/CacheStorage/db"
check "telegram media cache is cleaned" test ! -e "$SANDBOX/.local/share/TelegramDesktop/tdata/user_data/cache/c"
check "thunderbird cache2 is cleaned" test ! -e "$SANDBOX/.cache/thunderbird/prof1.default/cache2/entries"
check "obsolete VS Code extension is removed and active extension stays" test ! -e "$SANDBOX/.vscode/extensions/old.ext-1.0.0" -a -f "$SANDBOX/.vscode/extensions/keep.ext-2.0.0/index.js"
check "cloud sync project is skipped" test -d "$SANDBOX/Dropbox/proj/node_modules"
check "project in use by a process is skipped" test -d "$SANDBOX/Work/busyproj/node_modules"
check "project with nested mount is skipped" test -d "$SANDBOX/Work/mountproj/node_modules"
check "sibling project without mount still cleans when another project has mount" test ! -e "$SANDBOX/Work/cleanproj/node_modules"
check "monorepo workspace root in proc paths protects subpackage artifacts" test -d "$SANDBOX/Work/monorepo/packages/web/node_modules"
check "cache folder with nested mount is skipped" test -f "$SANDBOX/.cache/thumbnails/mounted/file"
check "running old AI CLI version in PROC_EXES is preserved" test -f "$SANDBOX/.local/share/claude/versions/1.0.0"

# uv absent fallback safety
mkdir -p "$WORK/nouv"
ln -s /usr/bin/* "$WORK/nouv/" 2>/dev/null || true
rm -f "$WORK/nouv/uv"
blob "$SANDBOX/.cache/uv/wheels/keep.whl" 10000
env HOME="$SANDBOX" PATH="$WORK/nouv" XDG_CACHE_HOME="$SANDBOX/.cache" XDG_DATA_HOME="$SANDBOX/.local/share" \
  XDG_CONFIG_HOME="$SANDBOX/.config" XDG_STATE_HOME="$SANDBOX/.local/state" \
  OMS_TEST=1 OMS_TEST_CALLS="$CALLS" "$OMS" clean --yes --only uv >/dev/null 2>&1
check "uv cache is never deleted directly when uv is absent" test -f "$SANDBOX/.cache/uv/wheels/keep.whl"

# Browser prewarm awareness
seed
blob "$SANDBOX/.config/google-chrome/Default/GPUCache/data_0" 100000
ln -s "$(hostname)-$$" "$SANDBOX/.config/google-chrome/SingletonLock"
stub omarchy-cmd-default-browser <<'EOF'
echo "google-chrome.desktop"
EOF
stub systemctl <<'EOF'
if [[ $1 == --user && $2 == is-active ]]; then
  exit 0
fi
if [[ $1 == --user && $2 == stop ]]; then
  rm -f "$HOME/.config/google-chrome/SingletonLock"
fi
echo "systemctl $*" >>"$OMS_TEST_CALLS"
EOF
stub omarchy-runs-browser <<'EOF'
exit "${FAKE_BROWSER_OPEN:-1}"
EOF
json=$(OMS_TEST_PREWARM_PID="$$" oms scan --json)
check "prewarm-only default browser scans as ready" jq -e '.targets[] | select(.id == "chrome") | .status == "ready"' <<<"$json"
check "prewarm-only note explains pause" jq -e '.targets[] | select(.id == "chrome") | .note | contains("prewarm")' <<<"$json"
json_open=$(FAKE_BROWSER_OPEN=0 OMS_TEST_PREWARM_PID="$$" oms scan --json)
check "default browser with open windows stays busy" jq -e '.targets[] | select(.id == "chrome") | .status == "busy"' <<<"$json_open"
OMS_TEST_PREWARM_PID="$$" oms clean --yes --only chrome >/dev/null 2>&1
check "prewarm is stopped and restarted around cleaning" bash -c 'grep -qxF "systemctl --user stop omarchy-browser-prewarm.service" "$1" && grep -qxF "systemctl --user start omarchy-browser-prewarm.service" "$1"' _ "$CALLS"
check "prewarmed chrome cache is cleaned" test ! -e "$SANDBOX/.config/google-chrome/Default/GPUCache/data_0"
rm -f "$STUBS/omarchy-cmd-default-browser" "$STUBS/systemctl" "$STUBS/omarchy-runs-browser" "$STUBS/podman"

# Post-update hook waits for omarchy-update.lock
mkdir -p "$WORK/lockdir" "$WORK/hookbin2"
chmod 700 "$WORK/lockdir"
: >"$CALLS"
printf '#!/usr/bin/env bash\necho "hook-ran" >>"$OMS_TEST_CALLS"\necho "{\\"safeBytes\\": 6000000000}"\n' >"$WORK/hookbin2/oms"
printf '#!/usr/bin/env bash\necho "notify $*" >>"$OMS_TEST_CALLS"\n' >"$WORK/hookbin2/omarchy-notification-send"
chmod +x "$WORK/hookbin2/oms" "$WORK/hookbin2/omarchy-notification-send"
exec {lockfd}<>"$WORK/lockdir/omarchy-update.lock"
flock -x "$lockfd"
env PATH="$WORK/hookbin2:$PATH" XDG_RUNTIME_DIR="$WORK/lockdir" OMARCHY_UPDATE_LOCK_FD="$lockfd" OMS_TEST_CALLS="$CALLS" OMS_NOTIFY_GB=5 bash "$ROOT/hooks/post-update"
sleep 0.3
check "post-update hook waits while update lock is held" not_called "hook-ran"
flock -u "$lockfd"
exec {lockfd}>&-
hook_waited=0
for i in {1..50}; do
  if grep -q '^notify ' "$CALLS"; then
    hook_waited=1
    break
  fi
  sleep 0.1
done
check "post-update hook runs after update lock is released" test "$hook_waited" -eq 1

# Path-accuracy audit & usability features
seed
blob "$SANDBOX/.cache/ms-playwright/mcp-chrome/Default/Cache/data_0" 10000
blob "$SANDBOX/.cache/ms-playwright/mcp-chrome/Default/Cookies" 10
blob "$SANDBOX/.cache/ms-playwright/chromium-1234/chrome" 10000
blob "$SANDBOX/.cache/mozilla/firefox/prof/cache2/c" 10000
blob "$SANDBOX/.cache/mozilla/other/keep" 10
blob "$SANDBOX/.gem/specs/rubygems.org%443/specs.4.8" 10000
blob "$SANDBOX/.hex/cache/hex/pkg.tar" 10000

check "oms scan --ids prints target IDs" grep -q '^firefox[[:space:]]' <<<"$(oms scan --ids)"
check "oms hook install installs post-update hook" bash -c 'source <(printf "export HOME=%q XDG_CONFIG_HOME=%q XDG_DATA_HOME=%q XDG_CACHE_HOME=%q XDG_STATE_HOME=%q\n" "$1" "$1/.config" "$1/.local/share" "$1/.cache" "$1/.local/state"); "$2" hook install >/dev/null && test -f "$1/.config/omarchy/hooks/post-update.d/omasweep"' _ "$SANDBOX" "$OMS"
check "oms hook status reports installed" grep -q 'Installed:' <<<"$(oms hook status)"
check "oms hook remove removes post-update hook" bash -c 'source <(printf "export HOME=%q XDG_CONFIG_HOME=%q XDG_DATA_HOME=%q XDG_CACHE_HOME=%q XDG_STATE_HOME=%q\n" "$1" "$1/.config" "$1/.local/share" "$1/.cache" "$1/.local/state"); "$2" hook remove >/dev/null && test ! -e "$1/.config/omarchy/hooks/post-update.d/omasweep"' _ "$SANDBOX" "$OMS"

mkdir -p "$SANDBOX/.vscode/extensions/old.ext-1.0.0"
printf '{"old.ext-1.0.0":true}\n' >"$SANDBOX/.vscode/extensions/.obsolete"
blob "$SANDBOX/.vscode/extensions/old.ext-1.0.0/index.js" 10000
check "busy target with 0 bytes displays - instead of 0 B" grep -qE 'Old editor extensions[[:space:]]+-[[:space:]]+close VS Code' <<<"$(FAKE_RUNNING=code oms scan)"

oms clean --yes --all >/dev/null 2>&1
check "Playwright MCP Default Cache is cleaned" test ! -e "$SANDBOX/.cache/ms-playwright/mcp-chrome/Default/Cache/data_0"
check "Playwright MCP Cookies survive --all" test -f "$SANDBOX/.cache/ms-playwright/mcp-chrome/Default/Cookies"
check "Playwright browser binary folder is cleaned with --all" test ! -e "$SANDBOX/.cache/ms-playwright/chromium-1234/chrome"
check "Firefox cache under mozilla/firefox is cleaned" test ! -e "$SANDBOX/.cache/mozilla/firefox/prof"
check "other folders under ~/.cache/mozilla survive" test -f "$SANDBOX/.cache/mozilla/other/keep"
check "RubyGems specs cache is cleaned" test ! -e "$SANDBOX/.gem/specs/rubygems.org%443"
check "Hex cache is cleaned" test ! -e "$SANDBOX/.hex/cache/hex"

printf '\nIntermediate symlink & no-follow safety\n'
seed
rm -rf "$SANDBOX/.cache/chromium" "$SANDBOX/.config/chromium"
blob "$OUTSIDE/linked-browser/Default/GPUCache/victim.bin" 10000
ln -s "$OUTSIDE/linked-browser" "$SANDBOX/.config/chromium"
blob "$OUTSIDE/linked-deno/deps/victim.bin" 10000
ln -s "$OUTSIDE/linked-deno" "$SANDBOX/.cache/deno"
blob "$OUTSIDE/ext-proj/package.json" 10
blob "$OUTSIDE/ext-proj/node_modules/pkg.js" 10000
find "$OUTSIDE/ext-proj" -exec touch -h -d '90 days ago' {} +
ln -s "$OUTSIDE/ext-proj" "$SANDBOX/Work/linked-proj"
blob "$OUTSIDE/linked-anc/sub/victim.bin" 10000
ln -s "$OUTSIDE/linked-anc" "$SANDBOX/.cache/linked-anc"
blob "$SANDBOX/.cache/thumbnails/realdir/keep/secret.png" 10000
ln -s "$SANDBOX/.cache/thumbnails/realdir" "$SANDBOX/.cache/alias-link"
printf '%s\n' '~/.cache/alias-link/keep' >>"$SANDBOX/.config/omasweep/whitelist"

json_sym=$(OMS_PROJECT_DIRS="$SANDBOX/Work/linked-proj:$SANDBOX/Work" oms scan --json)
check "intermediate symlinked browser config is not offered" jq -e '[.targets[] | select(.id == "chromium")] | length == 0' <<<"$json_sym"
check "intermediate symlinked cache root is not offered" jq -e '[.targets[] | select(.id == "deno")] | length == 0' <<<"$json_sym"

OMS_PROJECT_DIRS="$SANDBOX/Work/linked-proj:$SANDBOX/Work" oms clean --yes --all >/dev/null 2>&1
check "intermediate symlink browser target survives sweep" test -f "$OUTSIDE/linked-browser/Default/GPUCache/victim.bin"
check "intermediate symlink deno target survives sweep" test -f "$OUTSIDE/linked-deno/deps/victim.bin"
check "intermediate symlink project target survives sweep" test -f "$OUTSIDE/ext-proj/node_modules/pkg.js"
check "canonical whitelist alias protects real target" test -f "$SANDBOX/.cache/thumbnails/realdir/keep/secret.png"

check "direct clear_contents refuses intermediate symlink" bash -c '
  source "$1/lib/ui.sh"; source "$1/lib/core.sh"
  export HOME=$2 XDG_STATE_HOME="$2/.local/state" OMS_NO_OPLOG=1
  ! clear_contents "$2/.cache/linked-anc/sub"
' _ "$ROOT" "$SANDBOX"
check "direct remove_path refuses intermediate symlink" bash -c '
  source "$1/lib/ui.sh"; source "$1/lib/core.sh"
  export HOME=$2 XDG_STATE_HOME="$2/.local/state" OMS_NO_OPLOG=1
  ! remove_path "$2/.cache/linked-anc/sub/victim.bin"
' _ "$ROOT" "$SANDBOX"
check "target behind direct intermediate symlink survives" test -f "$OUTSIDE/linked-anc/sub/victim.bin"

check "_safe_delete_nofollow propagates non-zero exit code on unsafe path" bash -c '
  source "$1/lib/ui.sh"; source "$1/lib/core.sh"
  export HOME=$2 XDG_STATE_HOME="$2/.local/state" OMS_NO_OPLOG=1
  ! _safe_delete_nofollow remove "$3/linked-anc/sub/victim.bin"
' _ "$ROOT" "$SANDBOX" "$OUTSIDE"

check "_safe_delete_nofollow skips nested mount with empty whitelist" bash -c '
  mkdir -p "$2/.cache/mounttest/keep" "$2/.cache/nomount/gone"
  touch "$2/.cache/mounttest/keep/data" "$2/.cache/nomount/gone/trash"
  printf "1 1 0:1 / %s rw - ext4 /dev/sda1 rw\n" "$2/.cache/mounttest/keep" >"$3/empty_wl_mountinfo"
  export HOME=$2 XDG_STATE_HOME="$2/.local/state" OMS_NO_OPLOG=1 OMS_TEST_MOUNTINFO="$3/empty_wl_mountinfo"
  source "$1/lib/ui.sh"; source "$1/lib/core.sh"
  WHITELIST=() WHITELIST_MATCHES=() WHITELIST_CANON=()
  _safe_delete_nofollow clear "$2/.cache/mounttest"
  _safe_delete_nofollow clear "$2/.cache/nomount"
  test -f "$2/.cache/mounttest/keep/data" && test ! -e "$2/.cache/nomount/gone"
' _ "$ROOT" "$SANDBOX" "$WORK"

printf '\nMounted ancestor safety\n'
seed
blob "$SANDBOX/.cache/Omacom/omawrite/qmlcache/a.qmlc" 10000
blob "$SANDBOX/Work/mounted-proj/package.json" 10
blob "$SANDBOX/Work/mounted-proj/node_modules/pkg.js" 10000
find "$SANDBOX/Work/mounted-proj" -exec touch -h -d '90 days ago' {} +
{
  printf '1 1 0:1 / %s rw - ext4 /dev/sda1 rw\n' "$WORK"
  printf '2 1 0:2 / %s rw - ext4 /dev/sda2 rw\n' "$SANDBOX"
  printf '3 2 0:3 / %s rw - ext4 /dev/sda3 rw\n' "$SANDBOX/.cache/Omacom"
  printf '4 2 0:4 / %s rw - ext4 /dev/sda4 rw\n' "$SANDBOX/Work/mounted-proj"
} >"$WORK/ancestor_mountinfo"

json_anc=$(OMS_TEST_MOUNTINFO="$WORK/ancestor_mountinfo" oms scan --json)
check "scan does not offer cache beneath a mounted ancestor" jq -e '[.targets[] | select(.id == "qt-caches")] | length == 0' <<<"$json_anc"
OMS_TEST_MOUNTINFO="$WORK/ancestor_mountinfo" oms clean --yes --all >/dev/null 2>&1
check "normal home cleaning still sweeps when HOME itself is a mount" test ! -e "$SANDBOX/.cache/thumbnails/large"
check "cache directory beneath a mounted ancestor survives sweep" test -f "$SANDBOX/.cache/Omacom/omawrite/qmlcache/a.qmlc"
check "project artifact beneath a mounted ancestor survives sweep" test -f "$SANDBOX/Work/mounted-proj/node_modules/pkg.js"

blob "$SANDBOX/.cache/mnt/sub/keep.txt" 10
blob "$SANDBOX/.cache/mnt/sub/file.txt" 10
ln -s "$SANDBOX/.cache/mnt/sub/file.txt" "$SANDBOX/.cache/mnt/sub/link.txt"
blob "$SANDBOX/.cache/mnt-other/sub/trash.txt" 10
{
  printf '1 1 0:1 / %s rw - ext4 /dev/sda1 rw\n' "$WORK"
  printf '2 1 0:2 / %s rw - ext4 /dev/sda2 rw\n' "$SANDBOX"
  printf '3 2 0:3 / %s rw - ext4 /dev/sda3 rw\n' "$SANDBOX/.cache/mnt"
} >"$WORK/unit_ancestor_mountinfo"

run_core_with_mountinfo() {
  local mountinfo=$1 no_oplog=$2
  shift 2
  (
    export HOME=$SANDBOX XDG_STATE_HOME="$SANDBOX/.local/state" OMS_TEST_MOUNTINFO=$mountinfo
    if [[ $no_oplog == 1 ]]; then
      export OMS_NO_OPLOG=1
    else
      unset OMS_NO_OPLOG
    fi
    # shellcheck source=../lib/ui.sh
    source "$ROOT/lib/ui.sh"
    # shellcheck source=../lib/core.sh
    source "$ROOT/lib/core.sh"
    WHITELIST=() WHITELIST_MATCHES=() WHITELIST_CANON=()
    "$@"
  )
}

not_nested_mount() {
  ! has_nested_mount "$1"
}

check_safe_delete_clear_ancestor() {
  _safe_delete_nofollow clear "$1/.cache/mnt/sub"
  _safe_delete_nofollow clear "$1/.cache/mnt-other/sub"
  test -f "$1/.cache/mnt/sub/keep.txt" && test ! -e "$1/.cache/mnt-other/sub/trash.txt"
}

check_safe_delete_remove_ancestor() {
  _safe_delete_nofollow remove "$1/.cache/mnt/sub"
  _safe_delete_nofollow remove "$1/.cache/mnt/sub/file.txt"
  test -f "$1/.cache/mnt/sub/keep.txt" && test -f "$1/.cache/mnt/sub/file.txt"
}

check_locked_ancestor_above_mount() {
  local base=$1/.cache/locked-anc mode
  _safe_delete_nofollow clear "$base/mnt/sub"
  mode=$(stat -c '%a' "$base")
  chmod 700 "$base"
  test "$mode" -eq 0 && test -f "$base/mnt/sub/keep.txt"
}

check "has_nested_mount detects directory beneath mount below HOME" \
  run_core_with_mountinfo "$WORK/unit_ancestor_mountinfo" 1 has_nested_mount "$SANDBOX/.cache/mnt/sub"
check "has_nested_mount allows paths when only HOME and parent are mounts" \
  run_core_with_mountinfo "$WORK/unit_ancestor_mountinfo" 1 not_nested_mount "$SANDBOX/.cache/thumbnails"
check "has_nested_mount ignores shared-prefix sibling of a mount" \
  run_core_with_mountinfo "$WORK/unit_ancestor_mountinfo" 1 not_nested_mount "$SANDBOX/.cache/mnt-other/sub"

rm -f "$SANDBOX/.local/state/omasweep/operations.log"
check "clear_contents skips directory beneath mounted ancestor" \
  run_core_with_mountinfo "$WORK/unit_ancestor_mountinfo" 0 clear_contents "$SANDBOX/.cache/mnt/sub"
check "clear_contents leaves files beneath mounted ancestor intact" \
  test -f "$SANDBOX/.cache/mnt/sub/keep.txt"
check "clear_contents logs SKIPPED mount point for mounted ancestor" \
  grep -qF "SKIPPED mount point $SANDBOX/.cache/mnt/sub" "$SANDBOX/.local/state/omasweep/operations.log"

rm -f "$SANDBOX/.local/state/omasweep/operations.log"
check "remove_path skips directory beneath mounted ancestor" \
  run_core_with_mountinfo "$WORK/unit_ancestor_mountinfo" 0 remove_path "$SANDBOX/.cache/mnt/sub"
check "remove_path skips file beneath mounted ancestor" \
  run_core_with_mountinfo "$WORK/unit_ancestor_mountinfo" 0 remove_path "$SANDBOX/.cache/mnt/sub/file.txt"
check "remove_path skips symlink beneath mounted ancestor" \
  run_core_with_mountinfo "$WORK/unit_ancestor_mountinfo" 0 remove_path "$SANDBOX/.cache/mnt/sub/link.txt"
check "remove_path leaves entries beneath mounted ancestor intact" \
  test -f "$SANDBOX/.cache/mnt/sub/keep.txt" -a -f "$SANDBOX/.cache/mnt/sub/file.txt" -a -L "$SANDBOX/.cache/mnt/sub/link.txt"
check "remove_path logs SKIPPED mount point for mounted ancestor" \
  grep -qF "SKIPPED mount point $SANDBOX/.cache/mnt/sub" "$SANDBOX/.local/state/omasweep/operations.log"

check "_safe_delete_nofollow clear skips beneath mounted ancestor and clears normal sibling" \
  run_core_with_mountinfo "$WORK/unit_ancestor_mountinfo" 1 check_safe_delete_clear_ancestor "$SANDBOX"

check "_safe_delete_nofollow remove skips directory and file beneath mounted ancestor" \
  run_core_with_mountinfo "$WORK/unit_ancestor_mountinfo" 1 check_safe_delete_remove_ancestor "$SANDBOX"

blob "$SANDBOX/.cache/locked-anc/mnt/sub/keep.txt" 10
chmod 000 "$SANDBOX/.cache/locked-anc"
{
  printf '1 1 0:1 / %s rw - ext4 /dev/sda1 rw\n' "$WORK"
  printf '2 1 0:2 / %s rw - ext4 /dev/sda2 rw\n' "$SANDBOX"
  printf '3 2 0:3 / %s rw - ext4 /dev/sda3 rw\n' "$SANDBOX/.cache/locked-anc/mnt"
} >"$WORK/locked_ancestor_mountinfo"
check "_safe_delete_nofollow does not chmod unreadable ancestor above a mount" \
  run_core_with_mountinfo "$WORK/locked_ancestor_mountinfo" 1 check_locked_ancestor_above_mount "$SANDBOX"

printf '\nUpdate floor\n'
seed
check "scan warns when / is below what omarchy update needs" grep -q "omarchy update needs" \
  <<<"$(OMS_TEST_UPDATE_FLOOR=999999999999999 oms scan)"
check "scan stays quiet with enough free space" test -z "$(OMS_TEST_UPDATE_FLOOR=1 oms scan | grep "omarchy update needs")"

printf '\nPost-update hook\n'
hook_notifies() {
  local safe=$1 i
  : >"$CALLS"
  mkdir -p "$WORK/hookbin"
  printf '#!/usr/bin/env bash\necho "{\\"safeBytes\\": %s}"\n' "$safe" >"$WORK/hookbin/oms"
  # shellcheck disable=SC2016 # written into the stub as-is
  printf '#!/usr/bin/env bash\necho "notify $*" >>"$OMS_TEST_CALLS"\n' >"$WORK/hookbin/omarchy-notification-send"
  chmod +x "$WORK/hookbin/oms" "$WORK/hookbin/omarchy-notification-send"
  env PATH="$WORK/hookbin:$PATH" OMS_TEST_CALLS="$CALLS" OMS_NOTIFY_GB=5 bash "$ROOT/hooks/post-update"
  for i in {1..50}; do
    grep -q '^notify ' "$CALLS" && return 0
    sleep 0.1
  done
  return 1
}
hook_quiet() {
  ! hook_notifies "$1"
}
check "the hook notifies when more than the threshold can be swept" hook_notifies 6000000000
check "the hook offers a Sweep button that opens oms" grep -q -- "--action Sweep omarchy-launch-floating-terminal-with-presentation oms clean" "$CALLS"
check "the hook stays quiet below the threshold" hook_quiet 1000

printf '\nHook ownership\n'
seed
hook_dst="$SANDBOX/.config/omarchy/hooks/post-update.d/omasweep"
hook_rejected() {
  local action=$1 err=""
  err=$(oms hook "$action" </dev/null 2>&1 >/dev/null) && return 1
  grep -q 'not owned by omasweep' <<<"$err"
}

check "oms hook install succeeds on empty path" oms hook install
check "installed hook is a regular file matching repo hook" test ! -L "$hook_dst" -a -f "$hook_dst" -a -r "$hook_dst"
check "installed hook matches bundled post-update hook" cmp -s "$ROOT/hooks/post-update" "$hook_dst"
check "oms hook status reports Installed on owned hook" grep -q 'Installed:' <<<"$(oms hook status)"

check "oms hook install succeeds again over owned hook" oms hook install
check "reinstalled hook still matches bundled post-update hook" cmp -s "$ROOT/hooks/post-update" "$hook_dst"

cat >"$hook_dst" <<'EOF'
#!/bin/bash

# omasweep post-update hook for Omarchy.
#
# omarchy update runs `mise up` and pulls new packages every time, so caches and
# old tool versions pile up. After an update this scans in the background and
# sends a notification when more than OMS_NOTIFY_GB (default 5) can be swept
# safely. It never deletes anything; the notification's Sweep button opens oms.
#
# Install:
#   install -Dm644 ~/.config/omarchy/plugins/io.github.e2goon.omasweep/hooks/post-update \
#     ~/.config/omarchy/hooks/post-update.d/omasweep

threshold_gb=${OMS_NOTIFY_GB:-5}
[[ $threshold_gb =~ ^[0-9]+$ ]] || exit 0
command -v oms >/dev/null 2>&1 || exit 0
command -v jq >/dev/null 2>&1 || exit 0

# Detached, so the update finishes without waiting for the scan.
# shellcheck disable=SC2016 # expanded by the detached shell
setsid bash -c '
  threshold=$(( $1 * 1073741824 ))
  safe=$(nice -n 19 ionice -c 3 oms scan --json 2>/dev/null | jq -r ".safeBytes // 0") || exit 0
  [[ $safe =~ ^[0-9]+$ ]] && (( safe >= threshold )) || exit 0
  size=$(numfmt --to=iec --suffix=B "$safe")
  if command -v omarchy-notification-send >/dev/null 2>&1; then
    omarchy-notification-send --app-name omasweep -g 󰃢 "$size can be swept" "Caches and old versions piled up by the update" \
      --action Sweep omarchy-launch-floating-terminal-with-presentation oms clean
  else
    notify-send -a omasweep "$size can be swept" "Run oms to pick and sweep"
  fi
' _ "$threshold_gb" >/dev/null 2>&1 </dev/null &
disown 2>/dev/null || true
exit 0
EOF
check "previous shipped v0.2.x hook fixture matches expected hash" test "$(sha256sum "$hook_dst" | cut -d' ' -f1)" = "7b7e06f178f5f56184171cc82f03f83ded92a88b61dd61c7f056acb20a0cce01"
check "oms hook status reports Installed on previous shipped hook" grep -q 'Installed:' <<<"$(oms hook status)"
check "oms hook install upgrades previous shipped omasweep hook" oms hook install
check "upgraded hook matches bundled post-update hook" cmp -s "$ROOT/hooks/post-update" "$hook_dst"

check "oms hook remove succeeds on owned hook" oms hook remove
check "owned hook is removed cleanly" test ! -e "$hook_dst" -a ! -L "$hook_dst"
check "oms hook status reports Not installed after removal" grep -q 'Not installed' <<<"$(oms hook status)"

mkdir -p "$(dirname "$hook_dst")"
cp "$ROOT/hooks/post-update" "$WORK/modified-hook"
printf '# user customization\n' >>"$WORK/modified-hook"
cp "$WORK/modified-hook" "$hook_dst"
check "oms hook install rejects user-modified omasweep hook" hook_rejected install
check "user-modified hook survives rejected install" cmp -s "$WORK/modified-hook" "$hook_dst"
check "oms hook remove rejects user-modified omasweep hook" hook_rejected remove
check "user-modified hook survives rejected remove" cmp -s "$WORK/modified-hook" "$hook_dst"
hook_status_out=$(oms hook status)
check "oms hook status warns on user-modified hook" grep -q "not owned by omasweep" <<<"$hook_status_out"
check "oms hook status does not report Installed on user-modified hook" test -z "$(grep -F "Installed:" <<<"$hook_status_out")"
rm -f "$hook_dst"

printf '#!/bin/bash\necho foreign-hook\n' >"$WORK/foreign-hook"
cp "$WORK/foreign-hook" "$hook_dst"
check "oms hook install rejects unowned regular file" hook_rejected install
check "unowned regular file content survives rejected install" cmp -s "$WORK/foreign-hook" "$hook_dst"
check "oms hook remove rejects unowned regular file" hook_rejected remove
check "unowned regular file content survives rejected remove" cmp -s "$WORK/foreign-hook" "$hook_dst"
hook_status_out=$(oms hook status)
check "oms hook status warns on unowned file" grep -q "not owned by omasweep" <<<"$hook_status_out"
check "oms hook status does not report Installed on unowned file" test -z "$(grep -F "Installed:" <<<"$hook_status_out")"
rm -f "$hook_dst"

printf '#!/bin/bash\necho outside-hook\n' >"$WORK/outside-expected"
cp "$WORK/outside-expected" "$OUTSIDE/custom-hook"
ln -s "$OUTSIDE/custom-hook" "$hook_dst"
check "oms hook install rejects symlink to external file" hook_rejected install
check "symlink survives rejected install" test -L "$hook_dst"
check "external target survives rejected install" cmp -s "$WORK/outside-expected" "$OUTSIDE/custom-hook"
check "oms hook remove rejects symlink to external file" hook_rejected remove
check "symlink survives rejected remove" test -L "$hook_dst"
check "external target survives rejected remove" cmp -s "$WORK/outside-expected" "$OUTSIDE/custom-hook"
rm -f "$hook_dst"

ln -s "$ROOT/hooks/post-update" "$hook_dst"
check "oms hook install rejects symlink to omasweep hook" hook_rejected install
check "symlink to omasweep hook survives rejected install" test -L "$hook_dst"
check "oms hook remove rejects symlink to omasweep hook" hook_rejected remove
check "symlink to omasweep hook survives rejected remove" test -L "$hook_dst"
rm -f "$hook_dst"

ln -s "$OUTSIDE/does-not-exist" "$hook_dst"
check "oms hook install rejects broken symlink" hook_rejected install
check "broken symlink survives rejected install" test -L "$hook_dst"
check "oms hook remove rejects broken symlink" hook_rejected remove
check "broken symlink survives rejected remove" test -L "$hook_dst"
check "oms hook status warns on broken symlink" grep -q "not owned by omasweep" <<<"$(oms hook status)"
rm -f "$hook_dst"

mkdir -p "$hook_dst"
touch "$hook_dst/keep.txt"
check "oms hook install rejects directory at hook path" hook_rejected install
check "directory at hook path survives rejected install" test -f "$hook_dst/keep.txt"
check "oms hook remove rejects directory at hook path" hook_rejected remove
check "directory at hook path survives rejected remove" test -f "$hook_dst/keep.txt"
rm -rf "$hook_dst"

mkfifo "$hook_dst"
check "oms hook install rejects FIFO at hook path" hook_rejected install
check "FIFO at hook path survives rejected install" test -p "$hook_dst"
check "oms hook remove rejects FIFO at hook path" hook_rejected remove
check "FIFO at hook path survives rejected remove" test -p "$hook_dst"
check "oms hook status warns on FIFO at hook path" grep -q "not owned by omasweep" <<<"$(oms hook status)"
rm -f "$hook_dst"

cp "$ROOT/hooks/post-update" "$hook_dst"
chmod 000 "$hook_dst"
check "oms hook install rejects unreadable file" hook_rejected install
check "unreadable file survives rejected install" test -f "$hook_dst"
check "oms hook remove rejects unreadable file" hook_rejected remove
check "unreadable file survives rejected remove" test -f "$hook_dst"
chmod 644 "$hook_dst"
check "unreadable file contents are preserved" cmp -s "$ROOT/hooks/post-update" "$hook_dst"
rm -f "$hook_dst"

printf '\nDocker without the docker group\n'
seed
json=$(FAKE_DOCKER_GROUP=no oms scan --json)
check "docker is measured through sudo when it needs no password" target_is docker-build '.sudo and .bytes == 2000000000'
FAKE_DOCKER_GROUP=no oms clean --yes --only docker-build >/dev/null 2>&1
check "docker build cache is pruned through sudo" called "sudo -n docker builder prune -af"
python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$WORK/docker.sock"
chmod 000 "$WORK/docker.sock"
check "docker that never stored data is not offered" jq -e '[.targets[] | select(.id == "docker-build")] | length == 0' \
  <<<"$(FAKE_DOCKER_GROUP=no FAKE_SUDO=deny oms scan --json)"
mkdir -p "$SANDBOX/docker-root"
json=$(FAKE_DOCKER_GROUP=no FAKE_SUDO=deny oms scan --json)
check "unreachable docker shows an unknown size" target_is docker-build '.bytes == -1 and .sudo'
check "unreachable docker is not preselected" target_is docker-build '.tier == "review"'
chmod 600 "$WORK/docker.sock"
check "a stopped daemon the user can reach is not offered" jq -e '[.targets[] | select(.id == "docker-build")] | length == 0' \
  <<<"$(FAKE_DOCKER_GROUP=no FAKE_SUDO=deny oms scan --json)"
rm -f "$WORK/docker.sock"
check "docker without a socket is not offered" jq -e '[.targets[] | select(.id == "docker-build")] | length == 0' \
  <<<"$(FAKE_DOCKER_GROUP=no FAKE_SUDO=deny oms scan --json)"

printf '\nOwn command line\n'
seed
FAKE_REAL_PS=1 oms clean --yes --only huggingface >/dev/null 2>&1
check "oms does not mistake its own arguments for a running app" test ! -e "$SANDBOX/.cache/huggingface/hub/models--x"

printf '\nFailing tool\n'
seed
FAKE_MISE_EXIT=3 oms clean --yes --only mise >"$WORK/out" 2>&1
status=$?
check "a tool exiting with 3 is reported as failed" grep -q 'failed, see oms log' "$WORK/out"
check "a failed sweep exits non-zero" test "$status" -ne 0
seed
FAKE_MISE_EXIT=3 oms clean --yes --hold --only mise >/dev/null 2>&1
check "the hold prompt gets the exit code" called "omarchy-show-done 1"

printf '\nWithout sudo\n'
seed
FAKE_SUDO=deny oms clean --yes >/dev/null 2>&1
check "sudo targets are skipped" not_called "paccache -rk"
check "crash dumps survive" test -f "$SANDBOX/coredump/core.app.1000.zst"
check "user caches are still swept" test ! -e "$SANDBOX/.cache/thumbnails/large"

printf '\nGuards\n'
seed
OMS_STALE_DAYS=30d check "a malformed OMS_STALE_DAYS stops the run" rejects scan --json
OMS_STALE_DAYS=30d oms clean --yes --all >/dev/null 2>&1
check "nothing is removed after a malformed setting" test -d "$SANDBOX/Work/old/node_modules"
seed
oms clean --yes --only thumbnails --skip thumbnails >/dev/null 2>&1
check "--skip wins over --only" test -f "$SANDBOX/.cache/thumbnails/large/a.png"
blob "$OUTSIDE/cache/thumbnails/x/f" 10
env HOME="$SANDBOX" PATH="$STUBS:$PATH" XDG_CACHE_HOME="$OUTSIDE/cache" XDG_STATE_HOME="$SANDBOX/.local/state" \
  OMS_TEST_CALLS="$CALLS" "$OMS" clean --yes --only thumbnails >/dev/null 2>&1
check "caches outside HOME are refused" test -f "$OUTSIDE/cache/thumbnails/x/f"
check "caches outside HOME are not offered" jq -e '[.targets[] | select(.id == "thumbnails")] | length == 0' \
  <<<"$(env HOME="$SANDBOX" PATH="$STUBS:$PATH" XDG_CACHE_HOME="$OUTSIDE/cache" OMS_TEST=1 OMS_TEST_CALLS="$CALLS" "$OMS" scan --json)"
check "unknown target is rejected" rejects clean --yes --only nope
check "--only without IDs is rejected" rejects clean --yes --only
check "--only with an empty value is rejected" rejects clean --yes --only ''
check "an empty ID in a list is rejected" rejects clean --yes --only thumbnails,,npm
check "--skip= with an unknown ID is rejected" rejects clean --yes --skip=nope
check "a retired target ID is ignored, not rejected" oms clean --dry-run --yes --only thumbnails,orphans
check "sweeping without a terminal needs --yes" rejects clean
check "rejected runs touch nothing" test ! -s "$CALLS" -a -f "$SANDBOX/.cache/thumbnails/large/a.png"
check "--version prints the version" prints_version --version
check "-v prints the version" prints_version -v

printf '\n%d passed, %d failed\n' "$passed" "$failed"
((failed == 0))
