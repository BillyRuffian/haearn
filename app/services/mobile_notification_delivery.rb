# frozen_string_literal: true

class MobileNotificationDelivery
  MAX_ATTEMPTS = 3

  def initialize(notification, client_for: ApnsClient.method(:for), sleeper: ->(seconds) { sleep(seconds) })
    @notification = notification
    @client_for = client_for
    @sleeper = sleeper
    @clients = {}
  end

  def call
    MobilePushRegistration.current.where(mobile_sessions: { user_id: @notification.user_id })
      .includes(mobile_session: :user).find_each { |registration| deliver(registration) }
  end

  private

  def deliver(registration)
    binding = registration.binding
    client = @clients.fetch(registration.environment) do |environment|
      @clients[environment] = @client_for.call(environment)
    end
    return unless client

    MAX_ATTEMPTS.times do |attempt|
      # Recheck revocation, rotation and preferences immediately before each attempt.
      registration.reload
      return unless registration.binding == binding
      user = registration.mobile_session.user
      return unless registration.mobile_session.current? && user.push_enabled_for?(@notification.kind)
      return if @notification.reload.read? || AppPresence.visible_for?(user)
      return if @notification.kind == 'rest_timer' && @notification.created_at < 1.minute.ago

      result = client.send_alert(device_token: registration.device_token, payload: payload(registration),
        collapse_id: "haearn-#{@notification.id}")
      return if result.status == 200

      if invalid_registration?(result, registration)
        MobilePushRegistration.where(id: registration.id, binding: registration.binding, updated_at: registration.updated_at).delete_all
        return
      end
      retryable = result.status.nil? || result.status == 429 || result.status >= 500
      break unless retryable && attempt < MAX_ATTEMPTS - 1

      @sleeper.call(0.25 * (2**attempt))
    end
    Rails.logger.warn("APNs delivery failed registration_id=#{registration.id} notification_id=#{@notification.id}")
  rescue ActiveRecord::RecordNotFound
    # The installation or event was deleted during delivery.
  rescue ActiveSupport::MessageEncryptor::InvalidMessage
    Rails.logger.warn("APNs registration could not be decrypted registration_id=#{registration.id}")
  end

  def invalid_registration?(result, registration)
    return true if result.status == 400 && result.reason == 'BadDeviceToken'
    return false unless result.status == 410

    !result.invalidated_at.is_a?(Integer) || result.invalidated_at >= (registration.updated_at.to_f * 1_000).floor
  end

  def payload(registration)
    body = @notification.kind == 'rest_timer' ? 'Your rest timer has ended.' : 'Open Haearn to view your alert.'
    { aps: { alert: { title: 'Haearn', body: body }, sound: 'default' },
      haearn: { notification_id: @notification.id, binding: registration.binding, kind: @notification.kind } }
  end
end
