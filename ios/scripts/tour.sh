#!/usr/bin/env bash
# Screenshots of one screen, top to bottom, into a folder on the Mac.
#   scripts/tour.sh <out-dir> <name> "<launch args>" [frames] [sim-id]
# e.g. scripts/tour.sh /tmp/shots activity "-LedgerTab 1" 6
# TAP="Safe to spend|Safe to spend" taps buttons by label prefix first.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=$1 NAME=$2 ARGS=$3 FRAMES=${4:-6}
SIM=${5:-74679A1C-F3E4-4FD6-A07F-7877325D0095}
mkdir -p "$OUT"
TEST_RUNNER_LEDGER_TOUR_DIR="$OUT" TEST_RUNNER_LEDGER_TOUR="$ARGS" \
TEST_RUNNER_LEDGER_TOUR_NAME="$NAME" TEST_RUNNER_LEDGER_TOUR_TAP="${TAP:-}" TEST_RUNNER_LEDGER_TOUR_FRAMES="$FRAMES" \
  xcodebuild -project Ledger.xcodeproj -scheme Ledger -destination "id=$SIM" \
  -derivedDataPath build/dd test -only-testing:LedgerUITests/ScreenTourUITests 2>&1 \
  | grep -E "error:|Test (Case|Suite).*(passed|failed|skipped)|TEST" | tail -5
