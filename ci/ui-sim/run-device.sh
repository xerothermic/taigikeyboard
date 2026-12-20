#!/usr/bin/env bash
# Run the UI-simulator harness on one fresh simulator. PERSONAL CI, NOT FOR UPSTREAM.
#
# Usage: ci/ui-sim/run-device.sh <label> <small|large|ipad|ipad11>
# Env:   APP_PATH     built TaigiKeyboard.app (iphonesimulator)
#        HARNESS_DD   derived data of `xcodebuild build-for-testing` for ci/ui-sim
#        UISIM_OUT    output root (artifacts go to $UISIM_OUT/<label>/artifact)
#        UISIM_EXPECT whole (default) or split: what the iPad landscape test expects to find
# Appends a per-device summary to $GITHUB_STEP_SUMMARY (and prints it).
# Exits with the xcodebuild test status.

set -uo pipefail

LABEL="$1"
KIND="$2"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXT_ID="com.pcintaiwan.TaigiKeyboard.TaigiKeyboardExtension"
APP_ID="com.pcintaiwan.TaigiKeyboard"
OUT="$UISIM_OUT/$LABEL"
ART="$OUT/artifact"
RESULT="$OUT/result.xcresult"
mkdir -p "$ART"
SUMMARY_FILE="$OUT/summary.md"

summary() { echo "$*" >> "$SUMMARY_FILE"; }
finish() {
  local status="$1"
  echo "================ UI sim summary: $LABEL ================"
  cat "$SUMMARY_FILE"
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then cat "$SUMMARY_FILE" >> "$GITHUB_STEP_SUMMARY"; fi
  if [ -n "${UDID:-}" ]; then
    xcrun simctl shutdown "$UDID" > /dev/null 2>&1 || true
    xcrun simctl delete "$UDID" > /dev/null 2>&1 || true
  fi
  exit "$status"
}

: > "$SUMMARY_FILE"
summary "### UI sim: $LABEL"
summary ""

# --- Pick and create the simulator -------------------------------------------
xcrun simctl list -j > "$OUT/simctl.json"
if ! PICK="$(python3 -I "$HERE/pick_device.py" "$KIND" "$OUT/simctl.json")"; then
  summary "- **FAIL**: no simulator device type for '$KIND'"
  finish 1
fi
IFS=$'\t' read -r TYPE_ID RUNTIME_ID TYPE_NAME <<< "$PICK"
echo "Device type: $TYPE_NAME ($TYPE_ID), runtime $RUNTIME_ID"
summary "- Device: $TYPE_NAME, runtime \`${RUNTIME_ID##*.}\`"

if ! UDID="$(xcrun simctl create "uisim-$LABEL" "$TYPE_ID" "$RUNTIME_ID")"; then
  UDID=""
  summary "- **FAIL**: simctl create"
  finish 1
fi
echo "UDID: $UDID"

# Show the software keyboard: Simulator.app's "Connect Hardware Keyboard" hides it.
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false || true

if ! xcrun simctl bootstatus "$UDID" -b || ! xcrun simctl install "$UDID" "$APP_PATH"; then
  summary "- **FAIL**: simulator boot or app install"
  finish 1
fi

# --- Enable the keyboard without UI (unverified; the tests fall back to Settings) ---
sp() { xcrun simctl spawn "$UDID" "$@"; }
sp defaults write -g AppleKeyboards -array "$EXT_ID" "en_US@sw=QWERTY;hw=Automatic" "emoji@sw=Emoji" || true
sp defaults write -g AppleKeyboardsExpanded -int 1 || true
sp defaults write com.apple.Preferences KeyboardsCurrentAndNext -array "$EXT_ID" "en_US@sw=QWERTY;hw=Automatic" || true
sp defaults write com.apple.Preferences KeyboardLastUsed -string "$EXT_ID" || true
sp defaults write com.apple.Preferences KeyboardLastChosen -string "$EXT_ID" || true
sp defaults write -g DidShowContinuousPathIntroduction -bool true || true
sp defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true || true
echo "--- AppleKeyboards after write:"
sp defaults read -g AppleKeyboards || true

# Reboot so the keyboard daemons read the new preferences.
xcrun simctl shutdown "$UDID" || true
if ! xcrun simctl bootstatus "$UDID" -b; then
  summary "- **FAIL**: simulator reboot"
  finish 1
fi
echo "--- AppleKeyboards after reboot:"
sp defaults read -g AppleKeyboards || true
echo "--- Registered keyboard extensions:"
sp pluginkit -m -v -p com.apple.keyboard-service 2>&1 || true

# Launch the containing app once (first-run setup, if any) and keep a screenshot of it.
xcrun simctl launch "$UDID" "$APP_ID" || true
sleep 5
xcrun simctl io "$UDID" screenshot "$ART/$LABEL-taigikeyboard-app.png" > /dev/null 2>&1 || true
xcrun simctl terminate "$UDID" "$APP_ID" > /dev/null 2>&1 || true

# --- Run the UI tests -------------------------------------------------------
LOG="$OUT/xcodebuild-test.log"
TEST_RUNNER_UISIM_DEVICE="$LABEL" TEST_RUNNER_UISIM_EXPECT="${UISIM_EXPECT:-whole}" xcodebuild test-without-building \
  -project "$HERE/UISimHarness.xcodeproj" \
  -scheme UISimHarness \
  -derivedDataPath "$HARNESS_DD" \
  -destination "id=$UDID" \
  -resultBundlePath "$RESULT" \
  > "$LOG" 2>&1
STATUS=$?
cp "$LOG" "$ART/" || true

echo "--- Test results ($LABEL):"
grep -E "^(Test [Cc]ase .*(passed|failed|skipped)|Executed|\*\* TEST)|error:|UISIM\|" "$LOG" | tail -120 || true

# --- Export screenshots -------------------------------------------------------
EXPORT="$OUT/attachments"
mkdir -p "$EXPORT"
if xcrun xcresulttool export attachments --path "$RESULT" --output-path "$EXPORT" > "$OUT/export.log" 2>&1; then
  python3 -I "$HERE/export_attachments.py" "$EXPORT" || true
  if [ -d "$EXPORT/named" ]; then cp -R "$EXPORT/named" "$ART/screenshots"; else cp -R "$EXPORT" "$ART/screenshots"; fi
else
  echo "xcresulttool export attachments failed (older Xcode?):"
  cat "$OUT/export.log"
  # Fallback: ship the whole result bundle; open it in Xcode to see the attachments.
  if [ -d "$RESULT" ]; then cp -R "$RESULT" "$ART/"; fi
fi

# --- Summary -----------------------------------------------------------------
if [ "$STATUS" -eq 0 ]; then summary "- Result: **PASS**"; else summary "- Result: **FAIL** (xcodebuild exit $STATUS)"; fi
summary ""
summary '```'
grep -E "^Test [Cc]ase .*(passed|failed|skipped)" "$LOG" | sed -E 's/^Test Case .-\[[A-Za-z0-9_.]+ ([A-Za-z0-9_]+)\]. /\1 /' >> "$SUMMARY_FILE" || true
grep -E "error: -\[|XCTAssert|failed -" "$LOG" | head -20 >> "$SUMMARY_FILE" || true
grep -oE "UISIM\|.*" "$LOG" | grep -E "\|(keyboard|typing|rotation|switch|settings|landscape)\|" \
  | grep -vE "\|typing\|tap " | sed -E 's/^UISIM\|[^|]*\|//' >> "$SUMMARY_FILE" || true
summary '```'
summary ""

finish "$STATUS"
