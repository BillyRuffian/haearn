module Api
  module V1
    class BodyMetricsController < BaseController
      MEASUREMENTS = %i[chest_cm waist_cm hips_cm left_arm_cm right_arm_cm left_leg_cm right_leg_cm].freeze
      NUMBERS = [ :weight, *MEASUREMENTS ].freeze

      before_action :find_metric, only: %i[update destroy]

      def index
        entries = mobile_user.body_metrics.ordered.order(id: :desc).limit(100)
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

      private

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
          weight: WeightConverter.from_kg(metric.weight_kg, mobile_user.preferred_unit))
      end
    end
  end
end
