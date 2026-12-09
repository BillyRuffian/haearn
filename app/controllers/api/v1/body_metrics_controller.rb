module Api
  module V1
    class BodyMetricsController < BaseController
      MEASUREMENTS = %i[chest_cm waist_cm hips_cm left_arm_cm right_arm_cm left_leg_cm right_leg_cm].freeze
      NUMBERS = [ :weight, *MEASUREMENTS ].freeze
      APPLE_HEALTH_UUID = /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i
      APPLE_HEALTH_BATCH_SIZE = 100

      before_action :find_metric, only: %i[update destroy]

      def index
        entries = mobile_user.body_metrics.includes(:apple_health_weight_import).ordered.order(id: :desc).limit(100)
        render json: { unit: mobile_user.preferred_unit, entries: entries.map { |entry| payload(entry) } }
      end

      def create
        metric = mobile_user.body_metrics.build
        save_metric(metric, :created)
      end

      def update
        save_metric(@metric, :ok)
      end

      def destroy
        @metric.destroy!
        head :no_content
      end

      def import_apple_health
        account_id, weights = params.expect(:account_id, apple_health_weights: [ [ :sample_id, :kilograms, :measured_at ] ])
        return render_error(:not_found, 'not_found') unless account_id == mobile_user.id
        return render_error(:bad_request, 'invalid_request') unless (1..APPLE_HEALTH_BATCH_SIZE).cover?(weights.size)

        samples = weights.map { |weight| apple_health_sample(weight, account_id) }
        return render_error(:bad_request, 'invalid_request') if samples.any?(&:nil?)

        imported = mobile_user.with_lock do
          receipts = mobile_user.apple_health_weight_imports
          recorded = receipts.where(sample_digest: samples.pluck(:digest)).pluck(:sample_digest).to_set
          samples.count do |sample|
            next false unless recorded.add?(sample[:digest])

            metric = mobile_user.body_metrics.create!(measured_at: sample[:measured_at], weight_kg: sample[:kilograms])
            receipts.create!(sample_digest: sample[:digest], body_metric: metric)
            true
          end
        end
        render json: { imported: imported }
      end

      private

      def apple_health_sample(input, account_id)
        sample_id, kilograms, measured_at = input.values_at(:sample_id, :kilograms, :measured_at)
        return unless sample_id.is_a?(String) && APPLE_HEALTH_UUID.match?(sample_id)
        return unless kilograms.is_a?(Numeric) && kilograms.finite? && kilograms.positive? && kilograms < 500
        return unless measured_at.is_a?(String)

        digest = Digest::SHA256.hexdigest("#{account_id}:#{sample_id.downcase}")
        { digest: digest, kilograms: kilograms, measured_at: Time.iso8601(measured_at) }
      rescue ArgumentError
        nil
      end

      def find_metric
        @metric = mobile_user.body_metrics.find(params[:id])
      end

      def save_metric(metric, status)
        input = params.expect(body_metric: [ :measured_at, :notes, :weight_unit, *NUMBERS ])
        return render_error(:bad_request, 'invalid_request') unless valid_input?(input)

        metric.assign_attributes(input.except(:weight, :weight_unit, :measured_at))
        metric.measured_at = Time.iso8601(input[:measured_at])
        metric.weight_kg = WeightConverter.to_kg(input[:weight], input[:weight_unit]) if input.key?(:weight)
        metric.save!
        render json: payload(metric), status: status
      rescue ArgumentError
        render_error(:bad_request, 'invalid_request')
      end

      def valid_input?(input)
        return false unless input[:measured_at].is_a?(String) && (input[:notes].nil? || input[:notes].is_a?(String))
        return false if input[:weight] && !User::UNITS.include?(input[:weight_unit])

        NUMBERS.all? do |key|
          value = input[key]
          value.nil? || (value.is_a?(Numeric) && value.finite?)
        end
      end

      def payload(metric)
        values = MEASUREMENTS.index_with { |name| metric.public_send(name)&.to_f }
        values.merge(id: metric.id, measured_at: metric.measured_at.iso8601, notes: metric.notes,
          weight: WeightConverter.from_kg(metric.weight_kg, mobile_user.preferred_unit),
          from_apple_health: metric.apple_health_weight_import.present?)
      end
    end
  end
end
