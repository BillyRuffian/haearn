class AiCreditMonitor < ApplicationRecord
  MICROS = 1_000_000

  def self.current
    find_or_create_by!(id: 1)
  end

  def self.record(model: nil, response: nil, billing_error: nil)
    monitor = current
    cost = estimate(model, response) if response
    monitor.with_lock do
      if billing_error
        monitor.update!(billing_error: billing_error)
      else
        monitor.claims = monitor.claims.except('billing')
        monitor.billing_error = nil
        if monitor.calibrated_at
          if cost
            monitor.remaining_micros = [ monitor.remaining_micros - (cost * MICROS).ceil, 0 ].max
          else
            monitor.incomplete = true
          end
        end
        monitor.save!
      end
    end
  rescue StandardError => error
    # Accounting must never turn a paid response into a retry.
    Rails.logger.warn("AI credit monitor unavailable (#{error.class.name})")
  end

  def self.estimate(model, response)
    usage = Ai::StructuredResponse.new(response).metadata[:token_usage]
    return unless usage

    input = usage['input_tokens']
    output = usage['output_tokens']
    cached = usage.dig('input_tokens_details', 'cached_tokens') || 0
    return unless [ input, output, cached ].all? { |n| n.is_a?(Integer) && n >= 0 } && cached <= input

    Ai::TokenPricing.estimate(model: model, input_tokens: input, output_tokens: output,
      cached_tokens: cached, tier: usage['service_tier'])
  end
  private_class_method :estimate

  def calibrate!(balance, threshold)
    unless [ balance, threshold ].all? { |value| value.is_a?(String) && value.match?(/\A\d{1,7}(?:\.\d{1,2})?\z/) } && threshold.to_d.positive?
      raise ActionController::BadRequest
    end

    with_lock do
      update!(remaining_micros: (balance.to_d * MICROS).to_i, threshold_cents: (threshold.to_d * 100).to_i,
        calibrated_at: Time.current, incomplete: false, claims: {}, billing_error: nil)
    end
  end

  def remaining_usd
    remaining_micros&.fdiv(MICROS)
  end

  def threshold_usd
    threshold_cents.fdiv(100)
  end

  def alert
    return 'billing' if billing_error
    return unless calibrated_at
    return 'low' if remaining_micros <= threshold_cents * 10_000

    'incomplete' if incomplete?
  end

  def claim_for(user_id)
    with_lock do
      kind = alert
      next unless kind

      recipients = claims.fetch(kind, {})
      next if recipients.key?(user_id.to_s)

      token = SecureRandom.uuid
      update!(claims: claims.merge(kind => recipients.merge(user_id.to_s => token)))
      [ kind, token ]
    end
  end
end
