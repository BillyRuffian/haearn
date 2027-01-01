require 'test_helper'

class MobileExtendedWorkflowsTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  test 'exercise library search shares literal search and visibility rules with the web' do
    user = users(:system)
    headers = bearer(user)
    attributes = { exercise_type: 'time', primary_muscle_group: 'core', has_weight: false }
    global = Exercise.create!(attributes.merge(name: 'Library test 100% Global'))
    own = user.exercises.create!(attributes.merge(name: 'Library test 100% Personal'))
    users(:two).exercises.create!(attributes.merge(name: 'Library test 100% Private'))
    Exercise.create!(attributes.merge(name: 'Library test 100X Wildcard'))
    user.exercises.create!(attributes.merge(name: 'Library test 100% Weighted', has_weight: true))
    user.exercises.create!(attributes.merge(name: 'Library test 100% Reps', exercise_type: 'reps'))

    path = '/api/v1/library/exercises/search'
    get path
    assert_response :unauthorized

    filters = { q: 'Library test 100%', type: 'time', weighted: 'false' }
    get path, params: filters, headers: headers
    assert_response :ok
    assert_equal 'no-store', response.headers['Cache-Control']
    assert_equal [ global.id, own.id ], response.parsed_body.fetch('exercises').pluck('id')
    assert_nil response.parsed_body.fetch('next_after_id')
    schema = JSONSchemer.openapi(YAML.safe_load_file(Rails.root.join('ios/openapi.yml'))).schema('MobileExerciseSearch')
    assert schema.valid?(response.parsed_body)

    { 'global' => global.id, 'mine' => own.id }.each do |source, id|
      get path, params: filters.merge(source: source), headers: headers
      assert_response :ok
      assert_equal [ id ], response.parsed_body.fetch('exercises').pluck('id')
    end
    get path, params: { weighted: [ 'false' ] }, headers: headers
    assert_response :bad_request

    sign_in_as(user)
    get exercises_path, params: filters
    assert_response :ok
    assert_includes response.body, 'Library test 100% Global'
    assert_includes response.body, 'Library test 100% Personal'
    %w[Private Wildcard Weighted Reps].each do |suffix|
      refute_match(/Library test 100[%X] #{suffix}/, response.body)
    end
  end

  test 'exercise library paging is stable at equal names and scopes cursors to the same filters' do
    user = users(:system)
    headers = bearer(user)
    path = '/api/v1/library/exercises/search'
    attributes = { name: 'Library paging duplicate', exercise_type: 'time', primary_muscle_group: 'core', has_weight: false }
    matches = Array.new(53) { user.exercises.create!(attributes) }.map(&:id)
    private_cursor = users(:two).exercises.create!(attributes)
    wrong_source = Exercise.create!(attributes)

    params = { source: 'mine', q: 'Library paging duplicate' }
    get path, params: params, headers: headers
    assert_response :ok
    page = response.parsed_body
    assert_equal matches.first(50), page.fetch('exercises').pluck('id')
    assert_equal matches[49], page.fetch('next_after_id')

    get path, params: params.merge(after_id: page.fetch('next_after_id')), headers: headers
    assert_response :ok
    assert_equal matches.last(3), response.parsed_body.fetch('exercises').pluck('id')
    assert_nil response.parsed_body.fetch('next_after_id')

    [ private_cursor.id, wrong_source.id ].each do |after_id|
      get path, params: params.merge(after_id: after_id), headers: headers
      assert_response :not_found
    end
    get path, params: params.merge(after_id: '%'), headers: headers
    assert_response :bad_request

    get '/api/v1/library/exercises', params: { q: 'Library paging duplicate', owned: 'true' }, headers: headers
    assert_response :ok
    assert_equal matches, response.parsed_body.pluck('id')
  end

  test 'exercise history shares records, units and equipment scopes without leaking other accounts' do
    user = users(:system)
    exercise = exercises(:system_press)
    machine = machines(:logging_machine)
    machine.update!(retired_at: Time.current, display_unit: 'lbs', weight_ratio: 0.5)
    previous = workouts(:previous_logging)
    earlier = user.workouts.create!(gym: previous.gym, started_at: previous.started_at - 1.day, finished_at: previous.finished_at - 1.day)
    no_machine = earlier.workout_blocks.create!.workout_exercises.create!(exercise: exercise, session_notes: 'Bench setup')
    set = no_machine.exercise_sets.create!(weight_kg: 35, reps: 8, rir: 0, completed_at: earlier.started_at + 1.minute)
    warmup_only = previous.workout_blocks.create!.workout_exercises.create!(exercise: exercise)
    warmup_only.exercise_sets.create!(weight_kg: 90, reps: 15, is_warmup: true)
    setless = previous.workout_blocks.create!.workout_exercises.create!(exercise: exercise)

    path = "/api/v1/library/exercises/#{exercise.id}/history"
    headers = bearer(user)
    get path
    assert_response :unauthorized
    get path, headers: bearer(users(:two))
    assert_response :not_found
    get path, params: { equipment: machines(:two).id }, headers: headers
    assert_response :not_found
    get path, params: { equipment: [ 'all' ] }, headers: headers
    assert_response :bad_request

    get path, headers: headers
    assert_response :ok
    assert_equal 'no-store', response.headers['Cache-Control']
    result = response.parsed_body
    schema = JSONSchemer.openapi(YAML.safe_load_file(Rails.root.join('ios/openapi.yml'))).schema('MobileExerciseHistory')
    assert schema.valid?(result), schema.validate(result).first.inspect
    assert_equal [ workout_exercises(:active_logging).id, workout_exercises(:previous_logging).id, warmup_only.id, no_machine.id ],
      result.fetch('sessions').pluck('id')
    assert_equal [ 4, 3, 1232.5 ], result.fetch('summary').values_at('session_count', 'working_sets', 'total_volume')
    assert_equal [ 'all', machine.id.to_s, 'none' ], result.dig('summary', 'equipment_options').pluck('id')
    assert_equal 47.5, result.dig('summary', 'records').find { |record| record.fetch('id') == 'heaviest_set' }.fetch('value')
    assert_equal [ 35.0, 47.5, 42.5 ], result.dig('summary', 'trend').pluck('weight')
    assert_equal [ machine.display_unit, WeightConverter.kg_to_machine(47.5, machine) ],
      [ result.dig('sessions', 1, 'unit'), result.dig('sessions', 1, 'sets', 0, 'weight') ]
    assert_empty result.dig('sessions', 2, 'sets')

    get path, params: { equipment: 'none' }, headers: headers
    assert_response :ok
    result = response.parsed_body
    assert_equal [ warmup_only.id, no_machine.id ], result.fetch('sessions').pluck('id')
    assert_equal [ set.id, 35.0, 8 ], result.dig('sessions', 1, 'sets', 0).values_at('id', 'weight', 'reps')
    assert_equal 0, result.dig('sessions', 1, 'sets', 0, 'details', 'rir')
    assert_equal 'Bench setup', result.dig('sessions', 1, 'notes')
    assert_equal 35.0, result.dig('summary', 'records').find { |record| record.fetch('id') == 'heaviest_set' }.fetch('value')

    get path, params: { before_id: setless.id }, headers: headers
    assert_response :not_found
    get path, params: { before_id: workout_exercises(:active_logging).id, equipment: 'none' }, headers: headers
    assert_response :not_found

    shared = exercises(:bench_press)
    own = earlier.workout_blocks.create!.workout_exercises.create!(exercise: shared)
    foreign = workouts(:one).workout_blocks.create!.workout_exercises.create!(exercise: shared)
    own.exercise_sets.create!(weight_kg: 25, reps: 5)
    foreign.exercise_sets.create!(weight_kg: 100, reps: 5)
    shared_path = "/api/v1/library/exercises/#{shared.id}/history"
    get shared_path, headers: headers
    assert_response :ok
    assert_equal [ own.id ], response.parsed_body.fetch('sessions').pluck('id')
    get shared_path, params: { before_id: foreign.id }, headers: headers
    assert_response :not_found
  end

  test 'exercise history pages consistently across entries with the same workout timestamp and block' do
    workout = workouts(:previous_logging)
    block = workout.workout_blocks.first
    exercise = exercises(:system_press)
    26.times do
      entry = block.workout_exercises.create!(exercise: exercise)
      entry.exercise_sets.create!(weight_kg: 40, reps: 8)
    end
    path = "/api/v1/library/exercises/#{exercise.id}/history"
    headers = bearer(workout.user)

    get path, params: { equipment: 'none' }, headers: headers
    assert_response :ok
    first = response.parsed_body
    assert_equal 25, first.fetch('sessions').size
    get path, params: { equipment: 'none', before_id: first.fetch('next_before_id') }, headers: headers
    assert_response :ok
    second = response.parsed_body
    assert_equal 1, second.fetch('sessions').size
    assert_nil second.fetch('summary')
    assert_nil second.fetch('next_before_id')
    assert_empty first.fetch('sessions').pluck('id') & second.fetch('sessions').pluck('id')
  end

  test 'calendar groups the owners workouts and set volume by the requested local date' do
    user = users(:system)
    user.update!(preferred_unit: 'lbs')
    active = workouts(:active_logging)
    completed = workouts(:previous_logging)
    active.update!(started_at: '2026-03-08T05:00:00Z')
    completed.update!(started_at: '2026-03-08T04:59:59Z', finished_at: '2026-03-08T05:20:00Z')
    workouts(:two).update!(started_at: active.started_at, finished_at: active.started_at + 45.minutes)
    user.workouts.create!(gym: active.gym, started_at: '2026-04-01T12:00:00Z', finished_at: '2026-04-01T13:00:00Z')
    headers = bearer(user)
    zone = 'America/New_York'
    path = '/api/v1/workout-calendar'
    get path, params: { month: '2026-03', zone: zone }
    assert_response :unauthorized

    get path, params: { month: '2026-03', zone: zone }, headers: headers
    assert_response :ok
    assert_equal 'no-store', response.headers['Cache-Control']
    data = response.parsed_body
    schema = JSONSchemer.openapi(YAML.safe_load_file(Rails.root.join('ios/openapi.yml'))).schema('WorkoutCalendarMonth')
    assert schema.valid?(data)
    assert_equal [ '2026-03', '2026-02', '2026-04', 'lbs', 2, 2 ], data.values_at('month', 'previous_month', 'next_month', 'unit', 'workout_count', 'training_days')
    assert_in_delta user.display_weight(completed.total_volume_kg + active.total_volume_kg), data.fetch('volume')
    days = data.fetch('days').index_by { |day| day.fetch('date') }
    assert_equal [ '2026-02-23', '2026-04-05' ], [ days.keys.first, days.keys.last ]
    assert_equal [ 1, 0, 2 ], days.fetch('2026-03-07').values_at('workout_count', 'active_count', 'set_count')
    assert_equal [ 1, 1, 1 ], days.fetch('2026-03-08').values_at('workout_count', 'active_count', 'set_count')
    assert_equal 1, days.fetch('2026-04-01').fetch('workout_count')
    assert_in_delta user.display_weight(active.total_volume_kg), days.fetch('2026-03-08').fetch('volume')

    sign_in_as user
    Time.use_zone(zone) do
      get calendar_workouts_path(month: '2026-03')
      assert_response :ok
      assert_select '.calendar-month-meta', text: /2 workouts.*2 training days/m
      march_day = workouts_path(from: '2026-03-08', to: '2026-03-08')
      assert_select 'a.calendar-day-link[href=?]', march_day do |links|
        assert_equal '1', links.first.parent.at_css('.calendar-day-count').text
        assert_equal '1', links.first.parent.at_css('.calendar-day-sets .calendar-metric-number').text
      end
    end

    filters = { day: '2026-03-08', zone: zone }
    get '/api/v1/workout-history', params: filters, headers: headers
    assert_empty response.parsed_body.fetch('workouts')
    get '/api/v1/workout-history', params: filters.merge(include_active: true), headers: headers
    assert_response :ok
    assert_equal [ active.id ], response.parsed_body.fetch('workouts').pluck('id')
    get '/api/v1/workout-history', params: filters.merge(include_active: true, before_id: workouts(:two).id), headers: headers
    assert_response :not_found
    get '/api/v1/workout-history', params: { include_active: true }, headers: headers
    assert_response :bad_request

    [ { month: '2026-13' }, { month: [ '2026-03' ] }, { zone: 'Incorrect/Zone' } ].each do |params|
      get path, params: params, headers: headers
      assert_response :bad_request
    end
  end

  test 'history lists completed workouts on the selected local day and rejects foreign cursors' do
    user = users(:system)
    completed = workouts(:previous_logging)
    completed.update!(started_at: '2026-03-04T00:30:00Z')
    headers = bearer(user)

    get '/api/v1/workout-history', params: { day: '2026-03-03', zone: 'America/New_York' }, headers: headers
    assert_response :ok
    assert_equal [ completed.id ], response.parsed_body.fetch('workouts').pluck('id')

    get '/api/v1/workout-history', params: { day: '2026-03-03', zone: 'Mismatched/Zone' }, headers: headers
    assert_response :bad_request
    get '/api/v1/workout-history', params: { before_id: workouts(:one).id }, headers: headers
    assert_response :not_found

    51.times { user.workouts.create!(gym: completed.gym, started_at: completed.started_at, finished_at: completed.finished_at) }
    get '/api/v1/workout-history', headers: headers
    first = response.parsed_body
    assert_equal 50, first.fetch('workouts').size
    get '/api/v1/workout-history', params: { before_id: first.fetch('next_before_id') }, headers: headers
    assert_equal 2, response.parsed_body.fetch('workouts').size
    assert_nil response.parsed_body.fetch('next_before_id')
    assert_empty first.fetch('workouts').pluck('id') & response.parsed_body.fetch('workouts').pluck('id')
  end

  test 'history applies owned gyms, inclusive local date bounds and matching cursors together' do
    user = users(:system)
    user.update!(preferred_unit: 'lbs')
    gym = gyms(:system)
    other_gym = user.gyms.create!(name: 'Other history location')
    make_workout = ->(place, time) do
      start = Time.iso8601(time)
      user.workouts.create!(gym: place, started_at: start, finished_at: start + 20.minutes)
    end
    before = make_workout.call(gym, '2026-03-08T04:59:59Z')
    first = make_workout.call(gym, '2026-03-08T05:00:00Z')
    middle = 50.times.map { make_workout.call(gym, '2026-03-09T21:00:00Z') }
    last = make_workout.call(gym, '2026-03-10T03:59:59Z')
    after = make_workout.call(gym, '2026-03-10T04:00:00Z')
    other = make_workout.call(other_gym, '2026-03-09T23:30:00Z')
    exercise = exercises(:system_press)
    first_entry = first.workout_blocks.create!.workout_exercises.create!(exercise: exercise)
    first_entry.exercise_sets.create!(weight_kg: 25, reps: 4, is_warmup: true)
    first_entry.exercise_sets.create!(weight_kg: 50, reps: 5, is_warmup: false)
    last_entry = last.workout_blocks.create!.workout_exercises.create!(exercise: exercise)
    last_entry.exercise_sets.create!(weight_kg: 50, reps: 4, is_warmup: false)
    last_entry.exercise_sets.create!(weight_kg: 0, reps: 4)
    other.workout_blocks.create!.workout_exercises.create!(exercise: exercise).exercise_sets.create!(weight_kg: 100, reps: 10, is_warmup: false)
    path = '/api/v1/workout-history'
    headers = bearer(user)
    filters = { gym_id: gym.id, from: '2026-03-08', to: '2026-03-09', zone: 'America/New_York' }

    get path, params: filters, headers: headers
    assert_response :success
    page = response.parsed_body
    assert_equal [ last.id ] + middle.reverse.first(49).map(&:id), page.fetch('workouts').pluck('id')
    assert_equal({ 'workout_count' => 52, 'working_set_count' => 2, 'volume' => 1212.54, 'unit' => 'lbs' }, page.fetch('totals'))
    assert_equal({ 'exercise_count' => 1, 'set_count' => 2, 'duration_minutes' => 20, 'volume' => 440.92, 'muscle_groups' => [ 'Chest' ] },
      page.fetch('workouts').first.fetch('history'))
    get path, params: filters.merge(before_id: page.fetch('next_before_id')), headers: headers
    assert_response :success
    assert_equal [ middle.first.id, first.id ], response.parsed_body.fetch('workouts').pluck('id')
    assert_nil response.parsed_body.fetch('next_before_id')
    assert_equal page.fetch('totals'), response.parsed_body.fetch('totals')
    assert_equal [ 2, 771.62 ], response.parsed_body.fetch('workouts').last.fetch('history').values_at('set_count', 'volume')

    sign_in_as(user)
    Time.use_zone('America/New_York') do
      get workouts_path, params: filters.except(:zone)
      assert_response :success
      assert_select '#workout-history-totals .h5', count: 3 do |metrics|
        assert_equal [ '52', '2', '1,212.54' ], metrics.map(&:text).map(&:strip)
      end
      assert_select '.workout-history-item', count: 52
    end

    [ after, before, other ].each do |cursor|
      get path, params: filters.merge(before_id: cursor.id), headers: headers
      assert_response :not_found
    end
    get path, params: filters.merge(gym_id: gyms(:two).id), headers: headers
    assert_response :not_found
    get path, params: filters.merge(before_id: [ first.id ]), headers: headers
    assert_response :bad_request
    get path, params: filters.merge(gym_id: '9223372036854775808'), headers: headers
    assert_response :bad_request
    get path, params: filters.merge(from: '2026-03-10'), headers: headers
    assert_response :bad_request
    get path, params: filters.merge(day: '2026-03-08'), headers: headers
    assert_response :bad_request

    get path, params: filters.except(:from).merge(to: '2026-03-07'), headers: headers
    assert_response :success
    ids = response.parsed_body.fetch('workouts').pluck('id')
    assert_includes ids, before.id
    assert_not_includes ids, first.id
    get path, params: filters.except(:to).merge(from: '2026-03-10'), headers: headers
    assert_response :success
    assert_equal [ after.id ], response.parsed_body.fetch('workouts').pluck('id')
  end

  test 'corrects the owned workout times and keeps its active or completed state' do
    active = workouts(:active_logging)
    completed = workouts(:previous_logging)
    headers = bearer(active.user)
    active_path = "/api/v1/workouts/#{active.id}/times"
    completed_path = "/api/v1/workouts/#{completed.id}/times"
    corrected_start = '2026-03-04T09:15:00+01:00'
    corrected_end = '2026-03-04T08:45:00Z'
    payload = { started_at: corrected_start, finished_at: corrected_end }

    patch completed_path, params: payload, as: :json
    assert_response :unauthorized
    patch completed_path, params: payload, as: :json, headers: bearer(users(:two))
    assert_response :not_found

    patch active_path, params: payload, as: :json, headers: headers
    assert_response :conflict
    patch completed_path, params: payload.merge(finished_at: nil), as: :json, headers: headers
    assert_response :conflict
    patch completed_path, params: { started_at: corrected_start }, as: :json, headers: headers
    assert_response :bad_request
    patch completed_path, params: payload.merge(started_at: '2026-02-31T09:15:00Z'), as: :json, headers: headers
    assert_response :bad_request
    patch completed_path, params: payload.merge(started_at: '2026-03-04T09:15:00+99:00'), as: :json, headers: headers
    assert_response :bad_request
    patch completed_path, params: payload.merge(finished_at: '2026-03-04T08:14:59Z'), as: :json, headers: headers
    assert_response :unprocessable_content
    patch completed_path, params: payload.merge(finished_at: 1.day.from_now.iso8601), as: :json, headers: headers
    assert_response :unprocessable_content
    assert_equal completed.finished_at, completed.reload.finished_at

    set_ids = completed.exercise_sets.ids
    patch completed_path, params: payload, as: :json, headers: headers
    assert_response :success
    assert_equal '2026-03-04T08:15:00Z', response.parsed_body.fetch('started_at')
    assert_equal corrected_end, response.parsed_body.fetch('finished_at')
    assert_equal 30.minutes, completed.reload.duration
    assert_equal set_ids, completed.exercise_sets.ids

    patch active_path, params: { started_at: corrected_start, finished_at: nil }, as: :json, headers: headers
    assert_response :success
    assert_nil response.parsed_body.fetch('finished_at')
    assert_equal active.id, active.user.active_workout.id
  end

  test 'save workout as template copies equipment and set targets through the shared service' do
    workout = workouts(:previous_logging)
    path = "/api/v1/workouts/#{workout.id}/save_template"
    input = { template: { name: 'Repeat session', description: 'Next week' } }
    post path, params: input, as: :json, headers: bearer(users(:two))
    assert_response :not_found
    assert_difference('WorkoutTemplate.count', 1) do
      post path, params: input, as: :json, headers: bearer(workout.user)
      assert_response :created
    end
    template = workout.user.workout_templates.find(response.parsed_body.fetch('id'))
    assert_equal 'Repeat session', template.name
    entry = template.template_exercises.first
    assert_equal workout.workout_exercises.first.machine, entry.machine
    assert_equal [ 1, 12 ], [ entry.target_sets, entry.target_reps ]
  end

  test 'repeat copies structure, resume preserves sets, and notes and deletion are owner scoped' do
    original = workouts(:previous_logging)
    original.workout_exercises.first.update!(persistent_notes: 'Pin position 3', session_notes: 'Session only')
    path = "/api/v1/workouts/#{original.id}"
    headers = bearer(original.user)
    set_count = original.exercise_sets.count
    workouts(:active_logging).finish!
    original.update!(started_at: 2.hours.ago, finished_at: 30.minutes.ago)

    patch "#{path}/notes", params: { notes: 'Tested today' }, headers: headers, as: :json
    assert_response :ok
    assert_equal 'Tested today', response.parsed_body.fetch('notes')
    assert response.parsed_body.fetch('can_continue')

    post "#{path}/repeat", params: {}, headers: headers, as: :json
    assert_response :ok
    copy_id = response.parsed_body.fetch('id')
    entry = response.parsed_body.fetch('blocks').first.fetch('exercises').first
    assert_equal [ 'Pin position 3', nil, [] ], entry.values_at('persistent_notes', 'session_notes', 'sets')
    assert_nil response.parsed_body.fetch('notes')

    patch "#{path}/continue", params: {}, headers: headers, as: :json
    assert_response :conflict
    delete "/api/v1/workouts/#{copy_id}", headers: bearer(users(:one))
    assert_response :not_found
    delete "/api/v1/workouts/#{copy_id}", headers: headers
    assert_response :no_content
    patch "#{path}/continue", params: {}, headers: headers, as: :json
    assert_response :ok
    assert_nil original.reload.finished_at
    assert_equal set_count, original.exercise_sets.count
  end

  test 'a workout can use a new personal exercise and equipment from its own gym' do
    workout = workouts(:active_logging)
    user = workout.user
    headers = bearer(user)
    workout_url = "/api/v1/workouts/#{workout.id}"

    get workout_url, headers: headers
    assert_response :ok
    assert_equal workout.gym_id, response.parsed_body.fetch('gym_id')

    post '/api/v1/library/exercises', params: { exercise: {
      name: 'Native workout press', exercise_type: 'reps', has_weight: true, primary_muscle_group: 'chest'
    } }, as: :json, headers: headers
    assert_response :created
    exercise_id = response.parsed_body.fetch('id')
    assert_equal user.id, Exercise.find(exercise_id).user_id

    input = { machine: { name: 'Native workout rack', equipment_type: 'barbell', display_unit: 'kg' } }
    assert_no_difference('Machine.count') do
      post "/api/v1/library/gyms/#{gyms(:one).id}/machines", params: input, as: :json, headers: headers
      assert_response :not_found
    end

    other_gym = user.gyms.create!(name: 'Other gym')
    post "/api/v1/library/gyms/#{other_gym.id}/machines", params: input, as: :json, headers: headers
    assert_response :created
    wrong_gym_machine_id = response.parsed_body.fetch('id')
    assert_no_difference('WorkoutExercise.count') do
      post "#{workout_url}/exercises", params: { exercise_id: exercise_id, machine_id: wrong_gym_machine_id },
        as: :json, headers: headers
      assert_response :not_found
    end

    post "/api/v1/library/gyms/#{workout.gym_id}/machines", params: input, as: :json, headers: headers
    assert_response :created
    machine_id = response.parsed_body.fetch('id')
    get "#{workout_url}/equipment/for_exercise/#{exercise_id}", headers: headers
    assert_response :ok
    assert_includes response.parsed_body.pluck('id'), machine_id
    refute_includes response.parsed_body.pluck('id'), wrong_gym_machine_id

    assert_difference('WorkoutExercise.count', 1) do
      post "#{workout_url}/exercises", params: { exercise_id: exercise_id, machine_id: machine_id },
        as: :json, headers: headers
      assert_response :created
    end
    entry = workout.workout_exercises.find_by!(exercise_id: exercise_id)
    assert_equal machine_id, entry.machine_id
    assert_equal workout.gym_id, response.parsed_body.fetch('gym_id')
  end

  test 'workout reordering preserves supersets and rejects stale lists and foreign gyms' do
    workout = workouts(:active_logging)
    first = workout.workout_blocks.first
    second = workout.workout_blocks.create!(position: 2, rest_seconds: 45)
    second.workout_exercises.create!(exercise: exercises(:bench_press), position: 1)
    second.workout_exercises.create!(exercise: exercises(:system_press), position: 2)
    base = "/api/v1/workouts/#{workout.id}"
    headers = bearer(workout.user)

    patch "#{base}/reorder_blocks", params: { block_ids: [ second.id, second.id ] }, as: :json, headers: headers
    assert_response :conflict
    assert_equal [ first.id, second.id ], workout.workout_blocks.pluck(:id)

    patch "#{base}/reorder_blocks", params: { block_ids: [ second.id, first.id ] }, as: :json, headers: headers
    assert_response :ok
    assert_equal [ second.id, first.id ], response.parsed_body.fetch('blocks').pluck('id')
    assert_equal 2, response.parsed_body.fetch('blocks').first.fetch('exercises').size

    patch "#{base}/gym", params: { gym_id: gyms(:one).id }, as: :json, headers: headers
    assert_response :not_found
    own = workout.user.gyms.create!(name: 'Second gym')
    patch "#{base}/gym", params: { gym_id: own.id }, as: :json, headers: headers
    assert_response :ok
    assert_equal own.id, workout.reload.gym_id
    workout.finish!
    patch "#{base}/reorder_blocks", params: { block_ids: [ first.id, second.id ] }, as: :json, headers: headers
    assert_response :conflict
  end

  test 'coaching summary reports only the current state and treats an expired worker lease as a failure' do
    workout = workouts(:previous_logging)
    headers = bearer(workout.user)
    path = "/api/v1/workouts/#{workout.id}/coaching/status"
    get path, headers: bearer(users(:two))
    assert_response :not_found
    get "/api/v1/workouts/#{workouts(:active_logging).id}/coaching/status", headers: headers
    assert_response :not_found
    get path, headers: headers
    assert_response :ok
    assert_equal({ 'status' => 'none' }, response.parsed_body)
    review = workout.workout_analyses.create!(request_key: 'pending-state', model: 'test', prompt_version: 'test',
      workout_finished_at: workout.finished_at)
    get path, headers: headers
    assert_equal({ 'status' => 'pending' }, response.parsed_body)
    review.update!(status: 'processing')
    get path, headers: headers
    assert_equal({ 'status' => 'processing' }, response.parsed_body)
    review.update_column(:updated_at, Ai::Config.processing_lease.ago - 1.minute)
    get path, headers: headers
    assert_equal({ 'status' => 'failed' }, response.parsed_body)
    assert review.reload.processing?
  end

  test 'failed coaching hides provider metadata and repeated mobile retries queue one replacement' do
    workout = workouts(:previous_logging)
    failed = workout.workout_analyses.create!(request_key: 'failed-review', model: 'retired-model', prompt_version: 'test',
      workout_finished_at: workout.finished_at, status: 'failed', error_message: 'model_not_found',
      input_data: { private: 'private-context' }, token_usage: { service_tier: 'fast' }, response_id: 'provider-id')
    path = "/api/v1/workouts/#{workout.id}/coaching"
    headers = bearer(workout.user)
    get path, headers: headers
    assert_response :ok
    assert_equal 'failed', response.parsed_body.dig('review', 'status')
    assert_no_match(/model_not_found|private-context|retired-model|service_tier|provider-id/, response.body)

    failed.update!(error_message: 'credit_balance_exhausted')
    get path, headers: headers
    assert_response :ok
    assert_equal 'failed', response.parsed_body.dig('review', 'status')
    assert_not_includes response.body, 'credit_balance_exhausted'
    assert_equal true, response.parsed_body.dig('review', 'retry_later')
    sign_in_as workout.user
    get workout_workout_analyses_path(workout)
    assert_response :ok
    assert_not_includes response.body, 'credit_balance_exhausted'
    assert_includes response.body, 'Try again later.'

    assert_difference('WorkoutAnalysis.count', 1) do
      post path, params: {}, as: :json, headers: bearer(users(:two))
      assert_response :not_found
      ids = 2.times.map do
        post path, params: {}, as: :json, headers: headers
        assert_response :accepted
        assert_equal 'pending', response.parsed_body.fetch('status')
        response.parsed_body.fetch('id')
      end
      assert_equal ids.first, ids.last
      assert_equal Ai::Config.model, workout.workout_analyses.in_flight.sole.model
    end
    assert failed.reload.failed?
  end

  test 'review history returns the published version without private prompt context and reads only that version' do
    workout = workouts(:previous_logging)
    record = workout.workout_analyses.create!(request_key: 'native-review', model: 'test', prompt_version: 'test',
      workout_finished_at: workout.finished_at, status: 'completed', summary: 'Good progress',
      input_data: { private: 'never expose', exercises: [] }, token_usage: { input_tokens: 12 },
      response_data: { overall: { rating: 'productive', confidence: 'high' }, workout_observations: [ 'Solid reps' ] })
    notification = workout.user.notifications.create!(workout_analysis: record, kind: 'workout_analysis',
      title: 'Coaching ready', message: 'See the review', dedupe_key: 'native-coaching')
    base = "/api/v1/workouts/#{workout.id}/coaching"
    headers = bearer(workout.user)
    get "#{base}/status", headers: headers
    assert_response :ok
    assert_equal({ 'status' => 'completed' }, response.parsed_body)
    assert_equal 'no-store', response.headers['Cache-Control']
    assert_nil notification.reload.read_at
    get base, headers: headers
    assert_response :ok
    assert_equal true, response.parsed_body.fetch('live_updates')
    review = response.parsed_body.fetch('review')
    assert_equal [ record.id, 'Good progress' ], review.values_at('id', 'summary')
    schema = JSONSchemer.openapi(YAML.safe_load_file(Rails.root.join('ios/openapi.yml'))).schema('MobileCoachingReview')
    assert schema.valid?(review), schema.validate(review).first.inspect
    assert_no_match(/private|token|prompt/, response.body)
    assert_nil notification.reload.read_at

    get '/api/v1/notifications', headers: headers
    assert_equal [ workout.id, record.id ], response.parsed_body.fetch('notifications').first.values_at('workout_id', 'analysis_id')
    get "#{base}/#{record.id}", headers: bearer(users(:two))
    assert_response :not_found
    patch "#{base}/#{record.id}/read", params: {}, headers: headers, as: :json
    assert_response :no_content
    assert notification.reload.read_at
  end

  test 'registration respects site policy and requires a single-use email address challenge' do
    email = 'new-native@example.com'
    SiteSetting.current.update!(registrations_enabled: false)
    get '/api/v1/account/capabilities'
    assert_equal false, response.parsed_body.fetch('registration_enabled')
    assert_no_enqueued_emails do
      post '/api/v1/account/registration/challenge', params: { email_address: email }, as: :json
    end
    assert_response :forbidden
    SiteSetting.current.update!(registrations_enabled: true)
    assert_emails 1 do
      post '/api/v1/account/registration/challenge', params: { email_address: email }, as: :json
    end
    assert_response :accepted
    id = response.parsed_body.fetch('challenge_id')
    input = { challenge_id: id, verification_code: MobileAccountChallenge.code_for(id), password: 'long-new-password', name: 'New athlete' }
    post '/api/v1/account/registration/verify', params: input, as: :json
    assert_response :no_content
    assert User.find_by!(email_address: email).authenticate('long-new-password')
    post '/api/v1/account/registration/verify', params: input, as: :json
    assert_response :unauthorized
  end

  test 'recovery conceals account existence and revokes web and mobile sessions after password reset' do
    user = users(:system)
    headers = bearer(user)
    web = user.sessions.create!
    assert_no_enqueued_emails do
      post '/api/v1/account/recovery/challenge', params: { email_address: 'missing@example.com' }, as: :json
    end
    assert_response :accepted
    assert_match(/\A[0-9a-f-]{36}\z/, response.parsed_body.fetch('challenge_id'))

    post '/api/v1/account/recovery/challenge', params: { email_address: user.email_address }, as: :json
    assert_response :accepted
    id = response.parsed_body.fetch('challenge_id')
    post '/api/v1/account/recovery/verify', params: { challenge_id: id, verification_code: 'invalid', password: 'long-new-password' }, as: :json
    assert_response :unauthorized
    post '/api/v1/account/recovery/verify', params: { challenge_id: id, verification_code: MobileAccountChallenge.code_for(id), password: 'long-new-password' }, as: :json
    assert_response :no_content
    assert user.reload.authenticate('long-new-password')
    assert_not Session.exists?(web.id)
    get '/api/v1/session', headers: headers
    assert_response :unauthorized
  end

  test 'email change requires the password and new address code and revokes devices' do
    user = users(:system)
    headers = bearer(user)
    target = 'native-changed@example.com'
    path = '/api/v1/account/email'
    post "#{path}/challenge", params: { current_password: 'wrong', email_address: target }, as: :json, headers: headers
    assert_response :unprocessable_entity
    assert_emails 1 do
      post "#{path}/challenge", params: { current_password: 'password', email_address: target }, as: :json, headers: headers
    end
    assert_response :accepted
    id = response.parsed_body.fetch('challenge_id')
    input = { current_password: 'password', challenge_id: id, verification_code: MobileAccountChallenge.code_for(id) }
    patch path, params: input, as: :json, headers: bearer(users(:two))
    assert_response :unprocessable_entity
    patch path, params: input, as: :json, headers: headers
    assert_response :no_content
    assert_equal target, user.reload.email_address
    get '/api/v1/session', headers: headers
    assert_response :unauthorized
  end

  test 'devices and exports are private and workout CSV neutralizes formula prefixes' do
    first = users(:system)
    headers = bearer(first)
    other = first.mobile_sessions.create!(expires_at: 1.day.from_now)
    other_token = other.issue.fetch(:access_token)
    foreign = users(:one).mobile_sessions.create!(expires_at: 1.day.from_now)
    get '/api/v1/account/devices', headers: headers
    assert_response :ok
    devices = response.parsed_body
    assert_equal 2, devices.size
    assert_not_includes devices.pluck('id'), foreign.id
    delete "/api/v1/account/devices/#{devices.find { |item| item.fetch('current') }.fetch('id')}", headers: headers
    assert_response :conflict
    delete "/api/v1/account/devices/#{foreign.id}", headers: headers
    assert_response :not_found
    delete "/api/v1/account/devices/#{other.id}", headers: headers
    assert_response :no_content
    get '/api/v1/session', headers: { 'Authorization' => "Bearer #{other_token}" }
    assert_response :unauthorized

    workouts(:previous_logging).gym.update!(name: '=SUM(1+1)')
    get '/api/v1/account/export/workouts', headers: headers
    assert_response :ok
    assert_equal 'no-store', response.headers['Cache-Control']
    assert_includes response.parsed_body.fetch('content'), "'=SUM(1+1)"
    get '/api/v1/account/export/json'
    assert_response :unauthorized
  end

  test 'library edits gyms and equipment with owner scoping and preserves gyms in workout history' do
    headers = bearer(users(:system))
    base = '/api/v1/library'
    get "#{base}/gyms/#{gyms(:one).id}", headers: headers
    assert_response :not_found
    delete "#{base}/gyms/#{gyms(:system).id}", headers: headers
    assert_response :conflict
    post "#{base}/gyms", headers: headers, params: { gym: { name: 'Native training' } }, as: :json
    assert_response :created
    gym = response.parsed_body.fetch('id')
    patch "#{base}/gyms/#{gym}/default", headers: headers, params: {}, as: :json
    assert_response :ok
    assert_equal gym, users(:system).reload.default_gym_id
    post "#{base}/gyms/#{gym}/machines", headers: headers, params: { machine: {
      name: 'Native cable', equipment_type: 'cables', weight_ratio: 0.5, display_unit: 'kg', seat_setting: '3'
    } }, as: :json
    assert_response :created
    machine = response.parsed_body.fetch('id')
    patch "#{base}/gyms/#{gym}/machines/#{machine}/availability", headers: headers, params: { retired: true }, as: :json
    assert_response :ok
    assert_equal [ true, 0.5, '3' ], response.parsed_body.values_at('retired', 'weight_ratio', 'seat_setting')

    get "#{base}/exercises", headers: headers
    assert_includes response.parsed_body.pluck('id'), exercises(:bench_press).id
    assert_not_includes response.parsed_body.pluck('id'), exercises(:one).id
    patch "#{base}/exercises/#{exercises(:bench_press).id}", headers: headers, params: { exercise: { name: 'Changed' } }, as: :json
    assert_response :not_found
    post "#{base}/exercises", headers: headers, params: { exercise: {
      name: 'Native press', exercise_type: 'reps', has_weight: true, primary_muscle_group: 'chest', strength_lift_key: ''
    } }, as: :json
    assert_response :created
    assert response.parsed_body.fetch('owned')
  end

  test 'mobile administrator mutations require the role and password and audit committed changes once' do
    admin = users(:admin)
    subject = users(:two)
    base = '/api/v1/administration'
    subject_headers = bearer(subject)
    admin_headers = bearer(admin)
    get base, headers: subject_headers
    assert_response :forbidden
    get base, headers: admin_headers
    assert_response :ok
    assert_equal User.count, response.parsed_body.fetch('users')

    get "#{base}/users", headers: admin_headers, params: { q: subject.email_address }
    assert_response :ok
    assert_equal [ subject.id ], response.parsed_body.pluck('id')
    operation = { operation: 'deactivate', current_password: 'password' }
    patch "#{base}/users/#{admin.id}", params: operation, as: :json, headers: admin_headers
    assert_response :forbidden
    patch "#{base}/users/#{subject.id}", params: operation.merge(current_password: 'incorrect'), as: :json, headers: admin_headers
    assert_response :unprocessable_entity
    assert subject.reload.active?

    assert_difference('AdminAuditLog.count', 1) do
      2.times do
        patch "#{base}/users/#{subject.id}", params: operation, as: :json, headers: admin_headers
        assert_response :ok
      end
    end
    assert subject.reload.deactivated?
    get '/api/v1/session', headers: subject_headers
    assert_response :unauthorized

    get "#{base}/audit", headers: admin_headers
    assert_response :ok
    entry = response.parsed_body.find { |log| log['action'] == 'deactivate_user' }
    assert_equal [ admin.name, subject.name ], entry.values_at('actor', 'target')
    assert_not entry.key?('ip_address')

    enabled = !SiteSetting.current.registrations_enabled?
    assert_difference('AdminAuditLog.count', 1) do
      patch "#{base}/registration", params: { enabled: enabled, current_password: 'password' }, as: :json, headers: admin_headers
      assert_response :ok
    end
    assert_equal enabled, SiteSetting.current.registrations_enabled?
  end

  private

  def bearer(user)
    tokens = user.mobile_sessions.create!(expires_at: 1.day.from_now).issue
    { 'Authorization' => "Bearer #{tokens.fetch(:access_token)}" }
  end
end
