class MobileAccountChallenge < ApplicationRecord
  belongs_to :user, optional: true

  def self.issue(purpose:, email:, user: nil)
    scope = where(purpose: purpose, email_address: email)
    transaction do
      next if scope.where(created_at: MobileSignInChallenge::DELIVERY_INTERVAL.ago..).exists?

      scope.where(user_id: user&.id, consumed_at: nil).update_all(consumed_at: Time.current)
      create!(purpose: purpose, email_address: email, user: user, public_id: SecureRandom.uuid, expires_at: MobileSignInChallenge::EXPIRY.from_now)
    end
  end

  def self.code_for(public_id)
    key = Rails.application.key_generator.generate_key('haearn-mobile-account-code-v1', 32)
    digest = OpenSSL::HMAC.digest('SHA256', key, public_id)
    format('%08d', digest.unpack1('Q>') % 100_000_000)
  end

  def current?
    consumed_at.nil? && expires_at.future? && attempts < MobileSignInChallenge::MAX_ATTEMPTS
  end

  def redeem(code)
    with_lock do
      next false unless current?
      unless code.is_a?(String) && MobileSignInChallenge::CODE_PATTERN.match?(code) &&
        ActiveSupport::SecurityUtils.secure_compare(self.class.code_for(public_id), code)
        increment!(:attempts)
        next false
      end

      next false unless yield

      update!(consumed_at: Time.current)
      true
    end
  end
end
