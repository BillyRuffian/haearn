module Api
  module V1
    class ProgramCyclesController < BaseController
      def index
        program_id = params[:program_id]
        before_id = params[:before_id]
        unless [ program_id, before_id ].all? { |id| id.nil? || (id.is_a?(String) && id.match?(/\A[1-9]\d{0,18}\z/)) }
          return render_error(:bad_request, 'invalid_request')
        end

        render json: ProgramCycleHistory.page(mobile_user, program_id: program_id, before_id: before_id)
      end

      def show
        cycle = ProgramCycleHistory.for_user(mobile_user).find(params[:id])
        week = params[:week]
        unless week.nil? || (week.is_a?(String) && week.match?(/\A[1-9]\d?\z/))
          return render_error(:bad_request, 'invalid_request')
        end

        detail = ProgramCycleHistory.new(user: mobile_user, cycle: cycle).detail(week: week&.to_i)
        return render_error(:bad_request, 'invalid_request') unless detail

        render json: detail
      end
    end
  end
end
