class AiCreditMailer < ApplicationMailer
  def warning(user_id, kind, token)
    admin = User.active.admins.find_by(id: user_id)
    monitor = AiCreditMonitor.current
    return unless admin && monitor.alert == kind && monitor.claims.dig(kind, user_id.to_s) == token

    subject, detail = case kind
    when 'low'
      [ 'AI credits running low',
        format('Estimated OpenAI credit remaining is $%.2f USD, at or below your $%.2f warning threshold.',
          monitor.remaining_usd, monitor.threshold_usd) ]
    when 'incomplete'
      [ 'Check AI credit balance', 'Haearn could not price an AI response. The remaining balance estimate may be too high.' ]
    when 'billing'
      [ 'AI coaching interrupted', monitor.billing_error == 'credit_balance_exhausted' ?
        'OpenAI reported that API credits are exhausted.' : 'OpenAI rejected a request because of a quota limit.' ]
    end

    mail(to: admin.email_address, subject: "Haearn — #{subject}", body: <<~TEXT)
      #{detail}

      Check the actual balance and limits in OpenAI Billing.
      https://platform.openai.com/settings/organization/billing/overview

      Haearn estimates spending from its own recorded usage. Other apps, credit expiry and pricing differences can affect the balance.
      After a top-up, enter the current balance in the Haearn admin dashboard under AI usage to reset alerts.
    TEXT
  end
end
