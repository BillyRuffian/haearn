class WorkoutShareText
  def self.call(workout)
    lines = []

    # Build header with date, location, and duration
    date_str = workout.started_at.strftime('%A, %B %-d, %Y')
    lines << "🏋️ #{date_str}"
    lines << "📍 #{workout.gym.name}" if workout.gym
    lines << "⏱️ #{workout.duration_minutes} min" if workout.finished_at
    lines << ''

    # Exercises grouped by block
    workout.workout_blocks.includes(workout_exercises: [ :exercise, :machine, :exercise_sets ]).order(:position).each do |block|
      block.workout_exercises.order(:position).each do |we|
        exercise_name = we.exercise&.name || 'Unknown Exercise'
        machine_suffix = we.machine ? " (#{we.machine.name})" : ''
        lines << "#{exercise_name}#{machine_suffix}"
        lines << "Session notes: #{we.session_notes}" if we.session_notes.present?

        we.exercise_sets.order(:position).each_with_index do |set, idx|
          set_line = format_set_text(set, idx + 1, workout.user.preferred_unit)
          lines << set_line
        end
        lines << ''
      end
    end

    # Notes
    if workout.notes.present?
      lines << "📝 Notes: #{workout.notes}"
      lines << ''
    end

    lines.join("\n").strip
  end

  # Formats a single set as human-readable text
  # Handles reps, time, and distance-based exercises
  # Converts weights to user's preferred unit
  def self.format_set_text(set, set_num, unit)
    details = []
    details << 'warmup' if set.is_warmup
    unless set.rpe.to_f.zero? && set.rir.to_i.zero?
      details << "RPE #{set.rpe.to_f}" if set.rpe.present?
      details << "RIR #{set.rir}" if set.rir.present?
    end
    details_tag = details.any? ? " (#{details.join(', ')})" : ''

    if set.weight_kg.present? && set.reps.present?
      weight = unit == 'lbs' ? (set.weight_kg * 2.20462).round(1) : set.weight_kg.round(1)
      "Set #{set_num}: #{set.reps} × #{weight}#{unit}#{details_tag}"
    elsif set.reps.present?
      "Set #{set_num}: #{set.reps} reps#{details_tag}"
    elsif set.duration_seconds.present?
      mins = set.duration_seconds / 60
      secs = set.duration_seconds % 60
      duration_str = mins > 0 ? "#{mins}m #{secs}s" : "#{secs}s"
      "Set #{set_num}: #{duration_str}#{details_tag}"
    elsif set.distance_meters.present?
      "Set #{set_num}: #{set.distance_meters}m#{details_tag}"
    else
      "Set #{set_num}: completed#{details_tag}"
    end
  end
  private_class_method :format_set_text
end
