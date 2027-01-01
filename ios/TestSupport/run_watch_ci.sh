#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
fixture_root="$(mktemp -d)"
export HAEARN_IOS_FIXTURE_ROOT="$fixture_root"
export DATABASE_URL="sqlite3:$fixture_root/haearn.sqlite3"
export HAEARN_TEST_STORAGE="$fixture_root/storage"
export RAILS_ENV=test CI=true SKIP_CSS_BUILD=1
port="${HAEARN_WATCH_PORT:-39622}"
if curl --noproxy '*' --connect-timeout 1 -s "http://127.0.0.1:$port/" >/dev/null 2>&1; then
  echo "Watch fixture port is in use." >&2
  exit 1
fi
bin/rails db:prepare
bin/rails runner ios/TestSupport/seed_watch.rb
bundle exec puma -b "tcp://127.0.0.1:$port" ios/TestSupport/rails_fixture.ru > "$fixture_root/rails.log" 2>&1 &
fixture_pid=$!
trap 'kill "$fixture_pid" 2>/dev/null || true' EXIT
for attempt in {1..30}; do
  kill -0 "$fixture_pid" 2>/dev/null || exit 1
  if curl --noproxy '*' -fsS "http://127.0.0.1:$port/up" >/dev/null 2>&1; then break; fi
  if [ "$attempt" -eq 30 ]; then exit 1; fi
  sleep 1
done
device="${HAEARN_WATCH_SIMULATOR_ID:-$(xcrun simctl list devices available --json | ruby -rjson -e '
  watches = JSON.parse(STDIN.read).fetch("devices").select { |runtime,_| runtime.include?(".watchOS-") }.values.flatten
  abort "No watch simulator available" if watches.empty?
  puts (watches.find { |w| w["name"].include?("42mm") } || watches.first).fetch("udid")
')}"
xcrun simctl bootstatus "$device" -b
export TEST_RUNNER_HAEARN_FIXTURE_PORT="$port"
xcodebuild -project ios/Haearn.xcodeproj -scheme HaearnWatch -configuration Fixture \
  -destination "platform=watchOS Simulator,id=$device" -derivedDataPath "${HAEARN_WATCH_DERIVED_DATA:-$fixture_root/DerivedData}" \
  -resultBundlePath "${1:-$fixture_root/watch.xcresult}" -parallel-testing-enabled NO CODE_SIGN_IDENTITY=- test
xcrun xcresulttool get test-results tests --path "${1:-$fixture_root/watch.xcresult}" | ruby ios/TestSupport/check_results.rb watch
