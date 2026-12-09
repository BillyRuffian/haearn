# frozen_string_literal: true

class ApnsClient
  HOSTS = {
    'development' => 'https://api.sandbox.push.apple.com',
    'production' => 'https://api.push.apple.com'
  }.freeze
  TOPIC = 'com.haearn.ios'
  Result = Data.define(:status, :reason, :invalidated_at)

  def self.for(environment)
    host = HOSTS[environment]
    return unless host

    config = Rails.application.credentials.dig(:apns, environment.to_sym) ||
      Rails.application.encrypted('storage/apns.yml.enc').dig(:apns, environment.to_sym)
    return unless config.is_a?(Hash)

    team_id, key_id, private_key = config.values_at(:team_id, :key_id, :private_key)
    return unless team_id.to_s.match?(/\A[A-Z0-9]{10}\z/) && key_id.to_s.match?(/\A[A-Z0-9]{10}\z/) && private_key.present?

    key = OpenSSL::PKey.read(private_key)
    return unless key.is_a?(OpenSSL::PKey::EC) && key.private? && key.group.curve_name == 'prime256v1'

    new(host: host, team_id: team_id, key_id: key_id, key: key)
  rescue OpenSSL::OpenSSLError, ArgumentError, TypeError, ActiveSupport::EncryptedFile::MissingKeyError,
         ActiveSupport::EncryptedConfiguration::InvalidContentError, ActiveSupport::EncryptedConfiguration::InvalidKeyError,
         ActiveSupport::MessageEncryptor::InvalidMessage
    Rails.logger.warn('APNs signing configuration is invalid')
    nil
  end

  def initialize(host:, team_id:, key_id:, key:, transport: nil)
    @host = host
    @team_id = team_id
    @key_id = key_id
    @key = key
    @transport = transport || HTTPX.with(ssl: { min_version: OpenSSL::SSL::TLS1_2_VERSION },
      timeout: { connect_timeout: 3, operation_timeout: 5, request_timeout: 8 })
  end

  def send_alert(device_token:, payload:, collapse_id:)
    raise ArgumentError, 'Invalid APNs token' unless device_token.match?(MobilePushRegistration::TOKEN_PATTERN)

    response = @transport.post("#{@host}/3/device/#{device_token}", json: payload, headers: {
      'authorization' => "bearer #{provider_token}", 'apns-topic' => TOPIC,
      'apns-push-type' => 'alert', 'apns-priority' => '10', 'apns-expiration' => '0',
      'apns-collapse-id' => collapse_id
    })
    return Result.new(status: nil, reason: 'transport_error', invalidated_at: nil) if response.is_a?(HTTPX::ErrorResponse)
    return Result.new(status: nil, reason: 'invalid_protocol', invalidated_at: nil) unless response.version == '2.0'
    return Result.new(status: 200, reason: nil, invalidated_at: nil) if response.status == 200

    error = JSON.parse(response.body.to_s)
    error = {} unless error.is_a?(Hash)
    Result.new(status: response.status, reason: error['reason'], invalidated_at: error['timestamp'])
  rescue JSON::ParserError
    Result.new(status: response.status, reason: nil, invalidated_at: nil)
  end

  private

  def provider_token
    now = Time.current.to_i
    if !@issued_at || now - @issued_at >= 45.minutes
      @provider_token = JWT.encode({ iss: @team_id, iat: now }, @key, 'ES256', { kid: @key_id })
      @issued_at = now
    end
    @provider_token
  end
end
