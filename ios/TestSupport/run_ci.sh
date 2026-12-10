#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../.."
fixture_root="$(mktemp -d)"
export HAEARN_IOS_FIXTURE_ROOT="$fixture_root"
export DATABASE_URL="sqlite3:$fixture_root/haearn.sqlite3"
export HAEARN_TEST_STORAGE="$fixture_root/storage"
export RAILS_ENV=test
export CI=true
report="${1:-$fixture_root/ios-tests.xcresult}"
derived_data="${HAEARN_IOS_DERIVED_DATA:-$fixture_root/DerivedData}"
port="${HAEARN_FIXTURE_PORT:-38471}"
if curl --noproxy '*' --connect-timeout 1 -s "http://127.0.0.1:$port/" >/dev/null 2>&1; then
  echo "Port $port already has a server. Set HAEARN_FIXTURE_PORT to a free port." >&2
  exit 1
fi

bin/rails db:prepare db:fixtures:load
bin/rails runner ios/TestSupport/seed_photo_fixtures.rb
bin/rails runner ios/TestSupport/seed_cycle_history.rb
bin/rails runner ios/TestSupport/seed_offline_workout.rb
bin/rails runner ios/TestSupport/seed_record_timeline.rb
bin/rails runner ios/TestSupport/seed_workout_editing.rb
bin/rails runner ios/TestSupport/seed_live_coaching.rb
bundle exec puma -b "tcp://127.0.0.1:$port" ios/TestSupport/rails_fixture.ru > "$fixture_root/rails.log" 2>&1 &
fixture_pid=$!
trap 'kill "$fixture_pid" 2>/dev/null || true' EXIT
for attempt in {1..30}; do
  kill -0 "$fixture_pid" 2>/dev/null || { cat "$fixture_root/rails.log"; exit 1; }
  if curl --noproxy '*' -fsS "http://127.0.0.1:$port/up" >/dev/null 2>&1; then
    break
  fi
  if [ "$attempt" -eq 30 ]; then
    cat "$fixture_root/rails.log"
    exit 1
  fi
  sleep 1
done

device="${HAEARN_SIMULATOR_ID:-$(xcrun simctl list devices available --json | ruby -rjson -e '
  runtimes = JSON.parse(STDIN.read).fetch("devices").select { |runtime, _| runtime.include?(".iOS-") }
  candidates = runtimes.sort_by { |runtime, _| runtime.split(".iOS-").last.split("-").map(&:to_i) }.reverse
  device = candidates.flat_map(&:last).find { |candidate| candidate.fetch("name").start_with?("iPhone") }
  abort "No available iPhone simulator" unless device
  puts device.fetch("udid")
')}"
xcrun simctl bootstatus "$device" -b
export TEST_RUNNER_HAEARN_FIXTURE_PORT="$port"
export TEST_RUNNER_HAEARN_LIVE_COACHING="$(cat "$fixture_root/coaching.json")"
export TEST_RUNNER_HAEARN_OFFLINE_WORKOUT="$(cat "$fixture_root/offline-workout.json")"
rm "$fixture_root/offline-workout.json"
xcodebuild -project ios/Haearn.xcodeproj -scheme Haearn \
  -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$derived_data" \
  -resultBundlePath "$report" -parallel-testing-enabled NO CODE_SIGN_IDENTITY=- test
xcrun xcresulttool get test-results tests --path "$report" | ruby ios/TestSupport/check_results.rb
