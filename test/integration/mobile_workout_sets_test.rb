require 'test_helper'

class MobileWorkoutSetsTest < ActionDispatch::IntegrationTest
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

  private

  def bearer(user)
    tokens = user.mobile_sessions.create!(expires_at: 1.day.from_now).issue
    { 'Authorization' => "Bearer #{tokens.fetch(:access_token)}" }
  end

  def schema(name)
    JSONSchemer.openapi(YAML.safe_load_file(Rails.root.join('ios/openapi.yml'))).schema(name)
  end
end
