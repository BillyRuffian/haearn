class PlanningPayload
  def self.session(session)
    {
      id: session.id, name: session.name, display_name: session.display_name, notes: session.notes,
      week_number: session.week_number, weekday: session.weekday, workout_template_id: session.workout_template_id,
      template_name: session.workout_template.name, volume_percent: session.volume_percent.to_f,
      intensity_percent: session.intensity_percent.to_f
    }
  end

  def self.cycle(cycle)
    {
      id: cycle.id, starts_on: cycle.starts_on.iso8601, ends_on: cycle.ends_on.iso8601, status: cycle.status,
      completion_rate: cycle.completion_rate, adherence_score: cycle.adherence_score
    }
  end
end
