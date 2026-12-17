#!/bin/bash
#
# Unit tests for bin/ohmydebn-brave-analytics-off and
# bin/ohmydebn-vscode-telemetry-off, which turn off Brave's product
# analytics and usage ping (in Brave Origin's and Brave Browser's Local
# State) and VS Code's telemetry (in its JSONC settings.json), once per
# user and profile, keeping anything the user set, and the two Brave
# launchers, which run the Brave one before their browser starts. Runs on a scratch home with VS Code's path pointed at a
# stand-in, so nothing here touches the real profile or settings.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== bin/ohmydebn-brave-analytics-off / ohmydebn-vscode-telemetry-off / Brave launchers ==="

setup() {
  mock_init
  H="$MOCK_DIR/home"
  mkdir -p "$H"
  PROFILE="$H/.config/BraveSoftware/Brave-Origin"
  LS="$PROFILE/Local State"
  BPROFILE="$H/.config/BraveSoftware/Brave-Browser"
  BLS="$BPROFILE/Local State"
  SETTINGS="$H/.config/Code/User/settings.json"
  printf '#!/bin/bash\n' >"$MOCK_DIR/code"
  chmod +x "$MOCK_DIR/code"
  sed "s#/usr/bin/code#$MOCK_DIR/code#g" "$REPO_ROOT/bin/ohmydebn-vscode-telemetry-off" >"$MOCK_DIR/vscode-off"
}

brave() {
  HOME="$H" PATH="$(mock_path)" bash "$REPO_ROOT/bin/ohmydebn-brave-analytics-off" </dev/null >/dev/null 2>&1
  STATUS=$?
}
vscode() {
  HOME="$H" PATH="$(mock_path)" bash "$MOCK_DIR/vscode-off" </dev/null >/dev/null 2>&1
  STATUS=$?
}
exists() { [[ -e "$1" ]] && echo yes || echo no; }

# --- Brave: an existing profile gets both turned off, the rest kept ---
setup
mkdir -p "$PROFILE"
echo '{"brave":{"origin":{"free_tier_accepted":true},"p3a":{"notice_acknowledged":true}},"browser":{"x":1}}' >"$LS"
chmod 600 "$LS"
brave
assert_eq "brave: exits 0" "0" "$STATUS"
assert_eq "brave: P3A off" "false" "$(jq -r .brave.p3a.enabled "$LS")"
assert_eq "brave: usage ping off" "false" "$(jq -r .brave.stats.reporting_enabled "$LS")"
assert_eq "brave: keeps the rest of brave.p3a" "true" "$(jq -r .brave.p3a.notice_acknowledged "$LS")"
assert_eq "brave: keeps the rest of Local State" "1" "$(jq -r .browser.x "$LS")"
assert_eq "brave: keeps the file's mode" "600" "$(stat -c %a "$LS")"
assert_eq "brave: leaves its marker" "yes" "$(exists "$H/.local/state/ohmydebn-config/brave-origin-analytics-off")"
echo '{"brave":{"p3a":{"enabled":true}}}' >"$LS"
brave
assert_eq "brave: runs once, so analytics turned back on stay on" "true" "$(jq -r .brave.p3a.enabled "$LS")"
mock_cleanup

# --- Brave: settings the user already chose are kept ---
setup
mkdir -p "$PROFILE"
echo '{"brave":{"p3a":{"enabled":true},"stats":{"reporting_enabled":true}}}' >"$LS"
brave
assert_eq "brave, user's P3A choice: kept" "true" "$(jq -r .brave.p3a.enabled "$LS")"
assert_eq "brave, user's usage-ping choice: kept" "true" "$(jq -r .brave.stats.reporting_enabled "$LS")"
mock_cleanup

# --- Brave: open, so wait for the next update ---
setup
mkdir -p "$PROFILE"
echo '{}' >"$LS"
ln -s "myhost-1234" "$PROFILE/SingletonLock"
brave
assert_eq "brave, running: exits 0" "0" "$STATUS"
assert_eq "brave, running: Local State untouched" "{}" "$(cat "$LS")"
assert_eq "brave, running: no marker, so it tries again" "no" "$(exists "$H/.local/state/ohmydebn-config/brave-origin-analytics-off")"
rm "$PROFILE/SingletonLock"
brave
assert_eq "brave, closed at the next update: done then" "false" "$(jq -r .brave.p3a.enabled "$LS")"
mock_cleanup

# --- Brave: no profile yet (the seed covers it) and unreadable Local State ---
setup
brave
assert_eq "brave, no profile: exits 0" "0" "$STATUS"
assert_eq "brave, no profile: creates nothing" "no" "$(exists "$PROFILE")"
assert_eq "brave, no profile: no marker" "no" "$(exists "$H/.local/state/ohmydebn-config/brave-origin-analytics-off")"
mkdir -p "$PROFILE"
echo 'not json' >"$LS"
brave
assert_eq "brave, Local State jq can't read: left as it was" "not json" "$(cat "$LS")"
assert_eq "brave, Local State jq can't read: no temporary file left" "" "$(find "$PROFILE" -name 'Local State.*')"
mock_cleanup

# --- the shipped seed already has both off, so a seeded profile stays as seeded ---
setup
mkdir -p "$PROFILE"
cp "$REPO_ROOT/config/BraveSoftware/Brave-Origin/Local State" "$LS"
BEFORE=$(jq -S . "$LS")
brave
assert_eq "brave, seeded profile: unchanged" "$BEFORE" "$(jq -S . "$LS")"
mock_cleanup

# --- Brave Browser: its own profile and marker, independent of Origin's ---
setup
mkdir -p "$PROFILE" "$BPROFILE"
echo '{}' >"$LS"
echo '{"brave":{"stats":{"reporting_enabled":true}}}' >"$BLS"
ln -s "myhost-1234" "$PROFILE/SingletonLock"
brave
assert_eq "brave browser: P3A off" "false" "$(jq -r .brave.p3a.enabled "$BLS")"
assert_eq "brave browser: the user's usage-ping choice kept" "true" "$(jq -r .brave.stats.reporting_enabled "$BLS")"
assert_eq "brave browser: its own marker" "yes" "$(exists "$H/.local/state/ohmydebn-config/brave-browser-analytics-off")"
assert_eq "brave browser done, Origin open: Origin untouched" "{}" "$(cat "$LS")"
assert_eq "brave browser done, Origin open: no Origin marker" "no" "$(exists "$H/.local/state/ohmydebn-config/brave-origin-analytics-off")"
mock_cleanup

# --- the shipped Brave Browser seed has both off too ---
setup
mkdir -p "$BPROFILE"
cp "$REPO_ROOT/config/BraveSoftware/Brave-Browser/Local State" "$BLS"
BEFORE=$(jq -S . "$BLS")
brave
assert_eq "brave browser, seeded profile: unchanged" "$BEFORE" "$(jq -S . "$BLS")"
mock_cleanup

# --- the launchers: the helper first, then the browser ---
for spec in "ohmydebn-brave-origin brave-origin" "ohmydebn-brave-browser brave-browser"; do
  read -r launcher package <<<"$spec"
  setup
  mock_bin dpkg <<'EOF2'
#!/bin/bash
exit 0
EOF2
  printf '#!/bin/bash\nmock_log "analytics-off"\n' | mock_bin ohmydebn-brave-analytics-off
  printf '#!/bin/bash\nmock_log "%s $*"\n' "$package" | mock_bin "$package"
  sed -e "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g" -e "s#/usr/bin/$package#$MOCK_BIN/$package#g" \
    "$REPO_ROOT/bin/$launcher" >"$MOCK_DIR/launcher"
  HOME="$H" PATH="$(mock_path)" bash "$MOCK_DIR/launcher" </dev/null >/dev/null 2>&1
  assert_eq "$launcher: turns analytics off, then starts the browser" "analytics-off" "$(head -1 "$MOCK_CALLS")"
  assert_contains "$launcher: starts the browser" "$(cat "$MOCK_CALLS")" "$package"
  mock_cleanup
done

# --- VS Code: no settings.json yet ---
setup
vscode
assert_eq "vscode, no settings: exits 0" "0" "$STATUS"
assert_eq "vscode, no settings: writes one with telemetry off" "off" "$(jq -r '."telemetry.telemetryLevel"' "$SETTINGS")"
assert_eq "vscode: leaves its marker" "yes" "$(exists "$H/.local/state/ohmydebn-config/vscode-telemetry-off")"
echo '{ "telemetry.telemetryLevel": "all" }' >"$SETTINGS"
vscode
assert_eq "vscode: runs once, so telemetry turned back on stays on" "all" "$(jq -r '."telemetry.telemetryLevel"' "$SETTINGS")"
mock_cleanup

# --- VS Code: an existing settings.json with comments ---
setup
mkdir -p "$(dirname "$SETTINGS")"
printf '{\n  // my font\n  "editor.fontSize": 14\n}\n' >"$SETTINGS"
vscode
assert_contains "vscode, JSONC: adds the setting" "$(cat "$SETTINGS")" '"telemetry.telemetryLevel": "off",'
assert_contains "vscode, JSONC: keeps the comment" "$(cat "$SETTINGS")" "// my font"
assert_eq "vscode, JSONC: still valid once comments are stripped" "14 off" \
  "$(sed 's#^ *//.*##' "$SETTINGS" | jq -r '[."editor.fontSize", ."telemetry.telemetryLevel"] | join(" ")')"
mock_cleanup

# --- VS Code: an empty object gets no trailing comma ---
setup
mkdir -p "$(dirname "$SETTINGS")"
printf '{\n}\n' >"$SETTINGS"
vscode
assert_eq "vscode, empty object: valid JSON" "off" "$(jq -r '."telemetry.telemetryLevel"' "$SETTINGS")"
mock_cleanup

# --- VS Code: the user's own level is kept ---
setup
mkdir -p "$(dirname "$SETTINGS")"
printf '{\n  "telemetry.telemetryLevel": "error"\n}\n' >"$SETTINGS"
vscode
assert_eq "vscode, user's level: kept" "error" "$(jq -r '."telemetry.telemetryLevel"' "$SETTINGS")"
mock_cleanup

# --- VS Code: not installed ---
setup
rm "$MOCK_DIR/code"
vscode
assert_eq "vscode, not installed: exits 0" "0" "$STATUS"
assert_eq "vscode, not installed: writes nothing" "no" "$(exists "$SETTINGS")"
assert_eq "vscode, not installed: no marker, so its installer does it later" "no" \
  "$(exists "$H/.local/state/ohmydebn-config/vscode-telemetry-off")"
mock_cleanup

test_summary
