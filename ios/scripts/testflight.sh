#!/usr/bin/env bash
# Archive Ledger and upload it to App Store Connect, where it appears in
# TestFlight once processing finishes (usually 5–15 minutes).
#
# Needs DEVELOPMENT_TEAM in Config/Local.xcconfig, and either the Apple
# account signed in to Xcode (Settings → Accounts), or, for a machine
# without one (CI), an App Store Connect API key (Users and Access →
# Integrations → App Store Connect API, role "App Manager"):
#   ASC_KEY_ID        e.g. 2X9R4HXF34
#   ASC_ISSUER_ID     the UUID shown above the keys table
#   ASC_KEY_PATH      path to the downloaded AuthKey_<id>.p8
#
# Run from ios/:  scripts/testflight.sh
set -euo pipefail
cd "$(dirname "$0")/.."

grep -q '^DEVELOPMENT_TEAM = [A-Z0-9]\{10\}' Config/Local.xcconfig 2>/dev/null \
  || { echo "Set DEVELOPMENT_TEAM in Config/Local.xcconfig (see Local.example.xcconfig)"; exit 1; }

[[ -d Ledger/Resources/AppIcons.xcassets/AppIcons ]] \
  || echo "Note: no service icons, so this build shows plain glyphs. From the repo root: bun ios/scripts/fetch-app-icons.ts"

xcodegen
AUTH=(-allowProvisioningUpdates)
if [[ -n "${ASC_KEY_ID:-}" ]]; then
  : "${ASC_ISSUER_ID:?set ASC_ISSUER_ID with ASC_KEY_ID}"
  : "${ASC_KEY_PATH:?set ASC_KEY_PATH with ASC_KEY_ID}"
  AUTH+=(-authenticationKeyID "$ASC_KEY_ID"
    -authenticationKeyIssuerID "$ASC_ISSUER_ID"
    -authenticationKeyPath "$ASC_KEY_PATH")
fi

xcodebuild -project Ledger.xcodeproj -scheme Ledger -configuration Release \
  -destination 'generic/platform=iOS' -archivePath build/Ledger.xcarchive \
  "${AUTH[@]}" archive

# Uploads straight to App Store Connect; the build number is bumped for you.
xcodebuild -exportArchive -archivePath build/Ledger.xcarchive \
  -exportOptionsPlist Config/ExportOptions.plist -exportPath build/export \
  "${AUTH[@]}"

echo "Uploaded. It shows up under TestFlight in App Store Connect once processed."
