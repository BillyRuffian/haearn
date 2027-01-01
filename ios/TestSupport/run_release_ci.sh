#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

# Keep the production test independent of local development signing settings.
scratch="$(mktemp -d)"
trap 'rm -rf -- "$scratch"' EXIT
derived_data="${HAEARN_IOS_DERIVED_DATA:-$scratch/DerivedData}"
xcodebuild -quiet -project ios/Haearn.xcodeproj -scheme Haearn \
  -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$derived_data" \
  CODE_SIGNING_ALLOWED=NO HAEARN_DEVICE_ENTITLEMENTS=Haearn/Haearn.Push.entitlements \
  HAEARN_APNS_ENVIRONMENT=production build
ruby ios/TestSupport/check_release.rb "$derived_data/Build/Products/Release-iphoneos/Haearn.app"
