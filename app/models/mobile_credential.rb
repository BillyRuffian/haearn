class MobileCredential < ApplicationRecord
  belongs_to :mobile_session

  TOKEN_PATTERN = /\A[A-Za-z0-9_-]{43}\z/

  def self.digest(token)
    OpenSSL::Digest::SHA256.hexdigest(token)
  end

  def self.access_session(token)
    access_credential(token)&.mobile_session
  end

  def self.access_credential(token)
    return unless token.is_a?(String) && TOKEN_PATTERN.match?(token)

    credential = includes(mobile_session: :user).find_by(access_digest: digest(token), rotated_at: nil)
    credential if credential&.current_access?
  end

  def current_access?
    rotated_at.nil? && access_expires_at&.future? && mobile_session.current?
  end

  def self.refresh(token)
    return unless token.is_a?(String) && TOKEN_PATTERN.match?(token)

    credential = find_by(refresh_digest: digest(token))
    return unless credential

    session = credential.mobile_session
    session.user.with_lock do
      session.reload
      next unless session.current?

      credential.reload
      if credential.rotated_at
        session.revoke
        next
      end

      credential.update!(rotated_at: Time.current)
      session.issue
    end
  end
end
