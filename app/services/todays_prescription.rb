class TodaysPrescription
  StartResult = Data.define(:workout, :created)

  class WorkoutConflict < StandardError
    attr_reader :workout

    def initialize(workout, message)
      @workout = workout
      super(message)
    end
  end

  def initialize(user:, date: Date.current)
    @user = user
    @date = date
  end

  def start(session_id, attributes)
    with_session(session_id) do |cycle, session|
      execution = execution_for(cycle, session)
      next StartResult.new(workout: execution.workout, created: false) if execution.workout

      if (active = @user.active_workout)
        raise WorkoutConflict.new(active, 'Finish the active workout before starting today’s prescription.')
      end

      gym = @user.gyms.find(attributes[:gym_id].presence || @user.default_gym_id)
      execution.assign_attributes(
        status: 'in_progress', skip_reason: nil, skip_notes: nil, completed_at: nil,
        volume_percent: attributes[:volume_percent].presence || session.volume_percent,
        intensity_percent: attributes[:intensity_percent].presence || session.intensity_percent,
        adjustment_reason: attributes[:adjustment_reason].presence, adjustment_notes: attributes[:adjustment_notes].presence
      )
      save_prescription(execution)
      workout = WorkoutTemplateInstantiator.new(user: @user, workout_template: session.workout_template, gym: gym,
        program_session_execution: execution).call
      StartResult.new(workout: workout, created: true)
    end
  end

  def skip(session_id, attributes)
    with_session(session_id) do |cycle, session|
      execution = execution_for(cycle, session)
      if execution.workout
        raise WorkoutConflict.new(execution.workout, 'A workout already exists for this prescription.')
      end

      execution.assign_attributes(status: 'skipped', skip_reason: attributes[:skip_reason],
        skip_notes: attributes[:skip_notes], completed_at: Time.current)
      save_prescription(execution)
      session
    end
  end

  def restore(session_id)
    with_session(session_id) do |cycle, session|
      cycle.program_session_executions.find_by!(program_session: session, status: 'skipped').destroy!
      session
    end
  end

  private

  def with_session(session_id)
    @user.with_lock do
      cycle = @user.active_program_cycle
      raise ActiveRecord::RecordNotFound unless cycle

      session = cycle.scheduled_sessions_on(@date).find(session_id)
      yield cycle, session
    end
  end

  def execution_for(cycle, session)
    cycle.program_session_executions.find_or_initialize_by(program_session: session) do |execution|
      execution.scheduled_on = cycle.scheduled_on(session)
      execution.volume_percent = session.volume_percent
      execution.intensity_percent = session.intensity_percent
      execution.session_name = session.display_name
      execution.workout_template_name = session.workout_template.name
    end
  end

  def save_prescription(execution)
    prescription = ProgramPrescription.new(program_session: execution.program_session,
      volume_percent: execution.volume_percent, intensity_percent: execution.intensity_percent)
    execution.assign_attributes(prescription: prescription.rows, prescribed_sets: prescription.prescribed_sets,
      prescribed_volume_kg: prescription.prescribed_volume_kg)
    execution.save!
  end
end
