require 'test_helper'

class MobileWorkoutSetsTest < ActionDispatch::IntegrationTest
  test 'versioned edits preserve details, reject stale writes and allow a fresh historical correction' do
    exercise = workout_exercises(:active_logging)
    workout = exercise.workout
    owner = bearer(users(:system))
    url = "/api/v1/workouts/#{workout.id}/exercises/#{exercise.id}/sets"
    post url, params: { client_request_id: SecureRandom.uuid,
      exercise_set: { reps: 9, weight_value: 25, details: { rir: 0, belt: true, tempo_eccentric: 3 } } }, headers: owner, as: :json
    assert_response :ok
    set = exercise.exercise_sets.order(:id).last
    read_set = lambda do
      response.parsed_body.fetch('blocks').flat_map { |block| block.fetch('exercises') }
        .flat_map { |entry| entry.fetch('sets') }.find { |row| row.fetch('id') == set.id }
    end
    original = read_set.call.fetch('revision')
    change = lambda do |revision, reps|
      patch "#{url}/#{set.id}", params: { expected_revision: revision, exercise_set: { reps: reps } }, headers: owner, as: :json
    end
    change.call(original, 10)
    assert_response :ok
    current = read_set.call.fetch('revision')
    assert_not_equal original, current
    assert_equal 0, set.reload.rir
    assert set.belt?
    assert_equal 3, set.tempo_eccentric
    change.call(original, 7)
    assert_response :conflict
    assert_equal 'set_changed', response.parsed_body.fetch('error')
    assert_equal 10, set.reload.reps
    workout.finish!
    change.call(current, 8)
    assert_response :conflict
    assert_equal 10, set.reload.reps
    get "/api/v1/workouts/#{workout.id}", headers: owner
    change.call(read_set.call.fetch('revision'), 11)
    assert_response :ok
    assert_equal 11, set.reload.reps
  end

  test 'advanced set fields round trip through create, edit, duplicate and delete' do
    owner = bearer(users(:system))
    exercise = workout_exercises(:active_logging)
    url = "/api/v1/workouts/#{exercise.workout.id}/exercises/#{exercise.id}/sets"
    details = {
      rpe: 8.5, rir: 1, set_type: 'rest_pause', is_amrap: true, belt: true, knee_sleeves: true, wrist_wraps: true,
      straps: true, tempo_eccentric: 3, tempo_pause_bottom: 1, tempo_concentric: 2, tempo_pause_top: 0,
      is_failed: true, spotter_assisted: true, pain_flag: true, is_bfr: true, partial_reps: 2,
      pain_note: 'Elbow discomfort', band_tension_kg: 2.5, chain_weight_kg: 5
    }
    request_id = SecureRandom.uuid
    request = { client_request_id: request_id, exercise_set: { weight_value: 60, reps: 8, details: details } }

    assert_difference 'ExerciseSet.count', 1 do
      2.times do
        post url, params: request, headers: owner, as: :json
        assert_response :ok
      end
    end
    persisted = exercise.exercise_sets.find_by!(client_request_id: request_id)
    payload = response.parsed_body.fetch('blocks').flat_map { |block| block.fetch('exercises') }
      .find { |entry| entry.fetch('id') == exercise.id }.fetch('sets').find { |set| set.fetch('id') == persisted.id }
    assert_equal details.stringify_keys, payload.fetch('details')
    assert schema('WorkoutDetail').valid?(response.parsed_body)

    stale_context = { exercise_id: exercise.exercise_id, machine_id: exercise.machine_id, unit: 'kg', weight_ratio: 0.5 }
    patch "#{url}/#{persisted.id}", params: { exercise_set: { reps: 12 }, logging_context: stale_context }, headers: owner, as: :json
    assert_response :conflict
    assert_equal 8, persisted.reload.reps

    patch "#{url}/#{persisted.id}", params: { exercise_set: { reps: 10 } }, headers: owner, as: :json
    assert_response :ok
    assert_equal 8.5, persisted.reload.rpe
    patch "#{url}/#{persisted.id}", params: { exercise_set: { details: { set_type: 'normal' } } }, headers: owner, as: :json
    assert_response :ok
    assert_nil persisted.reload.rpe
    assert_nil persisted.pain_note
    assert_not persisted.belt?

    duplicate_id = SecureRandom.uuid
    post "#{url}/#{persisted.id}/duplicate", params: { client_request_id: duplicate_id }, headers: owner, as: :json
    assert_response :ok
    duplicate = exercise.exercise_sets.find_by!(client_request_id: duplicate_id)
    assert_equal persisted.reps, duplicate.reps
    delete "#{url}/#{duplicate.id}", headers: owner
    assert_response :ok
    assert_not ExerciseSet.exists?(duplicate.id)
  end

  test 'exercise context is owner scoped and reports exact equipment history and setup' do
    exercise = workout_exercises(:active_logging)
    path = "/api/v1/workouts/#{exercise.workout.id}/exercises/#{exercise.id}/context"
    get path, headers: bearer(users(:one))
    assert_response :not_found
    exercise.machine.update!(seat_setting: '4')
    get path, headers: bearer(users(:system))
    assert_response :ok
    result = response.parsed_body
    assert schema('ExerciseSessionContext').valid?(result), schema('ExerciseSessionContext').validate(result).first.inspect
    assert_equal [ exercise_sets(:previous_logging_first_set).id, exercise_sets(:previous_logging_second_set).id ],
      result.fetch('previous_sets').pluck('id')
    assert result.fetch('previous_sets').last.dig('details', 'belt')
    assert result.fetch('previous_sets').last.dig('details', 'pain_flag')
    assert_operator result.fetch('estimated_max'), :>, 0
    get "/api/v1/workouts/#{exercise.workout.id}", headers: bearer(users(:system))
    assert_response :ok
    entry = response.parsed_body.fetch('blocks').flat_map { |block| block.fetch('exercises') }
      .find { |row| row.fetch('id') == exercise.id }
    assert_equal 'Seat 4', entry.fetch('equipment_setup')
  end

  test 'warmup batches use the exercise equipment conversion and are safe to retry' do
    exercise = workout_exercises(:active_logging)
    path = "/api/v1/workouts/#{exercise.workout.id}/exercises/#{exercise.id}/warmups"
    headers = bearer(users(:system))
    exercise.machine.update!(weight_ratio: 0.5)
    request = { working_weight: 100, client_request_id: SecureRandom.uuid }
    assert_difference 'ExerciseSet.count', 4 do
      2.times do
        post path, params: request, headers: headers, as: :json
        assert_response :ok
      end
    end
    weights = exercise.exercise_sets.where(is_warmup: true).ordered.pluck(:weight_kg)
    assert_equal [ 0, 25, 35, 42.5 ], weights
  end

  test 'time and distance sets retain their metric and load independently' do
    user = users(:system)
    workout = workouts(:active_logging)
    headers = bearer(user)
    { 'time' => { duration_seconds: 37 }, 'distance' => { distance_meters: 112.5 } }.each do |type, metric|
      exercise = user.exercises.create!(name: "Native #{type} test", exercise_type: type, has_weight: true, primary_muscle_group: 'chest')
      entry = WorkoutExerciseAppender.call(workout: workout, exercise: exercise, machine: nil, block: nil)
      set_path = "/api/v1/workouts/#{workout.id}/exercises/#{entry.id}/sets"
      input = { exercise_set: metric.merge(weight_value: 15), client_request_id: SecureRandom.uuid }
      post set_path, params: input, headers: headers, as: :json
      assert_response :ok
      set = entry.exercise_sets.find_by!(client_request_id: input.fetch(:client_request_id))
      assert_equal metric.values.first, set.public_send(metric.keys.first)
      assert_equal 15, set.weight_kg
    end
  end

  test 'removing a workout exercise cascades to its sets and preserves the other superset entries' do
    owner = bearer(users(:system))
    entry = workout_exercises(:active_logging)
    workout = entry.workout
    block = entry.workout_block
    sibling = block.workout_exercises.create!(exercise: entry.exercise)
    url = "/api/v1/workouts/#{workout.id}/exercises/#{entry.id}"

    delete url, headers: bearer(users(:one))
    assert_response :not_found
    assert ExerciseSet.exists?(exercise_sets(:active_logging_first_set).id)

    assert_difference 'ExerciseSet.count', -1 do
      delete url, headers: owner
      assert_response :ok
    end
    assert_equal [ sibling.id ], block.workout_exercises.reload.ids
    assert_equal [ sibling.id ], response.parsed_body.fetch('blocks').flat_map { |row| row.fetch('exercises').pluck('id') }

    delete "/api/v1/workouts/#{workout.id}/exercises/#{sibling.id}", headers: owner
    assert_response :ok
    assert_not WorkoutBlock.exists?(block.id)
  end

  test 'a completed workout cannot have a whole exercise removed through the active workout API' do
    entry = workout_exercises(:previous_logging)
    delete "/api/v1/workouts/#{entry.workout.id}/exercises/#{entry.id}", headers: bearer(users(:system))
    assert_response :conflict
    assert WorkoutExercise.exists?(entry.id)
  end

  test 'replacement preserves logged sets and session notes while adopting the exact new setup' do
    user = users(:system)
    owner = bearer(user)
    entry = workout_exercises(:active_logging)
    original_context = { exercise_id: entry.exercise_id, machine_id: entry.machine_id, unit: 'kg', weight_ratio: 1 }
    previous = workout_exercises(:previous_logging)
    replacement = user.exercises.create!(name: 'Replacement press', exercise_type: 'reps', primary_muscle_group: 'chest')
    previous.update!(exercise: replacement, machine: nil, persistent_notes: 'Use a narrower grip')
    entry.update!(session_notes: 'Right side fatigued', persistent_notes: 'Old setup')
    original_block = entry.workout_block_id
    original_position = entry.position
    saved_set = exercise_sets(:active_logging_first_set)
    url = "/api/v1/workouts/#{entry.workout.id}/exercises/#{entry.id}"

    patch "#{url}/replace", params: { exercise_id: replacement.id }, headers: bearer(users(:one)), as: :json
    assert_response :not_found
    patch "#{url}/replace", params: { exercise_id: replacement.id, machine_id: machines(:one).id }, headers: owner, as: :json
    assert_response :not_found
    patch "#{url}/replace", params: { exercise_id: exercises(:one).id }, headers: owner, as: :json
    assert_response :not_found
    assert_equal original_context[:exercise_id], entry.reload.exercise_id

    patch "#{url}/replace", params: { exercise_id: replacement.id }, headers: owner, as: :json
    assert_response :ok
    result = response.parsed_body
    assert schema('WorkoutDetail').valid?(result)
    assert result.fetch('supports_exercise_editing')
    assert_equal [ replacement.id, nil, original_block, original_position, 'Right side fatigued', 'Use a narrower grip' ],
      entry.reload.values_at(:exercise_id, :machine_id, :workout_block_id, :position, :session_notes, :persistent_notes)
    assert_equal saved_set.id, entry.exercise_sets.sole.id

    post "#{url}/sets", params: { exercise_set: { reps: 11 }, client_request_id: SecureRandom.uuid,
      logging_context: original_context }, headers: owner, as: :json
    assert_response :conflict
    assert_equal [ saved_set.id ], entry.exercise_sets.reload.ids

    completed_url = "/api/v1/workouts/#{previous.workout.id}/exercises/#{previous.id}/replace"
    patch completed_url, params: { exercise_id: entry.exercise_id }, headers: owner, as: :json
    assert_response :conflict
  end

  test 'changing equipment preserves set attribution and returns the entry for future sets' do
    entry = workout_exercises(:active_logging)
    workout = entry.workout
    original_machine_id = entry.machine_id
    original_set = entry.exercise_sets.sole
    machine = workout.gym.machines.create!(name: 'Alternate cable', equipment_type: 'cables', display_unit: 'lbs')
    retired = workout.gym.machines.create!(name: 'Old cable', equipment_type: 'cables', retired_at: Time.current)
    owner = bearer(workout.user)
    url = "/api/v1/workouts/#{workout.id}/exercises/#{entry.id}/equipment"

    patch url, params: { machine_id: machine.id }, headers: bearer(users(:one)), as: :json
    assert_response :not_found
    patch url, params: { machine_id: machines(:one).id }, headers: owner, as: :json
    assert_response :not_found
    patch url, params: { machine_id: retired.id }, headers: owner, as: :json
    assert_response :not_found
    patch url, params: {}, headers: owner, as: :json
    assert_response :bad_request

    selected_ids = []
    assert_difference 'WorkoutExercise.count', 1 do
      2.times do
        patch url, params: { machine_id: machine.id }, headers: owner, as: :json
        assert_response :ok
        payload = response.parsed_body
        assert schema('WorkoutDetail').valid?(payload.fetch('workout'))
        assert payload.dig('workout', 'supports_equipment_change')
        selected_ids << payload.fetch('workout_exercise_id')
      end
    end
    switched = workout.workout_exercises.find(selected_ids.uniq.sole)
    assert_equal [ entry.exercise_id, machine.id ], switched.values_at(:exercise_id, :machine_id)
    assert_empty switched.exercise_sets
    assert_equal original_machine_id, entry.reload.machine_id
    assert_equal original_set.id, entry.exercise_sets.sole.id

    switched_url = "/api/v1/workouts/#{workout.id}/exercises/#{switched.id}/equipment"
    assert_no_difference 'WorkoutExercise.count' do
      patch switched_url, params: { machine_id: nil }, headers: owner, as: :json
      assert_response :ok
      assert_equal switched.id, response.parsed_body.fetch('workout_exercise_id')
    end
    assert_nil switched.reload.machine_id
    stale_context = { exercise_id: switched.exercise_id, machine_id: machine.id, unit: 'lbs', weight_ratio: 1 }
    post "/api/v1/workouts/#{workout.id}/exercises/#{switched.id}/sets",
      params: { client_request_id: SecureRandom.uuid, exercise_set: { reps: 8 }, logging_context: stale_context },
      headers: owner, as: :json
    assert_response :conflict
    assert_empty switched.exercise_sets.reload

    workout.update!(finished_at: Time.current)
    patch url, params: { machine_id: machine.id }, headers: owner, as: :json
    assert_response :conflict
  end

  test 'moving preserves logged sets and cleans up empty blocks without touching other workouts' do
    user = users(:system)
    user.update!(default_rest_seconds: 150)
    owner = bearer(user)
    entry = workout_exercises(:active_logging)
    workout = entry.workout
    initial_block = entry.workout_block
    target = workout.workout_blocks.create!(rest_seconds: 60)
    sibling = target.workout_exercises.create!(exercise: entry.exercise, position: 4)
    foreign_block = workout_exercises(:previous_logging).workout_block
    set_id = entry.exercise_sets.sole.id
    url = "/api/v1/workouts/#{workout.id}/exercises/#{entry.id}/block"

    patch url, params: { target_block_id: foreign_block.id }, headers: owner, as: :json
    assert_response :not_found
    patch url, params: { unknown: nil }, headers: owner, as: :json
    assert_response :bad_request
    assert_equal initial_block.id, entry.reload.workout_block_id

    patch url, params: { target_block_id: target.id }, headers: owner, as: :json
    assert_response :ok
    assert_equal [ sibling.id, entry.id ], target.workout_exercises.reload.ids
    assert_equal 5, entry.reload.position
    assert_not WorkoutBlock.exists?(initial_block.id)

    patch url, params: { target_block_id: nil }, headers: owner, as: :json
    assert_response :ok
    solo = entry.reload.workout_block
    assert_equal 150, solo.rest_seconds
    assert_equal [ sibling.id ], target.workout_exercises.reload.ids
    assert_equal [ set_id ], entry.exercise_sets.reload.ids

    assert_no_difference 'WorkoutBlock.count' do
      patch url, params: { target_block_id: nil }, headers: owner, as: :json
      assert_response :ok
    end
    assert_equal solo.id, entry.reload.workout_block_id
  end

  test 'exercise variations share website choices and can be cleared without changing sets' do
    user = users(:system)
    owner = bearer(user)
    entry = workout_exercises(:active_logging)
    saved_set = entry.exercise_sets.sole
    path = "/api/v1/workouts/#{entry.workout.id}/exercises/#{entry.id}/variations"
    settings = { grip_width: 'wide', stance: 'sumo', incline_angle: -15, bar_type: 'trap_bar' }

    patch path, params: { workout_exercise: settings }, headers: bearer(users(:two)), as: :json
    assert_response :not_found
    patch path, params: { workout_exercise: settings.merge(incline_angle: -100) }, headers: owner, as: :json
    assert_response :unprocessable_entity
    patch path, params: { workout_exercise: settings }, headers: owner, as: :json
    assert_response :ok
    result = response.parsed_body
    assert schema('WorkoutDetail').valid?(result)
    assert_equal WorkoutExercise::BAR_TYPES, result.dig('variation_options', 'bar_types').pluck('id')
    assert_equal [ -90, 90 ], result.fetch('variation_options').values_at('min_angle', 'max_angle')
    assert_equal settings.stringify_keys, result.dig('blocks', 0, 'exercises', 0, 'variations')
    assert_equal 'Wide Grip · Sumo · -15° · Trap Bar', result.dig('blocks', 0, 'exercises', 0, 'variation_summary')

    sign_in_as user
    get workout_path(entry.workout)
    assert_response :ok
    assert_includes response.body, entry.reload.variation_summary

    patch path, params: { workout_exercise: settings.transform_values { nil } }, headers: owner, as: :json
    assert_response :ok
    assert_not entry.reload.has_variations?
    assert_equal saved_set.id, entry.exercise_sets.sole.id
    assert_nil response.parsed_body.dig('blocks', 0, 'exercises', 0, 'variation_summary')
  end

  test 'mismatched equipment blocks workout reads and writes before either client saves changes' do
    entry = workout_exercises(:active_logging)
    workout = entry.workout
    owner = bearer(workout.user)
    sign_in_as workout.user
    path = "/api/v1/workouts/#{workout.id}/exercises/#{entry.id}"
    entry.update_column(:machine_id, machines(:two).id)

    get "#{path}/context", headers: owner
    assert_response :not_found
    assert_no_difference 'ExerciseSet.count' do
      post "#{path}/sets", params: { client_request_id: SecureRandom.uuid, exercise_set: { reps: 7 } }, headers: owner, as: :json
      assert_response :not_found
      post workout_workout_exercise_exercise_sets_path(workout, entry), params: { exercise_set: { reps: 7 } }
      assert_response :not_found
    end
    patch "/api/v1/workouts/#{workout.id}/finish", params: {}, headers: owner, as: :json
    assert_response :not_found
    assert_nil workout.reload.finished_at
    get workout_path(workout)
    assert_response :not_found
  end

  test 'workout lookup permits global exercises and owned equipment across gyms but rejects foreign references' do
    entry = workout_exercises(:active_logging)
    workout = entry.workout
    owner = bearer(workout.user)
    path = "/api/v1/workouts/#{workout.id}"
    workout.update!(gym: workout.user.gyms.create!(name: 'Other training site'))
    entry.update_column(:exercise_id, exercises(:bench_press).id)
    get path, headers: owner
    assert_response :ok
    entry.update_column(:exercise_id, exercises(:two).id)
    get path, headers: owner
    assert_response :not_found
    get '/api/v1/workouts', headers: owner
    assert_response :ok
    assert_not_includes response.parsed_body.fetch('workouts').pluck('id'), workout.id
    assert_nil response.parsed_body['active_id']
    assert_no_difference 'Workout.count' do
      post '/api/v1/workouts', params: { gym_id: workout.gym_id }, headers: owner, as: :json
      assert_response :not_found
      post "/api/v1/workouts/#{workouts(:previous_logging).id}/repeat", params: {}, headers: owner, as: :json
      assert_response :not_found
    end

    entry.update_column(:exercise_id, exercises(:system_press).id)
    workout.update_column(:gym_id, gyms(:two).id)
    get "#{path}/equipment", headers: owner
    assert_response :not_found
    get path, headers: owner
    assert_response :not_found
  end

  test 'a mismatched completed workout cannot be shared, reviewed or copied to a template' do
    entry = workout_exercises(:previous_logging)
    workout = entry.workout
    owner = bearer(workout.user)
    sign_in_as workout.user
    entry.update_column(:machine_id, machines(:two).id)
    path = "/api/v1/workouts/#{workout.id}"
    get "#{path}/share_text", headers: owner
    assert_response :not_found
    get "#{path}/coaching", headers: owner
    assert_response :not_found
    get workout_workout_analyses_path(workout)
    assert_response :not_found
    assert_no_difference 'WorkoutTemplate.count' do
      post "#{path}/save_template", params: { template: { name: 'Invalid source' } }, headers: owner, as: :json
      assert_response :not_found
    end
  end

  private

  def bearer(user)
    tokens = user.mobile_sessions.create!(expires_at: 1.day.from_now).issue
    { 'Authorization' => "Bearer #{tokens.fetch(:access_token)}" }
  end

  def schema(name)
    JSONSchemer.openapi(YAML.safe_load_file(Rails.root.join('ios/openapi.yml'))).schema(name)
  end
end
