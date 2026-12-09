# frozen_string_literal: true

class ProgramCycleHistory
  PAGE_SIZE = 20

  def self.for_user(user)
    ProgramCycle.where(user_id: user.id, training_program_id: user.training_programs.select(:id))
  end

  def self.page(user, program_id: nil, before_id: nil)
    scope = for_user(user)
    scope = scope.where(training_program: user.training_programs.find(program_id)) if program_id
    if before_id
      anchor = scope.find(before_id)
      scope = scope.where('(program_cycles.starts_on, program_cycles.id) < (?, ?)', anchor.starts_on, anchor.id)
    end
    records = scope.includes(:training_program).order(starts_on: :desc, id: :desc).limit(PAGE_SIZE + 1).to_a
    cycles = records.first(PAGE_SIZE)
    { cycles: cycles.map { |cycle| overview(cycle) }, next_before_id: records.size > PAGE_SIZE ? cycles.last.id : nil }
  end

  def self.overview(cycle, schedule: nil)
    program = cycle.training_program
    ends_on = schedule&.fetch('ends_on') || cycle.closed_schedule&.fetch('ends_on')
    ends_on ||= cycle.ends_on.iso8601 if cycle.status == 'active'
    {
      id: cycle.id, program_id: program.id, program_name: cycle.closed_schedule&.fetch('program_name') || program.name,
      program_archived: program.archived?,
      status: cycle.status, starts_on: cycle.starts_on.iso8601, ends_on: ends_on, ended_on: cycle.ended_on&.iso8601
    }
  end

  def initialize(user:, cycle:, date: Date.current)
    @user = user
    @cycle = cycle
    @date = date
  end

  def detail(week: nil)
    schedule = @cycle.history_schedule
    calendar_rows = schedule&.fetch('sessions') || []
    executions = @cycle.program_session_executions
      .preload(workout: { workout_exercises: :exercise_sets })
      .reject { |execution| execution.workout && execution.workout.user_id != @user.id }
      .index_by(&:program_session_id)
    weeks = available_weeks(schedule, executions)
    week ||= default_week(weeks)
    return unless weeks.include?(week)

    rows = calendar_rows.index_by { |row| row.fetch('id') }
    executions.each_value { |execution| rows[execution.program_session_id] ||= execution_row(execution) }
    week_rows = rows.values.select { |row| week_of(row.fetch('scheduled_on')) == week }
      .sort_by { |row| row.values_at('scheduled_on', 'position', 'id') }
    {
      cycle: self.class.overview(@cycle, schedule: schedule),
      weeks: weeks, selected_week: week, unit: @user.preferred_unit,
      summary: summary(calendar_rows, executions, schedule.present?),
      sessions: week_rows.map { |row| entry(row, executions[row.fetch('id')]) }
    }
  end

  private

  def week_of(date)
    ((Date.iso8601(date) - @cycle.starts_on).to_i / 7) + 1
  end

  def available_weeks(schedule, executions)
    if schedule
      (1..week_of(schedule.fetch('ends_on'))).to_a
    else
      weeks = executions.values.map { |execution| week_of(execution.scheduled_on.iso8601) }.uniq.sort
      weeks.presence || [ 1 ]
    end
  end

  def default_week(weeks)
    reference = @cycle.ended_on || @date
    weeks.reverse.find { |week| week <= week_of(reference.iso8601) } || weeks.first
  end

  def summary(calendar_rows, executions, schedule_known)
    statuses = executions.values.group_by(&:status)
    completed = statuses.fetch('completed', [])
    cutoff = [ @date, @cycle.ended_on ].compact.min.iso8601
    due = calendar_rows.filter_map { |row| row.fetch('id') if row.fetch('scheduled_on') <= cutoff }
    completed_ids = completed.map(&:program_session_id).to_set
    adherence = completed.filter_map(&:adherence_score)
    {
      scheduled_count: schedule_known ? calendar_rows.size : nil,
      due_count: schedule_known ? due.size : nil,
      completion_rate: schedule_known ? ProgramCycle.completion_percentage(due, completed_ids) : nil,
      adherence_score: adherence.empty? ? nil : (adherence.sum.to_f / adherence.size).round,
      completed_count: completed.size,
      skipped_count: statuses.fetch('skipped', []).size,
      in_progress_count: statuses.fetch('in_progress', []).size
    }
  end

  def execution_row(execution)
    { 'id' => execution.program_session_id, 'scheduled_on' => execution.scheduled_on.iso8601, 'position' => 0 }
  end

  def entry(row, execution)
    { id: row.fetch('id'), scheduled_on: execution&.scheduled_on&.iso8601 || row.fetch('scheduled_on'),
      name: execution&.display_name || row.fetch('name'), template_name: execution&.workout_template_name || row.fetch('template_name'),
      status: execution&.status || unlogged_status(row.fetch('scheduled_on')), execution: execution_payload(execution) }
  end

  def unlogged_status(date)
    return 'not_reached' if @cycle.ended_on && date > @cycle.ended_on.iso8601
    return 'unlogged' if @cycle.ended_on || date < @date.iso8601

    'scheduled'
  end

  def execution_payload(execution)
    return unless execution

    {
      workout_id: execution.workout&.id, adherence_score: execution.adherence_score,
      prescribed_sets: execution.prescribed_sets, actual_sets: execution.actual_sets,
      prescribed_volume: @user.display_weight(execution.prescribed_volume_kg), actual_volume: @user.display_weight(execution.actual_volume_kg),
      volume_percent: execution.volume_percent, intensity_percent: execution.intensity_percent,
      skip_reason: execution.skip_reason, skip_notes: execution.skip_notes,
      adjustment_reason: execution.adjustment_reason, adjustment_notes: execution.adjustment_notes,
      exercises: execution.progress_rows.map do |row|
        { id: row.fetch('template_exercise_id'), name: row.fetch('exercise_name'), machine: row['machine_name'],
          target_sets: row.fetch('target_sets'), actual_sets: row.fetch('actual_sets'), target_reps: row['target_reps'],
          target_weight: @user.display_weight(row.fetch('target_weight_kg').to_d), notes: row['notes'] }
      end
    }
  end
end
