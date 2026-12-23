#!/usr/bin/env bash
# Maintains this personal fork.
#
#   main  is upstream's latest published nightly, which has been tested and packaged there.
#         Never commit to it.
#   t4    is main plus our patches: one commit each, with a `Patch-Id: <slug>` trailer.
#         PATCHES.md says why we carry each one and what lets us drop it.
#
#   scripts/t4.sh update <host|local>…
#                          The usual update: sync, build what is new, then deploy to each server.
#                          Desktop apps then take the new build with scripts/t4-app.sh.
#   scripts/t4.sh sync     Rebase t4 onto the latest nightly, check it, push both branches.
#   scripts/t4.sh build    Build the desktop app into release/.
#   scripts/t4.sh server [linux-x64|darwin-arm64]…
#                          Build server archives into release/server/ (default: both).
#   scripts/t4.sh deploy <host|local> [version]
#                          Install the newest server build there and restart its T3 service. Keeps
#                          a copy of its database in ~/t3-backups first. Stops when agents are at
#                          work there, which the restart would interrupt; T4_FORCE=1 goes on.
#   scripts/t4.sh switch   Move this Mac from the official 0.1.18 to the newest server build: stop T3,
#                          copy its data, install, start, show the version.
#   scripts/t4.sh back     Return to 0.1.18 with the data as it was at the switch.
#   scripts/t4.sh patches  List the patches we carry, and check them against PATCHES.md.
#   scripts/t4.sh exec …   Run a command in the dev shell, e.g. `exec vp run dev`.
#
# To change a patch, amend its commit (`git commit --fixup` + `git rebase --autosquash main`).
# A failed sync leaves t4 as it was. Exit codes: 2 conflict, 3 checks failed, 4 agents at work.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

official=0.1.18
service="gui/$(id -u)/com.t3tools.t3code.service"
plist="$HOME/Library/LaunchAgents/com.t3tools.t3code.service.plist"
backup="$HOME/t3-backup-$official"
kept=(.t3/userdata/statev2.sqlite .t3/userdata/statev2.sqlite-wal .t3/userdata/statev2.sqlite-shm
  .t3/userdata/settings.json .t3/service.env .gemini/config/mcp_config.json)

fail() { echo "Stopped: $*" >&2; exit 1; }

newest_build() {
  find release/server -name "t3-*-$1.tar.gz" | sed "s|.*/t3-||; s|-$1.tar.gz||" | sort -V | tail -1
}

running() {
  curl -fsS -m 5 http://127.0.0.1:3773/.well-known/t3/environment 2>/dev/null |
    sed -n "s/.*\"$1\":\"\([^\"]*\)\".*/\1/p"
}

refuse_inside_t3() {
  local inside="${T3CODE_THREAD_ID:-}${T3_BOOT_SERVICE_UNIT:-}${T3_SERVICE_LAUNCHER_CONTEXT:-}" server pid=$$
  [[ "${TERM_PROGRAM:-}" != t3code ]] || inside=terminal
  server="$(launchctl print "$service" 2>/dev/null | sed -n 's/^[[:space:]]*pid = //p' | head -1)" || true
  while [[ -n "$server" && "${pid:-0}" -gt 1 ]]; do
    [[ "$pid" != "$server" ]] || inside=process
    pid="$(ps -o ppid= -p "$pid" | tr -d ' ')"
  done
  [[ -z "$inside" ]] ||
    fail "this runs inside T3, which it must stop. Use Terminal or SSH. Nothing changed."
}

stop_t3() {
  launchctl bootout --wait "$service" 2>/dev/null || true
  ! launchctl print "$service" >/dev/null 2>&1 || fail "T3 did not stop. Nothing changed."
}

# Copies the files that exist, so a partial set is never taken for a whole one.
copy_kept() {
  local file
  for file in "${kept[@]}"; do
    [[ -e "$1/$file" ]] || continue
    mkdir -p "$(dirname "$2/$file")" && /bin/cp -pc "$1/$file" "$2/$file" || return 1
  done
}

wait_for() {
  local tries
  for ((tries = 0; tries < 120; tries++)); do
    [[ "$(running serverVersion)" != "$1" ]] || return 0
    sleep 1
  done
  return 1
}

# T3 saves the PATH of whoever installs its service, so installs run with the one it has.
service_path() { plutil -extract EnvironmentVariables.PATH raw "$plist"; }

switch() {
  local version now path
  refuse_inside_t3
  version="$(newest_build darwin-arm64)"
  [[ -n "$version" ]] || fail "release/server has no build. Run scripts/t4.sh server darwin-arm64."
  now="$(running serverVersion)" || true
  [[ "$now" == "$official" ]] ||
    fail "T3 here is '${now:-not running}', not $official. For a later build use: scripts/t4.sh deploy local"
  [[ -f "$HOME/.t3/runtime/versions/$official/.install-complete" ]] ||
    fail "$official is not on disk, so there would be no way back."
  [[ ! -e "$backup" ]] || fail "$backup exists already. Move it away first."
  path="$(service_path)" || fail "cannot read $plist."

  echo "1/4 Stopping T3 $official"
  stop_t3
  echo "2/4 Copying its data to $backup"
  rm -rf "$backup.partial"
  { mkdir -m 700 "$backup.partial" && copy_kept "$HOME" "$backup.partial" &&
    [[ -f "$backup.partial/.t3/userdata/statev2.sqlite" ]] && mv "$backup.partial" "$backup"; } ||
    fail "the copy failed; T3's data is unchanged. Start $official again: launchctl bootstrap gui/$(id -u) $plist"
  echo "3/4 Installing $version"
  # An unreachable address: the server must not replace itself with an official release.
  grep -qs '^T3CODE_RELEASE_BASE_URL=' "$HOME/.t3/service.env" ||
    printf '\nT3CODE_RELEASE_BASE_URL=http://127.0.0.1:9\n' >>"$HOME/.t3/service.env" ||
    fail "cannot write service.env. Return with: scripts/t4.sh back"
  T4_SHELL=1 PATH="$path" "$PWD/scripts/t4.sh" deploy local "$version" ||
    fail "the install failed. Return with: scripts/t4.sh back"
  echo "4/4 Waiting for the server"
  wait_for "$version" ||
    fail "T3 does not answer as $version (it says '$(running serverVersion || true)'). Log: ~/.t3/userdata/logs/boot-service.log. Return with: scripts/t4.sh back"
  echo "T3 runs $(running serverVersion) and shows as \"$(running label)\"."
}

back() {
  local answer path after
  refuse_inside_t3
  [[ -f "$backup/.t3/userdata/statev2.sqlite" ]] || fail "there is no copy in $backup. Nothing changed."
  [[ "$(running serverVersion || true)" != "$official" ]] || fail "T3 already runs $official. Nothing changed."
  path="$(service_path)" || fail "cannot read $plist."
  read -r -p "Everything done in T3 since the switch goes out of T3. Type yes to go back: " answer || true
  [[ "$answer" == yes ]] || fail "not confirmed. Nothing changed."

  echo "1/4 Stopping T3"
  stop_t3
  after="$HOME/t3-after-switch-$(date +%Y%m%d-%H%M%S)"
  echo "2/4 Keeping the newer data in $after"
  { mkdir -m 700 "$after" && copy_kept "$HOME" "$after"; } ||
    fail "the copy failed and T3 is stopped. Run scripts/t4.sh back again."
  echo "3/4 Restoring the data of $official"
  { rm -f "$HOME/.t3/userdata/statev2.sqlite"{,-wal,-shm} && copy_kept "$backup" "$HOME"; } ||
    fail "the restore failed and T3 is stopped. Run scripts/t4.sh back again."
  echo "4/4 Starting $official"
  PATH="$path" "$HOME/.local/bin/t3" update "$official" --allow-downgrade --yes </dev/null ||
    fail "T3 did not change version. Run scripts/t4.sh back again."
  wait_for "$official" || fail "T3 does not answer as $official. Log: ~/.t3/userdata/logs/boot-service.log"
  echo "T3 runs $(running serverVersion). The copy in $backup is still there."
}

# These two need only what macOS has, and must not hand T3 the dev shell's PATH.
case "${1:-}" in
  switch | back) "$1"; exit ;;
esac

# Node, pnpm and Rust come from the dev shell in nix/.
if [[ -z "${T4_SHELL:-}" ]]; then
  exec nix develop path:./nix --command "$PWD/scripts/t4.sh" "$@"
fi
# Another project's shell may export this. Upstream's type check fails on that layout.
unset PNPM_CONFIG_ENABLE_GLOBAL_VIRTUAL_STORE
export PATH="$PWD/node_modules/.bin:$PATH"

documented() {
  diff <(git log --reverse --format='%(trailers:key=Patch-Id,valueonly,separator=%x2C)' main..t4) \
    <(sed -n 's/^### `\(.*\)`$/\1/p' PATCHES.md) >&2 ||
    { echo "PATCHES.md does not match the patches (< only a commit, > only an entry)." >&2; return 1; }
}

sync() {
  if [[ "$(git branch --show-current)" != t4 || -n "$(git status --porcelain)" ]]; then
    echo "Sync needs t4 checked out with a clean tree." >&2
    exit 1
  fi
  documented
  local before nightly
  before="$(git rev-parse HEAD)"
  nightly="$(git ls-remote --tags --refs --sort=-v:refname upstream 'v*-nightly.*' |
    sed -n '1s|.*refs/tags/||p')"
  [[ -n "$nightly" ]] || { echo "Upstream has no nightly tags." >&2; exit 1; }
  git fetch --quiet --no-tags upstream "refs/tags/$nightly:refs/tags/$nightly"
  git fetch --quiet origin
  # Upstream's newest nightly can be older than main when main was set by hand.
  if git merge-base --is-ancestor "$nightly" main && git merge-base --is-ancestor main t4; then
    git push --quiet origin main
    git push --quiet --force-with-lease origin t4
    echo "Nothing newer than $nightly."
    return
  fi
  git merge-base --is-ancestor main "$nightly" ||
    { echo "main is not an ancestor of $nightly." >&2; exit 1; }
  git branch --force main "$nightly"

  if ! git -c rerere.enabled=true -c rerere.autoUpdate=true rebase --quiet main; then
    echo "Conflict while applying: $(git log -1 --format=%s REBASE_HEAD)" >&2
    git diff --name-only --diff-filter=U >&2
    git rebase --abort
    exit 2
  fi

  if ! { pnpm install --frozen-lockfile --silent && vp run check:changed main; }; then
    git reset --quiet --keep "$before"
    echo "Checks failed on the rebased patches. t4 is back at ${before:0:10}." >&2
    exit 3
  fi

  git push --quiet origin main
  git push --quiet --force-with-lease origin t4
  documented || true
  echo "t4 is $(git rev-list --count main..t4) patches on $nightly."
}

latest_nightly() { git describe --tags --abbrev=0 --match 'v*-nightly.*' main | sed 's/^v//'; }

# Upstream's archive for the same nightly already holds the native packages for each platform, so
# only the executable and web client, which carry our patches, are rebuilt and swapped in.
server() (
  local targets=("$@") nightly build version target stem stage
  [[ ${#targets[@]} -gt 0 ]] || targets=(linux-x64 darwin-arm64)
  [[ -z "$(git status --porcelain)" ]] || { echo "Commit first; the build stamps versions." >&2; exit 1; }
  # Upstream's packages only fit while no patch changes dependencies.
  git diff --quiet main -- pnpm-lock.yaml native patches ||
    { echo "A patch changes dependencies or native code, which this build does not rebuild." >&2; exit 1; }
  nightly="$(latest_nightly)"
  mkdir -p release/upstream release/server
  # Two more digits on the run number keep this a nightly to T3, newer than the one it is built on.
  build=1
  while [[ -n "$(find release/server -name "t3-$nightly$(printf %02d "$build")-*")" ]]; do build=$((build + 1)); done
  version="$nightly$(printf %02d "$build")"
  echo "Building $version (${targets[*]})"

  for target in "${targets[@]}"; do
    gh release download "v$nightly" -R pingdotgg/t3code -D release/upstream --skip-existing \
      -p "t3-$nightly-$target.tar.gz"
  done
  gh release download "v$nightly" -R pingdotgg/t3code -D release/upstream --clobber -p SHA256SUMS
  (cd release/upstream && shasum -a 256 --ignore-missing --quiet -c SHA256SUMS)

  pnpm install --frozen-lockfile --silent
  [[ -f .env ]] || cp .env.example .env
  stage="$(mktemp -d)"
  trap 'git checkout --quiet -- "*package.json"; rm -rf "$stage"' EXIT
  node scripts/update-release-package-versions.ts "$version"
  export APP_VERSION="$version"
  vp run --filter @t3tools/web build >"$stage/web.log" 2>&1 &
  local web=$!
  for target in "${targets[@]}"; do
    node apps/server/scripts/cli.ts build-exe --target "$target"
    # The next target's build empties dist-exe.
    mv "apps/server/dist-exe/t3-$target" "$stage/t3-$target"
  done
  wait "$web" || { tail -40 "$stage/web.log" >&2; exit 1; }
  node scripts/apply-web-brand-assets.ts nightly apps/web/dist

  for target in "${targets[@]}"; do
    stem="t3-$version-$target"
    mkdir "$stage/$stem"
    tar -xzf "release/upstream/t3-$nightly-$target.tar.gz" -C "$stage/$stem" --strip-components=1
    rm -rf "$stage/$stem/client"
    cp -R apps/web/dist "$stage/$stem/client"
    find "$stage/$stem/client" -name '*.map' -delete
    install -m 755 "$stage/t3-$target" "$stage/$stem/t3"
    if [[ "$target" == linux-* ]]; then
      # shellcheck disable=SC2016 # $ORIGIN is for the dynamic linker
      patchelf --set-rpath '$ORIGIN/lib' "$stage/$stem/t3"
    else
      /usr/bin/codesign --force --sign - \
        --entitlements apps/server/resources/cli-entitlements.plist "$stage/$stem/t3"
    fi
    COPYFILE_DISABLE=1 tar -czf "$stage/$stem.tar.gz" -C "$stage" "$stem"
    mv "$stage/$stem.tar.gz" release/server/
    ls -lh "release/server/$stem.tar.gz"
  done
)

# Python, because not every machine has the sqlite3 command.
busy_check='
import os, sqlite3, sys
db = sqlite3.connect("file:" + os.path.expanduser("~/.t3/userdata/statev2.sqlite") + "?mode=ro", uri=True, timeout=20)
busy = db.execute("""select count(*) from orchestration_v2_projection_runs where status not in
  ("completed", "cancelled", "interrupted", "failed", "rolled_back")""").fetchone()[0]
if busy:
    sys.exit(f"{busy} agent runs are at work or waiting there.")
'
database_copy='
import os, sqlite3, sys, time
home = os.path.expanduser("~")
os.umask(0o077)
os.makedirs(home + "/t3-backups", exist_ok=True)
copy = home + "/t3-backups/" + time.strftime("%Y%m%d-%H%M%S") + "-before-" + sys.argv[1] + ".sqlite"
source = sqlite3.connect("file:" + home + "/.t3/userdata/statev2.sqlite?mode=ro", uri=True, timeout=20)
target = sqlite3.connect(copy)
source.backup(target)
if target.execute("pragma quick_check").fetchone()[0] != "ok":
    sys.exit("The copy of the database is damaged.")
print("Copy of the database:", copy)
'

deploy() {
  local host="${1:?Usage: scripts/t4.sh deploy <host|local> [version]}" version="${2:-}" target archive
  local run=(ssh "$host")
  # T3 saves the PATH of whoever installs its service; keep the one it has, not the dev shell's.
  [[ "$host" != local ]] || run=(env "PATH=$(service_path)" bash -c)
  if [[ "$host" == local && -n "${T3CODE_THREAD_ID:-}" ]]; then
    echo "This would stop the server running this agent. Run it from a terminal outside T3 Code." >&2
    exit 1
  fi
  case "$("${run[@]}" 'uname -sm' </dev/null)" in
    "Linux x86_64") target=linux-x64 ;;
    "Darwin arm64") target=darwin-arm64 ;;
    *) echo "No server build for $host." >&2; exit 1 ;;
  esac
  [[ -n "$version" ]] || version="$(newest_build "$target")"
  archive="release/server/t3-$version-$target.tar.gz"
  [[ -f "$archive" ]] || { echo "No $archive. Run scripts/t4.sh server $target." >&2; exit 1; }
  if "${run[@]}" "curl -fsS -m 5 http://127.0.0.1:3773/.well-known/t3/environment" </dev/null 2>/dev/null |
    grep -qF "\"serverVersion\":\"$version\""; then
    echo "$host already runs $version."
    return
  fi
  if [[ -z "${T4_FORCE:-}" ]] && ! "${run[@]}" "python3 -" <<<"$busy_check"; then
    echo "Nothing changed on $host. Try again later, or set T4_FORCE=1." >&2
    exit 4
  fi
  "${run[@]}" "python3 - $version" <<<"$database_copy"
  # An unreachable address: the server must not replace itself with an official release.
  "${run[@]}" "grep -qs '^T3CODE_RELEASE_BASE_URL=' ~/.t3/service.env ||
    printf '\nT3CODE_RELEASE_BASE_URL=http://127.0.0.1:9\n' >>~/.t3/service.env" </dev/null
  # Unpacked where T3 keeps its versions, so its own updater checks the database and switches.
  "${run[@]}" "set -eu
    versions=\"\$HOME/.t3/runtime/versions\"
    [ ! -e \"\$versions/$version\" ] || { cat >/dev/null; exit 0; }
    staging=\"\$(mktemp -d \"\$versions/.staging-XXXXXX\")\"
    trap 'rm -rf \"\$staging\"' EXIT
    tar -xzf - -C \"\$staging\" --strip-components=1
    \"\$staging/t3\" --version
    echo $version >\"\$staging/.install-complete\"
    mv \"\$staging\" \"\$versions/$version\"" <"$archive"
  "${run[@]}" "\"\$HOME/.local/bin/t3\" update $version --yes" </dev/null
}

# Which commit each build is from, so an update without news builds nothing.
update() {
  local head version host failed=0
  sync
  head="$(git rev-parse HEAD)"
  version="$(sed -n "s/^$head //p" release/built 2>/dev/null | tail -1)"
  if [[ -z "$version" ]]; then
    scripts/t4.sh server
    version="$(newest_build darwin-arm64)"
    scripts/t4.sh build
    echo "$head $version" >>release/built
  fi
  for host in "$@"; do
    echo "== $host"
    scripts/t4.sh deploy "$host" "$version" || { failed=$?; echo "$host was not updated." >&2; }
  done
  return "$failed"
}

case "${1:-}" in
  # Exits here: the sync can replace this file while bash still reads it.
  update) shift; update "$@"; exit ;;
  sync) sync ;;
  server) shift; server "$@" ;;
  deploy) shift; deploy "$@" ;;
  build)
    pnpm install --frozen-lockfile --silent
    # Upstream's public identifiers; without them the app has no T3 Connect sign-in.
    [[ -f .env ]] || cp .env.example .env
    # The version of the servers, so no client calls a machine outdated.
    T3CODE_DESKTOP_VERSION="$(newest_build darwin-arm64)"
    export T3CODE_DESKTOP_VERSION
    # Either would put an update feed in the app, and with it the official releases.
    unset T3CODE_DESKTOP_UPDATE_REPOSITORY GITHUB_REPOSITORY
    vp run dist:desktop:dmg:arm64
    ls -lh "release/"*"$T3CODE_DESKTOP_VERSION"*.dmg
    ;;
  patches)
    git log --reverse --format='%h %(trailers:key=Patch-Id,valueonly,separator=%x2C)%x09%s' main..t4
    documented
    ;;
  exec)
    shift
    "$@"
    ;;
  *)
    sed -n '2,27s/^# \{0,1\}//p' "${BASH_SOURCE[0]}"
    exit 1
    ;;
esac
