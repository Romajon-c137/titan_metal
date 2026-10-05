#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "$(uname -s)" != Darwin ]]; then
  echo "iOS requires macOS and Xcode." >&2
  exit 1
fi
for tool in flutter pod xcodebuild; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "Missing $tool. See mobile/README.md." >&2
    exit 1
  fi
done
if [[ "$(xcode-select -p)" != *Xcode.app* ]]; then
  echo "Select full Xcode: sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer" >&2
  exit 1
fi

mode="${1:-prepare}"
case "$mode" in
  prepare|run|ipa|check) ;;
  *) echo "Usage: bash scripts/ios.sh [prepare|run DEVICE_ID|ipa|check]" >&2; exit 1 ;;
esac
flutter pub get --enforce-lockfile
(cd ios && pod install)
case "$mode" in
  prepare)
    open ios/Runner.xcworkspace
    echo "Select Runner > Signing & Capabilities > Team, then connect your iPhone."
    flutter devices
    ;;
  run)
    : "${2:?Specify iPhone device ID from flutter devices}"
    flutter run --release -d "$2"
    ;;
  ipa) flutter build ipa --export-method development ;;
  check)
    flutter analyze --no-fatal-infos
    flutter test
    flutter build ios --release --no-codesign
    ;;
esac
