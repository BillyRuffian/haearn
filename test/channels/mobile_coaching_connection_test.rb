require 'test_helper'

class MobileCoachingConnectionTest < ActionCable::Connection::TestCase
  tests ApplicationCable::Connection

  test 'authenticates a mobile bearer only on the coaching endpoint' do
    user = users(:system)
    session = user.mobile_sessions.create!(expires_at: 1.day.from_now)
    headers = { 'Authorization' => "Bearer #{session.issue.fetch(:access_token)}" }
    connect '/api/v1/coaching-events', headers: headers
    assert_equal user.id, connection.current_user.id
    assert_equal session.mobile_credentials.sole.id, connection.mobile_credential_id

    assert_reject_connection { connect '/cable', headers: headers }
    session.revoke
    assert_reject_connection { connect '/api/v1/coaching-events', headers: headers }
  end

  test 'the coaching endpoint requires a bearer even with a valid browser session' do
    user = users(:system)
    cookies.signed[:session_id] = user.sessions.create!.id
    assert_reject_connection { connect '/api/v1/coaching-events' }
    connect '/cable'
    assert_equal user.id, connection.current_user.id
    assert_nil connection.mobile_credential_id
  end
end
