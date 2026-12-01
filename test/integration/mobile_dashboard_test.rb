require 'test_helper'

class MobileDashboardTest < ActionDispatch::IntegrationTest
  test 'dashboard uses the web Analytics calculations and scopes completed workouts to the account' do
    travel_to Time.zone.local(2026, 12, 1, 12) do
      user = users(:system)
      user.update!(preferred_unit: 'kg')
      previous = workouts(:previous_logging)
      previous.update!(started_at: 2.hours.ago, finished_at: 1.hour.ago)

      get '/api/v1/dashboard'
      assert_response :unauthorized
      get '/api/v1/dashboard', headers: bearer(user)
      assert_response :ok
      result = response.parsed_body
      schema = JSONSchemer.openapi(YAML.safe_load_file(Rails.root.join('ios/openapi.yml'))).schema('TrainingDashboard')
      assert schema.valid?(result), schema.validate(result).first.inspect
      assert_equal 'no-store', response.headers['Cache-Control']
      assert_equal 'kg', result.fetch('unit')
      assert_equal 570, result.dig('advanced', 'muscle_volume', 'seven_days', 'chest')
      assert_equal 570, result.dig('advanced', 'density', 0, 'volume')
      assert_equal 47.5, result.dig('advanced', 'strength_curves', 0, 'ranges', '11-15')
      assert_equal [ 570, 1, 1 ], result.fetch('week_comparison').fetch('this_week').values_at('volume', 'workouts', 'sets')
      assert_equal [ previous.id ], result.fetch('recent_workouts').pluck('id')
      assert_equal 1, result.fetch('rep_ranges').find { |row| row['label'] == '11-15' }.fetch('count')

      sign_in_as user
      get analytics_path
      assert_response :ok
      assert_equal DashboardAnalyticsCalculator.new(user: user).week_comparison.deep_stringify_keys, result.fetch('week_comparison')

      get '/api/v1/dashboard', headers: bearer(users(:two))
      assert_response :ok
      assert_not_includes response.parsed_body.fetch('recent_workouts').pluck('id'), previous.id
    end
  end

  test 'switching weight units refreshes previously cached and converted analytics' do
    original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    travel_to Time.zone.local(2026, 12, 1, 12) do
      user = users(:system)
      user.update!(preferred_unit: 'kg')
      workouts(:previous_logging).update!(started_at: 2.hours.ago, finished_at: 1.hour.ago)
      headers = bearer(user)

      get '/api/v1/dashboard', headers: headers
      assert_equal 570, response.parsed_body.dig('week_comparison', 'this_week', 'volume')
      assert_equal 570, DashboardAnalyticsCalculator.new(user: user).cached('week_comparison').dig(:this_week, :volume)

      patch '/api/v1/preferences', params: { preferences: { preferred_unit: 'lbs' } }, headers: headers, as: :json
      assert_response :ok
      get '/api/v1/dashboard', headers: headers
      assert_response :ok
      assert_equal 'lbs', response.parsed_body.fetch('unit')
      assert_equal 1257, response.parsed_body.dig('week_comparison', 'this_week', 'volume')
    end
  ensure
    Rails.cache = original_cache
  end

  private

  def bearer(user)
    tokens = user.mobile_sessions.create!(expires_at: 1.day.from_now).issue
    { 'Authorization' => "Bearer #{tokens.fetch(:access_token)}" }
  end
end
