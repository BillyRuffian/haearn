require 'test_helper'

class MobilePlanningTest < ActionDispatch::IntegrationTest
  test 'equipment changes keep one prescription and count working sets across equipment' do
    user = users(:one)
    gym = gyms(:one)
    template = user.workout_templates.create!(name: 'Equipment change')
    target = template.template_blocks.create!(position: 1).template_exercises
      .create!(exercise: exercises(:one), machine: machines(:one), target_sets: 3, target_reps: 8)
    program = user.training_programs.create!(name: 'Equipment program', weeks_count: 1)
    session = program.program_sessions.create!(workout_template: template, weekday: 1, week_number: 1)
    travel_to Time.zone.local(2026, 12, 14, 12) do
      program.activate!(starts_on: Date.current)
      workout = TodaysPrescription.new(user: user).start(session.id, gym_id: gym.id).workout
      entry = workout.workout_exercises.sole
      entry.exercise_sets.create!(weight_kg: 40, reps: 8)
      owner = bearer(user)
      patch "/api/v1/workouts/#{workout.id}/exercises/#{entry.id}/equipment",
        params: { machine_id: nil }, headers: owner, as: :json
      assert_response :ok
      switched = workout.workout_exercises.find(response.parsed_body.fetch('workout_exercise_id'))
      assert_equal target.id, switched.template_exercise_id
      switched.exercise_sets.create!(weight_kg: 20, reps: 10, is_warmup: true)
      sign_in_as(user)
      post workout_workout_exercise_exercise_sets_path(workout, switched), headers: { 'Accept' => 'text/vnd.turbo-stream.html' },
        params: { expected_machine_id: '', exercise_set: { weight_value: 35, reps: 8 } }
      assert_response :ok
      assert_select "turbo-stream[action='update'][target='workout_exercise_prescription_#{entry.id}'] template", text: '2/3 sets'

      get "/api/v1/workouts/#{workout.id}", headers: owner
      assert_response :ok
      entries = response.parsed_body.fetch('blocks').flat_map { |block| block.fetch('exercises') }
      assert_equal [ 2, 2 ], entries.pluck('prescription_working_set_count')
      assert_equal [ 2, 3 ], workout.program_session_execution.progress_rows.sole.values_at('actual_sets', 'target_sets')
    end
  end

  test 'program cycle history keeps closed schedules and execution details private after edits and archival' do
    user = users(:one)
    owner = bearer(user)
    foreign = bearer(users(:two))
    travel_to Time.zone.local(2026, 12, 7, 12) do
      template = user.workout_templates.create!(name: 'Saved strength template')
      exercise = template.template_blocks.create!(position: 1).template_exercises
        .create!(exercise: exercises(:one), target_sets: 4, target_reps: 8, target_weight_kg: 50)
      program = user.training_programs.create!(name: 'Original cycle', weeks_count: 2)
      first = program.program_sessions.create!(workout_template: template, name: 'Main session', weekday: 1, week_number: 1)
      skipped = program.program_sessions.create!(workout_template: template, name: 'Second session', weekday: 1, week_number: 1)
      future = program.program_sessions.create!(workout_template: template, name: 'Future session', weekday: 1, week_number: 2)
      cycle = program.activate!(starts_on: Date.current)
      day = TodaysPrescription.new(user: user)
      day.skip(skipped.id, skip_reason: 'time', skip_notes: 'Evening shift')
      workout = day.start(first.id, gym_id: gyms(:one).id, volume_percent: 50, intensity_percent: 80,
        adjustment_reason: 'fatigue', adjustment_notes: 'Reduced load').workout
      entry = workout.workout_exercises.sole
      entry.exercise_sets.create!(weight_kg: 40, reps: 8, is_warmup: nil)
      entry.exercise_sets.create!(weight_kg: 90, reps: 8, is_warmup: true)
      workout.finish!
      execution = workout.program_session_execution
      assert_equal 1, execution.reload.actual_sets
      corrected_end = 5.minutes.ago
      patch "/api/v1/workouts/#{workout.id}/times", params: {
        started_at: 45.minutes.ago.iso8601, finished_at: corrected_end.iso8601
      }, as: :json, headers: owner
      assert_response :ok
      assert_equal 'completed', execution.reload.status
      assert_equal corrected_end, execution.completed_at
      cycle.complete!
      future.update!(week_number: 1, weekday: 1, name: 'Changed schedule')
      first.update!(name: 'Renamed session')
      template.update!(name: 'Renamed template')
      exercise.update!(target_sets: 10, target_weight_kg: 90)
      program.update!(name: 'Renamed program')
      program.archive!

      path = "/api/v1/program-cycles/#{cycle.id}"
      get path
      assert_response :unauthorized
      get path, headers: foreign
      assert_response :not_found
      get '/api/v1/program-cycles', params: { program_id: program.id }, headers: foreign
      assert_response :not_found
      get '/api/v1/program-cycles', params: { program_id: program.id }, headers: owner
      assert_response :ok
      assert schema('ProgramCycleHistoryPage').valid?(response.parsed_body)
      assert_equal [ cycle.id ], response.parsed_body.fetch('cycles').pluck('id')

      get path, headers: owner
      assert_response :ok
      assert_equal 'no-store', response.headers['Cache-Control']
      result = response.parsed_body
      assert schema('ProgramCycleHistoryDetail').valid?(result), schema('ProgramCycleHistoryDetail').validate(result).first.inspect
      assert_equal [ 'Original cycle', true ], result.fetch('cycle').values_at('program_name', 'program_archived')
      assert_equal [ 3, 2, 50, 50, 1, 1 ], result.fetch('summary')
        .values_at('scheduled_count', 'due_count', 'completion_rate', 'adherence_score', 'completed_count', 'skipped_count')
      assert_equal 50, cycle.reload.completion_rate(as_of: Date.current + 30)
      main, second = result.fetch('sessions')
      assert_equal [ 'Main session', 'Saved strength template', 'completed' ], main.values_at('name', 'template_name', 'status')
      assert_equal [ workout.id, 2, 1, 640.0, 320.0, 'Reduced load' ],
        main.fetch('execution').values_at('workout_id', 'prescribed_sets', 'actual_sets', 'prescribed_volume', 'actual_volume', 'adjustment_notes')
      assert_equal [ 2, 1, 8, 40.0 ], main.dig('execution', 'exercises').sole.values_at('target_sets', 'actual_sets', 'target_reps', 'target_weight')
      assert_equal [ 'time', 'Evening shift' ], second.fetch('execution').values_at('skip_reason', 'skip_notes')

      get path, params: { week: 2 }, headers: owner
      assert_response :ok
      assert_equal [ 'Future session', 'not_reached' ], response.parsed_body.fetch('sessions').sole.values_at('name', 'status')
      get path, params: { week: 3 }, headers: owner
      assert_response :bad_request

      sign_in_as users(:two)
      get program_cycle_path(cycle)
      assert_response :not_found
      sign_in_as user
      get program_cycle_path(cycle)
      assert_response :ok
      assert_equal 'no-store', response.headers['Cache-Control']
      assert_includes response.body, 'Reduced load'
      assert_select 'a[href=?]', workout_path(workout), 'Open workout'

      user.update!(preferred_unit: 'lbs')
      get path, headers: owner
      converted = response.parsed_body
      assert_equal 'lbs', converted.fetch('unit')
      assert_equal user.display_weight(320), converted.dig('sessions', 0, 'execution', 'actual_volume')
      assert_equal user.display_weight(40), converted.dig('sessions', 0, 'execution', 'exercises').sole.fetch('target_weight')

      cycle.update_columns(closed_schedule: nil)
      get path, headers: owner
      result = response.parsed_body
      assert_nil result.dig('summary', 'completion_rate')
      assert_equal 50, result.dig('summary', 'adherence_score')
      assert_equal [ 'Main session', 'Second session' ], result.fetch('sessions').pluck('name')
    end
  end

  test 'replacing an active cycle saves its calendar before the next cycle begins' do
    user = users(:one)
    template = user.workout_templates.create!(name: 'Recurring training')
    program = user.training_programs.create!(name: 'Switch cycles', weeks_count: 2)
    planned = program.program_sessions.create!(workout_template: template, weekday: 1, week_number: 1)
    monday = Date.current.beginning_of_week
    first = program.activate!(starts_on: monday - 14)
    second = program.activate!(starts_on: monday)
    planned.update!(weekday: 2)

    assert_equal 'active', second.status
    assert_equal 'cancelled', first.reload.status
    assert_equal [ (monday - 14).iso8601 ], first.closed_schedule.fetch('sessions').pluck('scheduled_on')
    get "/api/v1/program-cycles/#{first.id}", params: { week: 1 }, headers: bearer(user)
    assert_response :ok
    assert_equal 'unlogged', response.parsed_body.fetch('sessions').sole.fetch('status')
  end

  test 'equal-date cycles paginate without accepting another account cursor' do
    user = users(:system)
    program = user.training_programs.create!(name: 'History pages', weeks_count: 1)
    monday = Date.current.beginning_of_week
    21.times { program.program_cycles.create!(user: user, starts_on: monday, status: 'completed', ended_on: monday) }
    other = users(:one)
    foreign = other.training_programs.create!(name: 'Other history', weeks_count: 1)
      .program_cycles.create!(user: other, starts_on: monday, status: 'completed', ended_on: monday)
    headers = bearer(user)

    get '/api/v1/program-cycles', params: { before_id: foreign.id }, headers: headers
    assert_response :not_found
    get '/api/v1/program-cycles', params: { program_id: program.id }, headers: headers
    assert_response :ok
    first = response.parsed_body
    assert_equal 20, first.fetch('cycles').size
    get '/api/v1/program-cycles', params: { program_id: program.id, before_id: first.fetch('next_before_id') }, headers: headers
    assert_response :ok
    last = response.parsed_body
    assert_equal 1, last.fetch('cycles').size
    assert_nil last.fetch('next_before_id')
    assert_empty first.fetch('cycles').pluck('id') & last.fetch('cycles').pluck('id')
  end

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
      exercise = exercises(:one)
      exercise.update!(form_cues: "  Control the lowering  \n\n <Hold the pause> ")
      machine = gym.machines.create!(name: 'Training Pulley', equipment_type: 'cables', display_unit: 'lbs', weight_ratio: 0.5)
      block.template_exercises.create!(exercise: exercise, machine: machine, target_sets: 4, target_reps: 8, target_weight_kg: 50)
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
      workout_data = response.parsed_body
      assert schema('WorkoutDetail').valid?(workout_data), schema('WorkoutDetail').validate(workout_data).first.inspect
      assert_equal 'Started from Monday training', workout_data.fetch('notes')
      entry = workout_data.fetch('blocks').sole.fetch('exercises').sole
      assert_equal [ 'Control the lowering', '<Hold the pause>' ], entry.fetch('form_cues')
      assert_equal 'lbs', entry.fetch('unit')
      assert_equal({ 'sets' => 2, 'reps' => 8, 'weight' => 176.37 }, entry.fetch('prescription'))

      get workout_path(workout)
      assert_response :ok
      assert_select '.workout-prescription-cue', text: /2 × 8\s+@ 176\.37 lbs\s+0\/2 sets/
      assert_select '.form-cues span', text: '<Hold the pause>'
      assert_not_includes response.body, '<Hold the pause>'

      logged_exercise = workout.workout_exercises.sole
      logged_exercise.exercise_sets.create!(weight_kg: 20, reps: 5, is_warmup: true)
      logged_exercise.exercise_sets.create!(weight_kg: 40, reps: 8, is_warmup: false)
      get workout_path(workout)
      assert_select '.workout-prescription-cue', text: /1\/2 sets/

      get "/api/v1/workouts/#{workout.id}", headers: bearer(users(:two))
      assert_response :not_found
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
