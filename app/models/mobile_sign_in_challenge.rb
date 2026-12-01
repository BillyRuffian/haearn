class MobileSignInChallenge < ApplicationRecord
  belongs_to :user

  EXPIRY = 10.minutes
  MAX_ATTEMPTS = 5
  DELIVERY_INTERVAL = 1.minute
  CODE_PATTERN = /\A[0-9]{8}\z/

  def self.issue(user)
    user.with_lock do
      next unless user.active?
      next if where(user: user, created_at: DELIVERY_INTERVAL.ago..).exists?

      where(user: user, consumed_at: nil).update_all(consumed_at: Time.current)
      create!(user: user, public_id: SecureRandom.uuid, expires_at: EXPIRY.from_now)
    end
  end

  def self.code_for(public_id)
    key = Rails.application.key_generator.generate_key('haearn-mobile-sign-in-code-v1', 32)
    digest = OpenSSL::HMAC.digest('SHA256', key, public_id)
    format('%08d', digest.unpack1('Q>') % 100_000_000)
  end

  def current?
    consumed_at.nil? && expires_at.future? && attempts < MAX_ATTEMPTS
  end

  def redeem(code)
    user.with_lock do
      reload
      next unless current? && user.active?

      unless code.is_a?(String) && CODE_PATTERN.match?(code) &&
          ActiveSupport::SecurityUtils.secure_compare(self.class.code_for(public_id), code)
        increment!(:attempts)
        next
      end

      update!(consumed_at: Time.current)
      user.mobile_sessions.create!(expires_at: MobileSession::LIFETIME.from_now).issue
    end
  end
end
