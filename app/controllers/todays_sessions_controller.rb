class TodaysSessionsController < ApplicationController
  before_action :set_active_cycle
  before_action :require_scheduled_session, only: %i[start skip restore]

  def show
    @date = Date.current
    @gyms = Current.user.gyms.ordered
    return unless @program_cycle

    @program_sessions = @program_cycle.scheduled_sessions_on(@date)
    @prescriptions = @program_sessions.index_with do |program_session|
      ProgramPrescription.new(program_session: program_session).rows
    end
    @executions = @program_cycle.program_session_executions
      .where(program_session_id: @program_sessions.map(&:id))
      .includes(workout: { workout_exercises: :exercise_sets })
      .index_by(&:program_session_id)
  end

  def start
    result = prescription.start(params[:program_session_id], start_params)
    return redirect_to result.workout unless result.created

    redirect_to result.workout, notice: "Started #{result.workout.program_session_execution.program_session.display_name}."
  rescue TodaysPrescription::WorkoutConflict => error
    redirect_to error.workout, alert: error.message
  rescue ActiveRecord::RecordInvalid => error
    redirect_to today_session_path, alert: error.record.errors.full_messages.to_sentence
  rescue ActiveRecord::RecordNotFound
    redirect_to today_session_path, alert: 'Select one of your gyms before starting.'
  end

  def skip
    session = prescription.skip(params[:program_session_id], skip_params)
    redirect_to today_session_path, notice: "Skipped #{session.display_name}."
  rescue TodaysPrescription::WorkoutConflict => error
    redirect_to error.workout, alert: error.message
  rescue ActiveRecord::RecordInvalid => error
    redirect_to today_session_path, alert: error.record.errors.full_messages.to_sentence
  end

  def restore
    session = prescription.restore(params[:program_session_id])
    redirect_to today_session_path, notice: "Restored #{session.display_name}."
  end

  private

  def set_active_cycle
    @program_cycle = Current.user.active_program_cycle
  end

  def require_scheduled_session
    raise ActiveRecord::RecordNotFound unless @program_cycle

    @program_cycle.scheduled_sessions_on(Date.current).find(params[:program_session_id])
  end

  def prescription
    TodaysPrescription.new(user: Current.user)
  end

  def start_params
    params.fetch(:program_session_execution, ActionController::Parameters.new).permit(
      :gym_id,
      :volume_percent,
      :intensity_percent,
      :adjustment_reason,
      :adjustment_notes
    )
  end

  def skip_params
    params.require(:program_session_execution).permit(:skip_reason, :skip_notes)
  end
end
