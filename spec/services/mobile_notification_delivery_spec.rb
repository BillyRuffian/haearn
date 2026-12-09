require 'rails_helper'

RSpec.describe MobileNotificationDelivery do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { users(:system) }
  let(:session) { user.mobile_sessions.create!(expires_at: 1.day.from_now) }
  let(:token) { '7f' * 32 }
  let!(:registration) { MobilePushRegistration.register!(session: session, token: token, environment: 'development') }
  let(:client) { instance_double(ApnsClient) }
  let(:notification) do
    user.notifications.create!(kind: 'rest_timer', title: 'Private gym', message: 'Private workout',
      dedupe_key: SecureRandom.uuid, metadata: { workout_id: workouts(:active_logging).id, notes: 'Private notes' })
  end

  def result(status, reason: nil, invalidated_at: nil)
    ApnsClient::Result.new(status: status, reason: reason, invalidated_at: invalidated_at)
  end

  def deliver
    described_class.new(notification, client_for: ->(environment) { client if environment == 'development' },
      sleeper: ->(_delay) { }).call
  end

  it 'retries transient errors, with private content kept in Haearn' do
    allow(client).to receive(:send_alert).and_return(result(503), result(200))
    deliver
    expect(client).to have_received(:send_alert).with(device_token: token, collapse_id: "haearn-#{notification.id}", payload: {
      aps: { alert: { title: 'Haearn', body: 'Your rest timer has ended.' }, sound: 'default' },
      haearn: { notification_id: notification.id, binding: registration.binding, kind: 'rest_timer' }
    }).twice
  end

  it 'does not retry an alert after revocation' do
    allow(client).to receive(:send_alert) { session.revoke; result(503) }
    deliver
    expect(client).to have_received(:send_alert).once
    expect(MobilePushRegistration.exists?(registration.id)).to be(false)
  end

  it 'prunes unregistered devices unless the token was registered after the invalidation' do
    allow(client).to receive(:send_alert).and_return(
      result(410, reason: 'Unregistered', invalidated_at: (10.minutes.ago.to_f * 1000).to_i),
      result(410, reason: 'Unregistered', invalidated_at: (Time.current.to_f * 1000).ceil)
    )
    deliver
    expect(MobilePushRegistration.exists?(registration.id)).to be(true)
    deliver
    expect(MobilePushRegistration.exists?(registration.id)).to be(false)
  end

  it 'honors disabled rest alerts, read events, foreground visibility and timer expiry' do
    allow(client).to receive(:send_alert)
    user.update!(notify_rest_timer_push: false)
    deliver
    user.update!(notify_rest_timer_push: true)
    notification.mark_read!
    deliver
    notification.update!(read_at: nil)
    AppPresence.report!(session: user.sessions.create!, client_id: SecureRandom.uuid, sequence: 1, visible: true)
    deliver
    travel 62.seconds { deliver }
    expect(client).not_to have_received(:send_alert)
  end
end
