class MobileSession < ApplicationRecord
  belongs_to :user
  has_many :mobile_credentials, dependent: :delete_all
  has_one :mobile_push_registration, dependent: :destroy

  LIFETIME = 30.days

  def current?
    revoked_at.nil? && expires_at.future? && user.active?
  end

  def approve_watch(challenge, refresh_token)
    return unless challenge.is_a?(String) && /\A[0-9a-f]{64}\z/.match?(challenge)
    return unless refresh_token.is_a?(String) && MobileCredential::TOKEN_PATTERN.match?(refresh_token)

    user.with_lock do
      reload
      next unless current?
      next unless mobile_credentials.exists?(refresh_digest: MobileCredential.digest(refresh_token), rotated_at: nil)

      code = SecureRandom.urlsafe_base64(32)
      update!(watch_grant_digest: MobileCredential.digest("#{code}:#{challenge}"), watch_grant_expires_at: 60.seconds.from_now)
      code
    end
  end

  def self.redeem_watch(code, verifier)
    return unless [ code, verifier ].all? { |value| value.is_a?(String) && MobileCredential::TOKEN_PATTERN.match?(value) }

    digest = MobileCredential.digest("#{code}:#{MobileCredential.digest(verifier)}")
    phone = find_by(watch_grant_digest: digest)
    return unless phone

    phone.user.with_lock do
      phone.reload
      next unless phone.current? && phone.watch_grant_expires_at&.future? && phone.watch_grant_digest == digest

      phone.update!(watch_grant_digest: nil, watch_grant_expires_at: nil)
      phone.user.mobile_sessions.create!(expires_at: LIFETIME.from_now).issue
    end
  rescue ActiveRecord::RecordNotFound
    nil
  end

  def revoke
    update!(revoked_at: Time.current, watch_grant_digest: nil, watch_grant_expires_at: nil) unless revoked_at
    MobilePushRegistration.where(mobile_session_id: id).delete_all
  end

  def issue
    access = SecureRandom.urlsafe_base64(32)
    refresh = SecureRandom.urlsafe_base64(32)
    mobile_credentials.create!(
      access_digest: MobileCredential.digest(access),
      refresh_digest: MobileCredential.digest(refresh),
      access_expires_at: 10.minutes.from_now
    )
    { access_token: access, refresh_token: refresh }
  end
end
