#!/usr/bin/env bash
# Installs the desktop app that `scripts/t4.sh build` made, on any Mac. Needs no checkout.
#
#   t4-app.sh prepare <builder>  Fetch the newest app from the builder's checkout (~/d/t4), sign it
#                                with this Mac's own certificate and check it. T3 keeps running.
#   t4-app.sh install            Quit T3, keep a copy of its data and of the old app, start the new one.
#   t4-app.sh back               Put the last copy back: the old app, with its data from then.
set -euo pipefail

app="T3 Code (Nightly).app"
installed="/Applications/$app"
ready="$HOME/.cache/t4/ready"
data="$HOME/.t3/userdata"
backups="$HOME/t3-backups"
kept=(settings.json client-settings.json desktop-settings.json connection-catalog.json keybindings.json clerk secrets)

fail() { echo "Stopped: $*" >&2; exit 1; }
version_of() { plutil -extract CFBundleShortVersionString raw "$1/Contents/Info.plist"; }
running() {
  curl -fsS -m 3 http://127.0.0.1:3773/.well-known/t3/environment 2>/dev/null |
    sed -n 's/.*"serverVersion":"\([^"]*\)".*/\1/p'
}
sql() { /usr/bin/sqlite3 -cmd '.timeout 20000' "$@"; }

prepare() {
  local builder="${1:?Usage: t4-app.sh prepare <builder>}" zip version identity stage="$HOME/.cache/t4/stage"
  # shellcheck disable=SC2029 # the glob is for the builder
  zip="$(ssh "$builder" 'ls -t ~/d/t4/release/T3-Code-*-arm64.zip | head -1')"
  [[ -n "$zip" ]] || fail "$builder has no app. Run scripts/t4.sh build there."
  version="${zip##*/T3-Code-}"
  version="${version%-arm64.zip}"
  if [[ -d "$ready/$app" && "$(version_of "$ready/$app")" == "$version" ]]; then
    echo "$version is ready."
    return
  fi
  mkdir -p "$HOME/.cache/t4"
  rsync -a --partial "$builder:$zip" "$HOME/.cache/t4/${zip##*/}"
  rm -rf "$stage"
  mkdir "$stage"
  ditto -x -k "$HOME/.cache/t4/${zip##*/}" "$stage"
  # With a feed inside, the app would replace itself with the official one.
  [[ ! -e "$stage/$app/Contents/Resources/app-update.yml" ]] || fail "this build has an update feed."
  # The same certificate each time, so Keychain and macOS permissions still know the next build.
  identity="$(security find-identity -v -p codesigning | sed -n 's/^ *1) \([0-9A-F]*\) .*/\1/p')"
  codesign --force --deep --preserve-metadata=entitlements,flags --sign "${identity:--}" "$stage/$app" 2>&1 |
    { grep -v 'replacing existing signature' || true; }
  codesign --verify --deep --strict "$stage/$app"
  rm -rf "$ready"
  mv "$stage" "$ready"
  rm -f "$HOME/.cache/t4/${zip##*/}"
  echo "$version is ready."
}

outside_t3() {
  local pid=$$
  [[ -z "${T3CODE_THREAD_ID:-}" && "${TERM_PROGRAM:-}" != t3code ]] || pid=0
  while [[ "$pid" -gt 1 ]]; do
    [[ "$(ps -o comm= -p "$pid")" != "$installed"* ]] || pid=0
    [[ "$pid" == 0 ]] || pid="$(ps -o ppid= -p "$pid" | tr -d ' ')"
  done
  [[ "$pid" != 0 ]] || fail "this runs inside T3, which it must quit. Use the Terminal app. Nothing changed."
}

confirm() {
  local answer busy
  busy="$(sql "$data/statev2.sqlite" "select count(*) from orchestration_v2_projection_runs
    where status not in ('completed','cancelled','interrupted','failed','rolled_back')")"
  [[ "$busy" == 0 ]] || echo "Agents at work or waiting in T3 on this Mac: $busy. Quitting stops them."
  read -r -p "$1 Type yes: " answer || true
  [[ "$answer" == yes ]] || fail "not confirmed. Nothing changed."
}

quit_t3() {
  local tries
  # Not `tell application … to quit`, for which macOS asks a permission.
  osascript -l JavaScript -e 'ObjC.import("AppKit")
    const apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier("com.t3tools.t3code")
    for (let i = 0; i < apps.count; i++) apps.objectAtIndex(i).terminate' >/dev/null 2>&1 || true
  for ((tries = 0; tries < 60; tries++)); do
    pgrep -f '^/Applications/T3 Code \(Nightly\)\.app/|com\.t3tools\.t3code\.ShipIt' >/dev/null || return 0
    sleep 1
  done
  fail "T3 is still open. Quit it, then run this again. Nothing changed."
}

# Copies what the app needs to come back, with the database as one consistent file.
keep_data() {
  local file
  mkdir -p "$1"
  sql "$data/statev2.sqlite" ".backup '$1/statev2.sqlite'"
  [[ "$(sql "$1/statev2.sqlite" 'pragma quick_check')" == ok ]] || return 1
  for file in "${kept[@]}"; do
    [[ ! -e "$data/$file" ]] || /bin/cp -Rpc "$data/$file" "$1/$file"
  done
}

start() {
  local tries
  open "$installed"
  echo "Starting. If macOS asks for \"t3code Safe Storage\", enter your Mac password and choose Always Allow."
  for ((tries = 0; tries < 180; tries++)); do
    [[ "$(running)" != "$1" ]] || { echo "T3 runs $1."; return; }
    sleep 1
  done
  fail "T3 does not answer as $1 yet. If it does not open, return with: $0 back"
}

install_app() {
  local version old copy
  outside_t3
  [[ -d "$ready/$app" ]] || fail "no app is ready. Run: $0 prepare <builder>"
  version="$(version_of "$ready/$app")"
  old="$(version_of "$installed")"
  [[ "$old" != "$version" ]] || { echo "This Mac already has $version."; return; }
  confirm "Quit T3 and change $old to $version?"
  quit_t3
  copy="$backups/$(date +%Y%m%d-%H%M%S)-app-$old"
  umask 077
  keep_data "$copy" || { open "$installed"; fail "the copy of the data failed. T3 is unchanged."; }
  # An official update that was downloaded before must not install itself later.
  [[ ! -d "$HOME/Library/Caches/t3code-updater" ]] || mv "$HOME/Library/Caches/t3code-updater" "$copy/"
  mv "$installed" "$copy/$app" || {
    open "$installed"
    fail "macOS did not let this move the app. Allow Terminal in System Settings → Privacy & Security → App Management, then run this again."
  }
  mv "$ready/$app" "$installed"
  echo "Copy of the old app and its data: $copy"
  start "$version"
}

back() {
  local copy old after
  outside_t3
  copy="$(find "$backups" -maxdepth 1 -name '*-app-*' ! -name '*-after-*' 2>/dev/null | sort | tail -1)"
  [[ -d "$copy/$app" ]] || fail "there is no copy to return to. Nothing changed."
  old="$(version_of "$copy/$app")"
  confirm "Return to $old? What was done in T3 since then goes out of T3."
  quit_t3
  after="$backups/$(date +%Y%m%d-%H%M%S)-app-after-$(version_of "$installed")"
  umask 077
  keep_data "$after" || fail "the copy of the newer data failed. Open T3 again; nothing changed."
  mv "$installed" "$after/$app"
  rm -f "$data/statev2.sqlite"{,-wal,-shm}
  /bin/cp -pc "$copy/statev2.sqlite" "$data/statev2.sqlite"
  local file
  for file in "${kept[@]}"; do
    [[ ! -e "$copy/$file" ]] || { rm -rf "${data:?}/$file" && /bin/cp -Rpc "$copy/$file" "$data/$file"; }
  done
  mv "$copy/$app" "$installed"
  echo "The newer data is in $after"
  start "$old"
}

case "${1:-}" in
  prepare) shift; prepare "$@" ;;
  install) install_app ;;
  back) back ;;
  *) sed -n '2,8s/^# \{0,1\}//p' "$0"; exit 1 ;;
esac
