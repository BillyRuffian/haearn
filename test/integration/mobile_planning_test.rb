require 'test_helper'

class MobilePlanningTest < ActionDispatch::IntegrationTest
  test 'preferences save shared settings without changing identity or accepting another account gym' do
    user = users(:system)
    headers = bearer(user)
    get '/api/v1/preferences', headers: headers
    assert_response :ok
    assert schema('AccountPreferences').valid?(response.parsed_body)

    patch '/api/v1/preferences', params: { preferences: { default_gym_id: gyms(:one).id } }, as: :json, headers: headers
    assert_response :not_found
    patch '/api/v1/preferences', params: { preferences: {
      name: 'Training account', default_gym_id: gyms(:system).id, preferred_unit: 'lbs',
      default_rest_seconds: 105, weekly_summary_email: true, strength_scoring_sex: 'male',
      notify_ai_analysis_push: false
    } }, as: :json, headers: headers
    assert_response :ok
    assert_equal 'Training account', user.reload.name
    assert_equal 'system@example.com', user.email_address
    assert_equal [ 'lbs', 105, gyms(:system).id, true, 'male', false ],
      user.values_at(:preferred_unit, :default_rest_seconds, :default_gym_id, :weekly_summary_email,
        :strength_scoring_sex, :notify_ai_analysis_push)

    patch '/api/v1/preferences', params: { preferences: { default_gym_id: nil, strength_scoring_sex: nil } },
      as: :json, headers: headers
    assert_response :ok
    assert_nil user.reload.default_gym_id
    assert_nil user.strength_scoring_sex
  end

  test 'template mutations and history-preserving archive and restore are owner scoped' do
    user = users(:system)
    headers = bearer(user)
    post '/api/v1/templates', params: { template: { name: 'Native strength', pinned: true } }, headers: headers, as: :json
    assert_response :created
    template = user.workout_templates.find(response.parsed_body.fetch('id'))
    assert template.pinned?
    url = "/api/v1/templates/#{template.id}"

    post "#{url}/exercises", params: { exercise: { exercise_id: exercises(:one).id } }, headers: headers, as: :json
    assert_response :not_found
    post "#{url}/exercises", params: { exercise: { exercise_id: exercises(:system_press).id, machine_id: machines(:one).id } },
      headers: headers, as: :json
    assert_response :not_found
    assert_empty template.template_blocks

    post "#{url}/exercises", params: { exercise: { exercise_id: exercises(:system_press).id, machine_id: machines(:logging_machine).id,
      target_sets: 3, target_reps: 8, target_weight_kg: 45 } }, headers: headers, as: :json
    assert_response :created
    assert schema('TemplateDetail').valid?(response.parsed_body)
    entry = template.template_exercises.sole
    block = entry.template_block
    patch "#{url}/reorder", params: { block_ids: [ block.id ] }, headers: headers, as: :json
    assert_response :ok

    assert_difference 'WorkoutExercise.count', 1 do
      post "#{url}/start", params: {}, headers: headers, as: :json
    end
    assert_response :ok
    assert_equal workouts(:active_logging).id, response.parsed_body.fetch('workout_id')

    delete "#{url}/blocks/#{block.id}", headers: headers
    assert_response :ok
    assert_equal [ entry.id ], response.parsed_body.fetch('archived_exercises').pluck('id')
    assert WorkoutExercise.exists?(template_exercise_id: entry.id)
    patch "#{url}/exercises/#{entry.id}/restore", params: {}, headers: headers, as: :json
    assert_response :ok
    assert_nil entry.reload.removed_at
    assert_nil block.reload.removed_at

    get url, headers: bearer(users(:one))
    assert_response :not_found
  end

  test 'Today shares schedule, skipped sessions, adjustments and workout history with the web' do
    user = users(:one)
    gym = gyms(:one)
    headers = bearer(user)
    travel_to Time.zone.local(2026, 11, 23, 12) do
      template = user.workout_templates.create!(name: 'Monday training')
      block = template.template_blocks.create!(position: 1, rest_seconds: 90)
      block.template_exercises.create!(exercise: exercises(:one), target_sets: 4, target_reps: 8, target_weight_kg: 50)
      post '/api/v1/programs', params: { program: { name: 'Native cycle', weeks_count: 2 } }, headers: headers, as: :json
      assert_response :created
      program_id = response.parsed_body.fetch('id')
      program_path = "/api/v1/programs/#{program_id}"

      post "#{program_path}/sessions", params: { session: { workout_template_id: template.id, week_number: 1,
        weekday: 1, volume_percent: 100, intensity_percent: 100 } }, headers: headers, as: :json
      assert_response :created
      assert schema('TrainingProgramDetail').valid?(response.parsed_body)
      session_id = response.parsed_body.fetch('sessions').sole.fetch('id')

      post "#{program_path}/activate", params: { cycle: { starts_on: Date.current.iso8601 } }, headers: headers, as: :json
      assert_response :ok
      cycle_id = response.parsed_body.fetch('cycles').sole.fetch('id')
      get '/api/v1/today', headers: headers
      assert_response :ok
      assert schema('TodaysTraining').valid?(response.parsed_body)
      assert_equal [ 4, 50.0 ], response.parsed_body.fetch('sessions').sole.fetch('prescription').sole.values_at('target_sets', 'target_weight_kg')

      post "/api/v1/today/#{session_id}/skip", params: { execution: { skip_reason: 'fatigue' } }, headers: headers, as: :json
      assert_response :no_content
      sign_in_as user
      get today_session_path
      assert_response :ok
      assert_includes response.body, 'Skipped'
      delete "/api/v1/today/#{session_id}/restore", headers: headers
      assert_response :no_content
      get '/api/v1/today', headers: headers
      assert_equal 'scheduled', response.parsed_body.fetch('sessions').sole.fetch('status')

      execution = { gym_id: gym.id, volume_percent: 50, intensity_percent: 80, adjustment_reason: 'fatigue' }
      assert_difference 'Workout.count', 1 do
        2.times do
          post "/api/v1/today/#{session_id}/start", params: { execution: execution }, headers: headers, as: :json
          assert_response :ok
        end
      end
      workout = user.workouts.find(response.parsed_body.fetch('workout_id'))
      assert_equal [ 2, 40.0 ], workout.program_session_execution.prescription.sole.values_at('target_sets', 'target_weight_kg')
      template.update!(name: 'Renamed training')
      get "/api/v1/workouts/#{workout.id}", headers: headers
      assert_response :ok
      assert_equal 'Started from Monday training', response.parsed_body.fetch('notes')
      post "/api/v1/today/#{session_id}/skip", params: { execution: { skip_reason: 'fatigue' } }, headers: headers, as: :json
      assert_response :conflict
      patch "/api/v1/workouts/#{workout.id}/finish", params: {}, headers: headers, as: :json
      assert_response :ok
      assert_equal 'completed', workout.program_session_execution.reload.status
      patch "#{program_path}/cycles/#{cycle_id}/complete", params: {}, headers: headers, as: :json
      assert_response :ok
      assert_equal 'completed', response.parsed_body.fetch('cycles').sole.fetch('status')

      get program_path, headers: bearer(users(:two))
      assert_response :not_found
    end
  end

  test 'queued workout sets refuse changed equipment while completed retries stay idempotent' do
    user = users(:system)
    entry = workout_exercises(:active_logging)
    workout = workouts(:active_logging)
    path = "/api/v1/workouts/#{workout.id}/exercises/#{entry.id}/sets"
    id = SecureRandom.uuid
    headers = bearer(user)
    context = { exercise_id: entry.exercise_id, machine_id: entry.machine_id, unit: 'kg', weight_ratio: 1.0 }
    request = { client_request_id: id, exercise_set: { weight_value: 50, reps: 8 }, logging_context: context }
    post path, params: request, headers: headers, as: :json
    assert_response :ok
    entry.machine.update!(weight_ratio: 0.5)

    assert_no_difference 'ExerciseSet.count' do
      post path, params: request, headers: headers, as: :json
      assert_response :ok
      post path, params: request.merge(client_request_id: SecureRandom.uuid), headers: headers, as: :json
      assert_response :conflict
      assert_equal 'logging_context_changed', response.parsed_body.fetch('error')
    end
  end

  private

  def bearer(user)
    tokens = user.mobile_sessions.create!(expires_at: 1.day.from_now).issue
    { 'Authorization' => "Bearer #{tokens.fetch(:access_token)}", 'Accept' => 'application/json' }
  end

  def schema(name)
    JSONSchemer.openapi(YAML.safe_load_file(Rails.root.join('ios/openapi.yml'))).schema(name)
  end
end
