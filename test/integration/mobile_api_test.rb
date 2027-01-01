require 'test_helper'

class MobileApiTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  test 'watch approval binds the phone session and verifier and creates one independent session' do
    user = users(:system)
    phone = credentials(user)
    header = bearer(phone.fetch(:access_token))
    verifier = SecureRandom.urlsafe_base64(32)
    input = { watch_challenge: MobileCredential.digest(verifier), refresh_token: phone.fetch(:refresh_token) }
    post '/api/v1/session/watch/approve', params: input, as: :json
    assert_response :unauthorized
    post '/api/v1/session/watch/approve', params: input.merge(refresh_token: credentials(users(:one)).fetch(:refresh_token)),
      headers: header, as: :json
    assert_response :forbidden

    post '/api/v1/session/watch/approve', params: input, headers: header, as: :json
    assert_response :created
    assert_includes response.headers['Cache-Control'], 'no-store'
    assert_equal '[FILTERED]', request.filtered_parameters['watch_challenge']
    assert_equal '[FILTERED]', request.filtered_parameters['refresh_token']
    code = response.parsed_body.fetch('watch_code')
    issuer = MobileCredential.access_session(phone.fetch(:access_token))
    assert_not_equal code, issuer.watch_grant_digest
    redeem = lambda do |proof|
      post '/api/v1/session/watch/redeem', params: { watch_code: code, watch_verifier: proof }, as: :json
    end
    redeem.call(SecureRandom.urlsafe_base64(32))
    assert_response :unauthorized
    assert_difference -> { user.mobile_sessions.count }, 1 do
      redeem.call(verifier)
      assert_response :created
    end
    assert_equal '[FILTERED]', request.filtered_parameters['watch_code']
    assert_equal '[FILTERED]', request.filtered_parameters['watch_verifier']
    assert_includes response.headers['Cache-Control'], 'no-store'
    watch = response.parsed_body
    assert_not_equal phone.fetch(:refresh_token), watch.fetch('refresh_token')
    assert_nil issuer.reload.watch_grant_digest
    redeem.call(verifier)
    assert_response :unauthorized
    delete '/api/v1/session', headers: header
    assert_response :no_content
    get '/api/v1/session', headers: bearer(watch.fetch('access_token'))
    assert_response :ok
    assert_equal user.id, response.parsed_body.fetch('id')
  end

  test 'watch codes expire, supersede older approvals and cannot outlive phone revocation' do
    phone = credentials(users(:system))
    header = bearer(phone.fetch(:access_token))
    verifier = SecureRandom.urlsafe_base64(32)
    issue = lambda do
      post '/api/v1/session/watch/approve', headers: header, as: :json,
        params: { watch_challenge: MobileCredential.digest(verifier), refresh_token: phone.fetch(:refresh_token) }
      assert_response :created
      response.parsed_body.fetch('watch_code')
    end
    reject = lambda do |code|
      assert_no_difference 'MobileSession.count' do
        post '/api/v1/session/watch/redeem', params: { watch_code: code, watch_verifier: verifier }, as: :json
        assert_response :unauthorized
      end
    end
    first = issue.call
    second = issue.call
    reject.call(first)
    travel 61.seconds do
      reject.call(second)
    end
    third = issue.call
    delete '/api/v1/session', headers: header
    reject.call(third)
    reject.call([ third ])
  end

  test 'workout updates keep notes and credentials out of request instrumentation' do
    workout = workouts(:active_logging)
    header = bearer(credentials(users(:system)).fetch(:access_token))
    note = 'synthetic-private-workout-text'
    logged = []
    capture = ->(event) { logged << event.payload.fetch(:params) }

    ActiveSupport::Notifications.subscribed(capture, 'start_processing.action_controller') do
      patch "/api/v1/workouts/#{workout.id}/notes", params: { notes: note }, headers: header, as: :json
    end

    assert_response :success
    assert_equal note, workout.reload.notes
    assert_equal '[FILTERED]', logged.sole.fetch('notes')
    assert_equal '[FILTERED]', request.filtered_env.fetch('HTTP_AUTHORIZATION')
  end

  test 'private fitness data and push credentials are filtered at every nesting level' do
    private_values = {
      'gym' => { 'name' => 'private-name', 'location' => 'private-location', 'notes' => 'private-gym-note' },
      'execution' => { 'skip_notes' => 'private-skip', 'adjustment_notes' => 'private-adjustment' },
      'preferences' => { 'strength_scoring_sex' => 'private-preference' },
      'exercise' => { 'description' => 'private-description', 'form_cues' => 'private-cues' },
      'machine' => { 'photos' => [ 'private-filename' ] },
      'equipment_photo' => { 'image_base64' => 'private-image' },
      'apple_health_weights' => [ { 'kilograms' => 'private-metric' } ],
      'subscription' => { 'endpoint' => 'private-url', 'keys' => { 'auth' => 'private-auth', 'p256dh' => 'private-key' } },
      'challenge_id' => 'private-challenge', 'verification_code' => 'private-code', 'device_token' => 'private-token'
    }
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    filtered = filter.filter(private_values.merge('workout_id' => 123))
    assert_equal 123, filtered.fetch('workout_id')
    refute_includes filtered.to_json, 'private-'
  end

  test 'debug inspection filters individual measurements outside the request envelope' do
    fields = BodyMetric::MEASUREMENT_FIELDS + [ :weight_kg ]
    metric = BodyMetric.new(fields.index_with { 87.6 })
    fields.each { |field| assert_equal '[FILTERED]', metric.attribute_for_inspect(field) }
    receipt = AppleHealthWeightImport.new(sample_digest: 'synthetic-sample')
    assert_equal '[FILTERED]', receipt.attribute_for_inspect(:sample_digest)
  end

  test 'requires an email challenge and signs in with revocable credentials' do
    identifier = nil
    assert_emails 1 do
      post '/api/v1/session/challenge', params: { email_address: users(:system).email_address, password: 'password' }, as: :json
      assert_response :accepted
      identifier = response.parsed_body.fetch('challenge_id')
    end
    assert_equal [ users(:system).email_address ], ActionMailer::Base.deliveries.last.to
    code = MobileSignInChallenge.code_for(identifier)
    assert_includes ActionMailer::Base.deliveries.last.body.to_s, code

    post '/api/v1/session/verify', params: { challenge_id: identifier, verification_code: 'invalid' }, as: :json
    assert_response :unauthorized
    post '/api/v1/session/verify', params: { challenge_id: identifier, verification_code: code }, as: :json
    assert_response :created
    tokens = response.parsed_body
    assert_equal 'no-store', response.headers['Cache-Control']
    assert_nil response.headers['Set-Cookie']

    get '/api/v1/session', headers: bearer(tokens.fetch('access_token'))
    assert_response :success
    assert_equal users(:system).id, response.parsed_body.fetch('id')

    post '/api/v1/session/verify', params: { challenge_id: identifier, verification_code: code }, as: :json
    assert_response :unauthorized

    delete '/api/v1/session', headers: bearer(tokens.fetch('access_token'))
    assert_response :no_content
    get '/api/v1/session', headers: bearer(tokens.fetch('access_token'))
    assert_response :unauthorized
    post '/api/v1/session/refresh', params: { refresh_token: tokens.fetch('refresh_token') }, as: :json
    assert_response :unauthorized
  end

  test 'conceals incorrect credentials and limits code guesses and expiry' do
    assert_no_enqueued_emails do
      post '/api/v1/session/challenge', params: { email_address: users(:system).email_address, password: 'wrong' }, as: :json
    end
    assert_response :accepted
    assert response.parsed_body.fetch('challenge_id').present?
    assert_equal 0, MobileSignInChallenge.count

    challenge = MobileSignInChallenge.issue(users(:system))
    MobileSignInChallenge::MAX_ATTEMPTS.times do
      post '/api/v1/session/verify', params: { challenge_id: challenge.public_id, verification_code: 'invalid' }, as: :json
      assert_response :unauthorized
    end
    post '/api/v1/session/verify', params: { challenge_id: challenge.public_id,
      verification_code: MobileSignInChallenge.code_for(challenge.public_id) }, as: :json
    assert_response :unauthorized

    expiring = MobileSignInChallenge.issue(users(:two))
    travel 11.minutes do
      post '/api/v1/session/verify', params: { challenge_id: expiring.public_id,
        verification_code: MobileSignInChallenge.code_for(expiring.public_id) }, as: :json
      assert_response :unauthorized
    end
  end

  test 'rotation rejects old access and replay revokes the refreshed session' do
    original = credentials(users(:system))
    post '/api/v1/session/refresh', params: { refresh_token: original.fetch(:refresh_token) }, as: :json
    assert_response :success
    refreshed = response.parsed_body
    get '/api/v1/session', headers: bearer(original.fetch(:access_token))
    assert_response :unauthorized
    get '/api/v1/session', headers: bearer(refreshed.fetch('access_token'))
    assert_response :success
    post '/api/v1/session/refresh', params: { refresh_token: original.fetch(:refresh_token) }, as: :json
    assert_response :unauthorized
    get '/api/v1/session', headers: bearer(refreshed.fetch('access_token'))
    assert_response :unauthorized
  end

  test 'account actions revoke mobile sessions and pending sign-in' do
    user = users(:system)
    original = credentials(user)
    challenge = MobileSignInChallenge.issue(user)
    user.update!(password: 'new-password123')
    get '/api/v1/session', headers: bearer(original.fetch(:access_token))
    assert_response :unauthorized
    assert challenge.reload.consumed_at

    new_session = credentials(user)
    user.update!(deactivated_at: Time.current)
    user.update!(deactivated_at: nil)
    get '/api/v1/session', headers: bearer(new_session.fetch(:access_token))
    assert_response :unauthorized
  end

  test 'API and web use the same workout state, machine units, and set mutations' do
    user = users(:system)
    headers = bearer(credentials(user).fetch(:access_token))
    workout = workouts(:active_logging)
    exercise = workout_exercises(:active_logging)
    path = "/api/v1/workouts/#{workout.id}"
    sets = "#{path}/exercises/#{exercise.id}/sets"
    request_id = SecureRandom.uuid
    initial_count = exercise.exercise_sets.count

    get '/api/v1/workouts', headers: headers
    assert_response :success
    assert_equal workout.id, response.parsed_body.fetch('active_id')
    assert_no_difference('Workout.count') do
      post '/api/v1/workouts', params: { gym_id: workout.gym_id }, headers: headers, as: :json
      assert_response :success
      assert_equal workout.id, response.parsed_body.fetch('id')
    end

    2.times do
      post sets, params: { client_request_id: request_id, exercise_set: { weight_value: 51.5, reps: 9, is_warmup: false } },
        headers: headers, as: :json
      assert_response :success
      entry = response.parsed_body.fetch('blocks').first.fetch('exercises').first
      assert_equal [ 51.5, 9 ], entry.fetch('sets').last.values_at('weight', 'reps')
    end
    assert_equal initial_count + 1, exercise.exercise_sets.count
    logged = exercise.exercise_sets.find_by!(client_request_id: request_id)
    assert_in_delta WeightConverter.machine_to_kg(51.5, exercise.machine, fallback_unit: user.preferred_unit), logged.weight_kg

    patch "#{sets}/#{logged.id}", params: { exercise_set: { reps: 10, weight_value: nil } }, headers: headers, as: :json
    assert_response :success
    assert_equal 10, logged.reload.reps
    assert_nil logged.weight_kg

    duplicate_id = SecureRandom.uuid
    2.times do
      post "#{sets}/#{logged.id}/duplicate", params: { client_request_id: duplicate_id }, headers: headers, as: :json
      assert_response :success
    end
    duplicate = exercise.exercise_sets.find_by!(client_request_id: duplicate_id)
    assert_equal initial_count + 2, exercise.exercise_sets.count

    delete "#{sets}/#{duplicate.id}", headers: headers
    assert_response :success
    assert_equal initial_count + 1, exercise.exercise_sets.count

    sign_in_as user
    get "/api/v1/workouts/#{workout.id}"
    assert_response :unauthorized
    get workout_path(workout)
    assert_response :success
    assert_select "turbo-frame#exercise_set_#{logged.id} .reps-display", '10'

    post workout_workout_exercise_exercise_sets_path(workout, exercise),
      params: { exercise_set: { weight_value: 52, reps: 11 } }
    assert_redirected_to workout_path(workout)
    get path, headers: headers
    assert_response :success
    web_set = response.parsed_body.fetch('blocks').first.fetch('exercises').first.fetch('sets').last
    assert_equal [ 52.0, 11 ], web_set.values_at('weight', 'reps')

    patch "#{path}/finish", params: {}, headers: headers, as: :json
    assert_response :success
    assert workout.reload.completed?
    assert response.parsed_body.fetch('finished_at').present?
    schema = openapi.schema('WorkoutDetail')
    assert schema.valid?(response.parsed_body), schema.validate(response.parsed_body).first.inspect
  end

  test 'ranks recently used active equipment at this gym for the selected exercise' do
    user = User.create!(name: 'Equipment Ranking', email_address: 'equipment-ranking@example.com', password: 'password')
    gym = user.gyms.create!(name: 'Equipment ranking')
    another_gym = user.gyms.create!(name: 'Away gym')
    exercise = exercises(:bench_press)
    machines = %w[A B C D E].to_h { |name|
      [ name, gym.machines.create!(name: name, equipment_type: 'machine', display_unit: 'kg') ]
    }
    machines.fetch('E').update!(retired_at: Time.current)
    workout = user.workouts.create!(gym: gym, started_at: Time.current)
    [ [ 'A', 5 ], [ 'A', 4 ], [ 'B', 3 ], [ 'C', 2 ], [ 'D', 1 ], [ 'E', 0 ] ].each do |name, days_ago|
      date = days_ago.days.ago - 1.hour
      past = user.workouts.create!(gym: gym, started_at: date, finished_at: date + 30.minutes)
      past.workout_blocks.create!.workout_exercises.create!(exercise: exercise, machine: machines.fetch(name))
    end
    workout.workout_blocks.create!.workout_exercises.create!(exercise: exercise, machine: machines.fetch('A'))
    away = user.workouts.create!(gym: another_gym, started_at: 30.minutes.ago, finished_at: 10.minutes.ago)
    away.workout_blocks.create!.workout_exercises.create!(exercise: exercise, machine: machines.fetch('A'))

    url = "/api/v1/workouts/#{workout.id}/equipment"
    headers = bearer(credentials(user).fetch(:access_token))
    get url, headers: headers
    assert_response :success
    assert_equal %w[A B C D], response.parsed_body.pluck('name')
    assert_not response.parsed_body.first.key?('recent_rank')

    get "#{url}/for_exercise/#{exercise.id}", headers: headers
    assert_response :success
    assert_equal({ 'A' => nil, 'B' => 3, 'C' => 2, 'D' => 1 }, response.parsed_body.to_h { |item|
      item.values_at('name', 'recent_rank')
    })

    get "#{url}/for_exercise/#{exercises(:one).id}", headers: headers
    assert_response :not_found
    other_headers = bearer(credentials(users(:two)).fetch(:access_token))
    get "#{url}/for_exercise/#{exercise.id}", headers: other_headers
    assert_response :not_found
  end

  test 'openapi document describes exactly the available mobile routes' do
    contract = YAML.safe_load_file(Rails.root.join('ios/openapi.yml'))
    document = JSONSchemer.openapi(contract)
    assert document.valid?, document.validate.first.inspect

    documented = contract.fetch('paths').flat_map do |path, item|
      item.except('parameters').keys.map { |method| [ method.upcase, "/api/v1#{path}" ] }
    end
    exposed = Rails.application.routes.routes.filter_map do |route|
      pattern = route.path.spec.to_s
      next unless pattern.start_with?('/api/v1/')

      path = pattern.delete_suffix('(.:format)').gsub(/:(\w+)/, '{\1}')
      [ route.verb, path ]
    end
    assert_equal documented.sort, exposed.sort
  end

  test 'native notification read state is private and shared with the browser' do
    user = users(:system)
    headers = bearer(credentials(user).fetch(:access_token))
    entries = [ workouts(:previous_logging), workouts(:one) ].map do |workout|
      analysis = workout.workout_analyses.create!(status: 'completed', request_key: SecureRandom.uuid, model: 'fixture',
        prompt_version: 'fixture', workout_finished_at: workout.finished_at)
      workout.user.notifications.create!(kind: 'workout_analysis', workout_analysis: analysis, severity: 'success',
        title: 'Review ready', message: 'Your review is ready.', dedupe_key: SecureRandom.uuid,
        metadata: { workout_id: workout.id }, push_processed_at: Time.current)
    end
    mine, other = entries
    user.notifications.create!(kind: 'rest_timer', severity: 'info', title: 'Rest complete',
      message: 'Your timer has ended.', dedupe_key: SecureRandom.uuid)

    get '/api/v1/notifications', headers: headers
    assert_response :success
    feed = response.parsed_body
    assert openapi.schema('NotificationFeed').valid?(feed)
    assert_equal [ mine.id ], feed.fetch('notifications').pluck('id')
    assert_equal 1, feed.fetch('unread_count')

    patch "/api/v1/notifications/#{other.id}/read", headers: headers, params: {}, as: :json
    assert_response :not_found
    assert_not other.reload.read?
    patch "/api/v1/notifications/#{mine.id}/read", headers: headers, params: {}, as: :json
    assert_response :success
    assert mine.reload.read?
    assert_equal 0, response.parsed_body.fetch('unread_count')

    mine.update!(read_at: nil)
    patch '/api/v1/notifications/mark_all_read', headers: headers, params: {}, as: :json
    assert_response :success
    sign_in_as user
    get feed_notifications_path, as: :json
    assert_response :success
    assert_equal 0, response.parsed_body.fetch('unread_count')
    assert_not other.reload.read?
  end

  test 'exercise notes and workout share text are owner-scoped and match the website' do
    owner = users(:system)
    workout = workouts(:active_logging)
    exercise = workout_exercises(:active_logging)
    headers = bearer(credentials(owner).fetch(:access_token))
    share_path = "/api/v1/workouts/#{workout.id}/share_text"
    notes_path = "/api/v1/workouts/#{workout.id}/exercises/#{exercise.id}/notes"
    patch notes_path, params: { workout_exercise: { session_notes: 'Test tempo', persistent_notes: 'Use notch four' } },
      as: :json, headers: headers
    assert_response :success
    assert_equal 'Use notch four', exercise.reload.persistent_notes
    assert_includes response.parsed_body.fetch('blocks').first.fetch('exercises').first.fetch('session_notes'), 'Test tempo'
    get share_path, headers: headers
    assert_response :success
    native_text = response.parsed_body.fetch('text')
    assert_includes native_text, 'Session notes: Test tempo'
    sign_in_as owner
    get share_text_workout_path(workout), as: :json
    assert_response :success
    assert_equal native_text, response.parsed_body.fetch('text')

    outsider = bearer(credentials(users(:one)).fetch(:access_token))
    get share_path, headers: outsider
    assert_response :not_found
    patch notes_path, params: { workout_exercise: { session_notes: 'Other account' } }, as: :json, headers: outsider
    assert_response :not_found
    assert_equal 'Test tempo', exercise.reload.session_notes
  end

  test 'owner boundaries reject another user, private exercises and non-JSON mutations' do
    user = users(:system)
    credentials = credentials(user)
    header = bearer(credentials.fetch(:access_token))
    get '/api/v1/workouts'
    assert_response :unauthorized
    get "/api/v1/workouts/#{workouts(:one).id}", headers: header
    assert_response :not_found

    path = "/api/v1/workouts/#{workouts(:active_logging).id}/exercises"
    post path, params: { exercise_id: exercises(:one).id }, headers: header, as: :json
    assert_response :not_found
    post path, params: { exercise_id: exercises(:bench_press).id, machine_id: machines(:one).id }, headers: header, as: :json
    assert_response :not_found
    post path, params: { exercise_id: exercises(:bench_press).id }, headers: header
    assert_response :unsupported_media_type
    assert_difference('WorkoutExercise.count') do
      post path, params: { exercise_id: exercises(:bench_press).id }, headers: header, as: :json
      assert_response :created
    end
  end

  private

  def openapi
    JSONSchemer.openapi(YAML.safe_load_file(Rails.root.join('ios/openapi.yml')))
  end

  def bearer(token)
    { 'Authorization' => "Bearer #{token}", 'Accept' => 'application/json' }
  end

  def credentials(user)
    user.mobile_sessions.create!(expires_at: 1.day.from_now).issue
  end
end
