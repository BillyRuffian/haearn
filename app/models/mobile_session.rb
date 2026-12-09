class MobileSession < ApplicationRecord
  belongs_to :user
  has_many :mobile_credentials, dependent: :delete_all
  has_one :mobile_push_registration, dependent: :destroy

  LIFETIME = 30.days

  def current?
    revoked_at.nil? && expires_at.future? && user.active?
  end

  def revoke
    update!(revoked_at: Time.current) unless revoked_at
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
