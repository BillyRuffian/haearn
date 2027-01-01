class AiCreditAlertJob < ApplicationJob
  queue_as :default

  def perform
    monitor = AiCreditMonitor.current
    return unless monitor.alert

    User.active.admins.find_each do |admin|
      claim = monitor.claim_for(admin.id)
      next unless claim

      AiCreditMailer.warning(admin.id, *claim).deliver_now
    rescue StandardError => error
      # An SMTP failure may follow acceptance. Keep the claim and check mail logs.
      Rails.logger.error("AI credit alert delivery uncertain for admin #{admin.id} (#{error.class.name})")
    end
  end
end
