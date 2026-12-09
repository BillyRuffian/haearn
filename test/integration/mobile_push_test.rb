require 'test_helper'

class MobilePushTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  PATH = '/api/v1/notifications/installation'
  TOKEN = 'ab' * 32

  test 'registers one encrypted installation per session and revokes it on sign-out' do
    session, headers = authorize(users(:one))
    put PATH, params: body, as: :json
    assert_response :unauthorized
    put PATH, params: body(token: 'not-hex'), headers: headers, as: :json
    assert_response :bad_request
    put PATH, params: body(environment: 'other'), headers: headers, as: :json
    assert_response :bad_request
    put PATH, params: body, headers: headers
    assert_response :unsupported_media_type

    assert_difference 'MobilePushRegistration.count', 1 do
      put PATH, params: body, headers: headers, as: :json
      assert_response :ok
    end
    assert_equal 'no-store', response.headers['Cache-Control']
    original_binding = response.parsed_body.fetch('binding')
    registration = session.mobile_push_registration
    assert_equal TOKEN, registration.device_token
    refute_includes registration.encrypted_token, TOKEN
    assert_equal OpenSSL::Digest::SHA256.hexdigest(TOKEN), registration.token_digest
    assert_equal [ 'binding' ], response.parsed_body.keys

    assert_no_difference 'MobilePushRegistration.count' do
      put PATH, params: body, headers: headers, as: :json
      assert_response :ok
      assert_equal original_binding, response.parsed_body.fetch('binding')
    end
    put PATH, params: body(token: 'c5' * 32), headers: headers, as: :json
    assert_response :ok
    assert_not_equal original_binding, response.parsed_body.fetch('binding')
    delete '/api/v1/session', headers: headers
    assert_response :no_content
    assert_nil session.reload.mobile_push_registration
    put PATH, params: body, headers: headers, as: :json
    assert_response :unauthorized
  end

  test 'a device token moves to the new signed-in account and stale sessions cannot remove it' do
    first, first_headers = authorize(users(:one))
    next_user = users(:two)
    second, second_headers = authorize(next_user)
    put PATH, params: body, headers: first_headers, as: :json
    assert_response :ok
    first_binding = response.parsed_body.fetch('binding')
    put PATH, params: body, headers: second_headers, as: :json
    assert_response :ok
    assert_not_equal first_binding, response.parsed_body.fetch('binding')
    assert_nil first.reload.mobile_push_registration

    delete PATH, headers: first_headers
    assert_response :no_content
    assert_equal TOKEN, second.reload.mobile_push_registration.device_token
    next_user.update!(password: 'replacement-password')
    assert_nil second.reload.mobile_push_registration
  end

  test 'a notification tap resolves its exact owned review without marking it read' do
    workout = workouts(:previous_logging)
    analysis = workout.workout_analyses.create!(status: 'completed', request_key: SecureRandom.uuid,
      model: 'fixture', prompt_version: 'fixture', workout_finished_at: workout.finished_at)
    notification = AiAnalysisNotificationService.record!(analysis)
    path = "/api/v1/notifications/#{notification.id}"
    get path
    assert_response :unauthorized
    _, stranger = authorize(users(:two))
    get path, headers: stranger
    assert_response :not_found
    _, owner = authorize(workout.user)
    get path, headers: owner
    assert_response :ok
    payload = response.parsed_body
    assert_equal [ notification.id, workout.id, analysis.id, false ],
      payload.values_at('id', 'workout_id', 'analysis_id', 'read')
    assert_nil notification.reload.read_at
    schema = JSONSchemer.openapi(YAML.safe_load_file(Rails.root.join('ios/openapi.yml'))).schema('MobileNotificationDetail')
    assert schema.valid?(payload), schema.validate(payload).first.inspect
  end

  test 'web rest events enqueue one mobile alert unless push was suppressed' do
    sign_in_as users(:system)
    time = (Time.current.to_f * 1_000).to_i
    assert_enqueued_jobs 1, only: DeliverMobileNotificationJob do
      2.times do
        post rest_timer_expired_notifications_path, params: { completed_at_ms: time }, as: :json
        assert_response :ok
      end
    end
    assert_no_enqueued_jobs only: DeliverMobileNotificationJob do
      post rest_timer_expired_notifications_path, params: { completed_at_ms: time + 1, suppress_push: true }, as: :json
      assert_response :ok
    end
  end

  private

  def body(token: TOKEN, environment: 'development')
    { registration: { device_token: token, environment: environment } }
  end

  def authorize(user)
    session = user.mobile_sessions.create!(expires_at: 1.day.from_now)
    [ session, { 'Authorization' => "Bearer #{session.issue.fetch(:access_token)}" } ]
  end
end
