#!/bin/zsh
# Run the UI tests in a simulator, Face ID included.
#
#   scripts/ui-tests.sh [--widget] [simulator name or id]   (default: iPhone 17)
#
# --widget also puts the Safe to Spend widget on the simulator's home screen
# (it changes the home screen, so it's opt-in).
#
# The simulator must already be signed in to a development server: the tests
# create (and clean up) "UITest …" entries there. Face ID is enrolled in the
# simulator, and a matching face is sent while the Face ID test runs.
set -euo pipefail
cd "$(dirname "$0")/.."

WIDGET=0
if [[ "${1:-}" == "--widget" ]]; then WIDGET=1; shift; fi
SIM=${1:-"iPhone 17"}
if [[ ! "$SIM" =~ ^[0-9A-F-]{36}$ ]]; then
  SIM=$(xcrun simctl list devices available | grep -m1 "    $SIM (" | grep -oE '[0-9A-F-]{36}')
fi
xcrun simctl boot "$SIM" 2>/dev/null || true

# Enrol Face ID, then keep "matching face" coming until the tests end.
xcrun simctl spawn "$SIM" notifyutil -s com.apple.BiometricKit.enrollmentChanged 1
xcrun simctl spawn "$SIM" notifyutil -p com.apple.BiometricKit.enrollmentChanged
match() {
  while true; do
    sleep 1
    xcrun simctl spawn "$SIM" notifyutil -p com.apple.BiometricKit_Sim.pearl.match >/dev/null 2>&1 || true
  done
}

xcodegen -q
# Sign in afresh first: the settings tests need the admin scope only the
# app's own sign-in grants.
xcodebuild test -project Ledger.xcodeproj -scheme Ledger -destination "id=$SIM" \
  -only-testing:LedgerUITests/SignInUITests

# Everything except the Face ID match test: nothing must match by accident.
TEST_RUNNER_LEDGER_WIDGET_TEST=$WIDGET xcodebuild test -project Ledger.xcodeproj -scheme Ledger -destination "id=$SIM" \
  -skip-testing:LedgerUITests/SignInUITests \
  -skip-testing:LedgerUITests/FaceIDUITests/testRevealAsksForFaceID

match &
MATCHER=$!
trap 'kill $MATCHER 2>/dev/null || true' EXIT
TEST_RUNNER_LEDGER_FACEID_MATCH=1 xcodebuild test -project Ledger.xcodeproj -scheme Ledger \
  -destination "id=$SIM" -only-testing:LedgerUITests/FaceIDUITests/testRevealAsksForFaceID
