class MobileSignInMailer < ApplicationMailer
  around_deliver :redact_delivery

  def code
    challenge = params.fetch(:challenge)
    return unless challenge.current? && challenge.user.active?

    code = MobileSignInChallenge.code_for(challenge.public_id)
    mail(to: challenge.user.email_address, subject: 'Your Haearn sign-in code') do |format|
      format.text { render plain: "Your Haearn sign-in code is #{code}. It expires in 10 minutes." }
    end
  end

  private

  def redact_delivery(&deliver)
    if logger.respond_to?(:silence)
      logger.silence(Logger::WARN, &deliver)
    else
      deliver.call
    end
  end
end
