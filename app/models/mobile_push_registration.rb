# frozen_string_literal: true

class MobilePushRegistration < ApplicationRecord
  ENVIRONMENTS = %w[development production].freeze
  # APNs tokens vary in length. Accept bytes encoded as lowercase hexadecimal.
  TOKEN_PATTERN = /\A(?:[0-9a-f]{2}){16,256}\z/
  CIPHER = 'aes-256-gcm'
  KEY_SALT = 'haearn-mobile-push-device-token-v1'

  belongs_to :mobile_session

  scope :current, -> {
    joins(:mobile_session).where(mobile_sessions: { revoked_at: nil })
      .where('mobile_sessions.expires_at > ?', Time.current)
  }

  def self.register!(session:, token:, environment:)
    digest = OpenSSL::Digest::SHA256.hexdigest(token)
    session.user.with_lock do
      next unless session.reload.current?

      where(environment: environment, token_digest: digest).where.not(mobile_session_id: session.id).delete_all
      registration = find_or_initialize_by(mobile_session: session)
      if registration.environment != environment || registration.token_digest != digest
        registration.assign_attributes(environment: environment, token_digest: digest, binding: SecureRandom.uuid)
      end
      registration.encrypted_token = encryptor.encrypt_and_sign(token)
      registration.save!
      registration
    end
  end

  def device_token
    self.class.encryptor.decrypt_and_verify(encrypted_token)
  end

  def self.encryptor
    key = Rails.application.key_generator.generate_key(KEY_SALT, ActiveSupport::MessageEncryptor.key_len(CIPHER))
    ActiveSupport::MessageEncryptor.new(key, cipher: CIPHER, serializer: :json)
  end
end
