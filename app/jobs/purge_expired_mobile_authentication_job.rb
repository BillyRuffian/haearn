class PurgeExpiredMobileAuthenticationJob < ApplicationJob
  def perform
    cutoff = 1.day.ago
    MobileAccountChallenge.where(expires_at: ..cutoff).in_batches.delete_all
    MobileSignInChallenge.where(expires_at: ..cutoff).in_batches.delete_all
    MobileSession.where(expires_at: ..cutoff).find_each(&:destroy!)
  end
end
