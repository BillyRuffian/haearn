module Api
  module V1
    class TodayController < BaseController
      rescue_from TodaysPrescription::WorkoutConflict do
        render_error(:conflict, 'active_workout_conflict')
      end

      def show
        cycle = mobile_user.active_program_cycle
        return render json: { date: Date.current.iso8601, program_name: nil, sessions: [] } unless cycle

        sessions = cycle.scheduled_sessions_on(Date.current).to_a
        executions = cycle.program_session_executions.where(program_session: sessions)
          .includes(workout: { workout_exercises: :exercise_sets }).index_by(&:program_session_id)
        render json: {
          date: Date.current.iso8601, program_name: cycle.training_program.name, cycle_id: cycle.id,
          sessions: sessions.map { |session| serialize_scheduled(session, executions[session.id]) }
        }
      end

      def start
        attributes = params.expect(execution: %i[gym_id volume_percent intensity_percent adjustment_reason adjustment_notes])
        result = prescription.start(params[:session_id], attributes)
        render json: { workout_id: result.workout.id }
      end

      def skip
        attributes = params.expect(execution: %i[skip_reason skip_notes])
        prescription.skip(params[:session_id], attributes)
        head :no_content
      end

      def restore
        prescription.restore(params[:session_id])
        head :no_content
      end

      private

      def prescription
        TodaysPrescription.new(user: mobile_user)
      end

      def serialize_scheduled(session, execution)
        rows = execution&.prescription || ProgramPrescription.new(program_session: session).rows
        PlanningPayload.session(session).merge(
          status: execution&.status || 'scheduled', workout_id: execution&.workout&.id,
          adherence_score: execution&.adherence_score, skip_reason: execution&.skip_reason, prescription: rows
        )
      end
    end
  end
end
