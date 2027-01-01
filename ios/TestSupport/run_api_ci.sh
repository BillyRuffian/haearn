#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../.."
if [ "$#" -gt 1 ]; then
  echo "Usage: bash ios/TestSupport/run_api_ci.sh [base-ref]" >&2
  exit 1
fi
if [ "$#" -eq 1 ]; then
  base_ref="$(git rev-parse --verify --end-of-options "$1^{commit}")"
  ruby bin/check_ios_parity "$base_ref"
fi

fixture_root="$(mktemp -d)"
trap 'rm -rf -- "$fixture_root"' EXIT
export RAILS_ENV=test
export CI=true
export SKIP_CSS_BUILD=1
export DATABASE_URL="sqlite3:$fixture_root/haearn.sqlite3"
export HAEARN_TEST_STORAGE="$fixture_root/storage"

bin/rails db:prepare
bin/rails test \
  test/channels/mobile_coaching_channel_test.rb \
  test/channels/mobile_coaching_connection_test.rb \
  test/integration/mobile_api_test.rb \
  test/integration/mobile_planning_test.rb \
  test/integration/mobile_body_metrics_test.rb \
  test/integration/mobile_dashboard_test.rb \
  test/integration/mobile_workout_sets_test.rb \
  test/integration/mobile_progress_photos_test.rb \
  test/integration/mobile_equipment_photos_test.rb \
  test/integration/mobile_extended_workflows_test.rb \
  test/services/web_push_notification_service_test.rb \
  test/integration/mobile_push_test.rb \
  test/integration/ios_parity_test.rb
bundle exec rspec \
  spec/javascript/service_worker_notifications_spec.rb \
  spec/requests/equipment_photo_storage_spec.rb \
  spec/requests/exercise_library_removal_spec.rb \
  spec/requests/gym_library_removal_spec.rb \
  spec/requests/offline_workout_replay_spec.rb \
  spec/requests/template_target_weight_spec.rb \
  spec/requests/workout_cache_privacy_spec.rb \
  spec/requests/workout_ui_regressions_spec.rb \
  spec/services/apns_client_spec.rb \
  spec/services/mobile_notification_delivery_spec.rb \
  spec/jobs/analyse_workout_job_spec.rb \
  spec/jobs/ai_notification_delivery_spec.rb
node --test test/javascript/plate_loading_test.mjs test/javascript/workout_replay_test.mjs
