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
      history = result.dig('advanced', 'history_signals')
      assert_equal 12, history.fetch('weeks').length
      assert_equal 1, history.fetch('weeks').last.fetch('count')
      assert_equal 1, history.fetch('weekdays').find { |row| row['label'] == 'Tue' }.fetch('count')
      assert_equal [ { 'label' => 'System Press', 'count' => 1 } ], history.fetch('exercise_frequency')
      assert_equal [ { 'date' => '2026-12-01', 'duration' => 60, 'gym' => previous.gym.name } ], history.fetch('session_durations')
      assert_equal [ { 'muscle' => 'Chest', 'days_since' => 0 } ], history.fetch('muscle_recency')
      assert_equal [ { 'muscle' => 'Chest', 'value' => 100.0 } ], history.fetch('muscle_balance')

      sign_in_as user
      get analytics_path
      assert_response :ok
      assert_equal DashboardAnalyticsCalculator.new(user: user).week_comparison.deep_stringify_keys, result.fetch('week_comparison')

      get '/api/v1/dashboard', headers: bearer(users(:two))
      assert_response :ok
      assert_not_includes response.parsed_body.fetch('recent_workouts').pluck('id'), previous.id
      other_history = response.parsed_body.dig('advanced', 'history_signals')
      assert_not_includes other_history.fetch('exercise_frequency').pluck('label'), 'System Press'
      assert_not_includes other_history.fetch('session_durations').pluck('gym'), previous.gym.name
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

  test 'dashboard shares the monthly record count and todays saved prescription with the website' do
    travel_to Time.zone.local(2026, 12, 1, 12) do
      user = users(:system)
      gym = gyms(:system)
      exercise = user.exercises.create!(name: 'Dashboard Press', exercise_type: 'reps', has_weight: true, primary_muscle_group: 'chest')
      older = user.workouts.create!(gym: gym, started_at: 1.day.ago - 1.hour, finished_at: 1.day.ago)
      first = older.workout_blocks.create!.workout_exercises.create!(exercise: exercise)
      first.exercise_sets.create!(weight_kg: 30, reps: 5, is_warmup: false, completed_at: 1.day.ago - 10.minutes)
      first.exercise_sets.create!(weight_kg: 35, reps: 5, is_warmup: false, completed_at: 1.day.ago)
      recent = user.workouts.create!(gym: gym, started_at: 2.hours.ago, finished_at: 1.hour.ago)
      recent.workout_blocks.create!.workout_exercises.create!(exercise: exercise)
        .exercise_sets.create!(weight_kg: 40, reps: 5, is_warmup: false, completed_at: 1.hour.ago)

      template = user.workout_templates.create!(name: 'Tuesday template')
      template.template_blocks.create!(position: 1).template_exercises.create!(exercise: exercise, target_sets: 3)
      program = user.training_programs.create!(name: 'Power program', weeks_count: 2)
      session = program.program_sessions.create!(workout_template: template, name: 'Prescribed push', weekday: Date.current.cwday, week_number: 1)
      program.activate!(starts_on: Date.current.beginning_of_week)
      TodaysPrescription.new(user: user).skip(session.id, skip_reason: 'time')
      session.update!(name: 'Renamed push')
      template.template_blocks.create!(position: 2).template_exercises.create!(exercise: exercise, target_sets: 2)

      get '/api/v1/dashboard', headers: bearer(user)
      assert_response :ok
      result = response.parsed_body
      assert_equal 2, result.fetch('prs_this_month')
      assert_equal({ 'date' => '2026-12-01', 'program_name' => 'Power program', 'week' => 1, 'starts_on' => '2026-11-30',
        'status' => 'scheduled', 'sessions' => [ 'Prescribed push' ], 'exercise_count' => 1 }, result.fetch('today_session'))
      schema = JSONSchemer.openapi(YAML.safe_load_file(Rails.root.join('ios/openapi.yml'))).schema('TrainingDashboard')
      assert schema.valid?(result), schema.validate(result).first.inspect

      sign_in_as user
      get root_path
      assert_response :ok
      assert_select '.dashboard-today-copy h2', text: 'Prescribed push'
      assert_select '.dashboard-today-copy span', text: '1 prescribed exercise'
      assert_select '.card-body', text: /2\s+PRs This Month/

      get '/api/v1/dashboard', headers: bearer(users(:two))
      assert_response :ok
      assert_nil response.parsed_body.fetch('today_session')
    end
  end

  test 'full record timeline preserves record type and equipment beyond the dashboard preview' do
    travel_to Time.zone.local(2026, 12, 1, 12) do
      user = users(:system)
      user.update!(preferred_unit: 'kg')
      equipped = workout_exercises(:previous_logging)
      workout = workouts(:previous_logging)
      14.times do |index|
        equipped.exercise_sets.create!(
          weight_kg: 50 + index, reps: 12, is_warmup: false, completed_at: workout.started_at + (16 + index).minutes
        )
      end
      equipment_free = workout.workout_blocks.create!.workout_exercises.create!(exercise: equipped.exercise)
      equipment_free.exercise_sets.create!(weight_kg: 30, reps: 10, is_warmup: false, completed_at: workout.started_at + 35.minutes)
      equipment_free.exercise_sets.create!(weight_kg: 25, reps: 14, is_warmup: false, completed_at: workout.started_at + 36.minutes)

      get '/api/v1/dashboard', headers: bearer(user)
      assert_response :ok
      result = response.parsed_body
      timeline = result.fetch('personal_record_timeline')
      schema = JSONSchemer.openapi(YAML.safe_load_file(Rails.root.join('ios/openapi.yml'))).schema('TrainingDashboard')
      assert schema.valid?(result), schema.validate(result).first.inspect
      assert_equal 29, timeline.size
      assert_equal timeline.last(12).reverse.map { |record| record.except('exercise_id') }, result.fetch('records')

      equipped_records, free_records = timeline.partition { |record| record.fetch('machine_id').present? }
      assert_equal [ equipped.machine_id ], equipped_records.pluck('machine_id').uniq
      assert_equal %w[volume weight], equipped_records.pluck('type').uniq.sort
      assert_equal 1, free_records.length
      assert_equal [ equipped.exercise_id, 'volume', 350 ], free_records.sole.values_at('exercise_id', 'type', 'set_load_volume')

      get '/api/v1/dashboard', headers: bearer(users(:two))
      assert_response :ok
      assert_not_includes response.parsed_body.fetch('personal_record_timeline').pluck('exercise_id'), equipped.exercise_id

      sign_in_as user
      get analytics_path
      assert_response :ok
      chart = css_select('[data-pr-timeline-data-value]').sole
      assert_equal timeline, JSON.parse(chart['data-pr-timeline-data-value'])
    end
  end

  private

  def bearer(user)
    tokens = user.mobile_sessions.create!(expires_at: 1.day.from_now).issue
    { 'Authorization' => "Bearer #{tokens.fetch(:access_token)}" }
  end
end
