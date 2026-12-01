class WorkoutTemplateFromSession
  def self.build(source_workout, name: nil, description: nil)
    template = WorkoutTemplate.new(
      user: source_workout.user,
      name: name || "#{source_workout.gym&.name || 'Workout'} - #{source_workout.started_at.strftime('%b %d')}",
      description: description
    )

    # Copy workout structure to template
    source_workout.workout_blocks.ordered.each do |block|
      template_block = template.template_blocks.build(
        position: block.position,
        rest_seconds: block.rest_seconds
      )

      block.workout_exercises.each do |we|
        set_targets = template_set_targets(we)

        template_block.template_exercises.build(
          exercise: we.exercise,
          machine: we.machine,
          persistent_notes: we.persistent_notes,
          target_sets: set_targets[:target_sets],
          target_reps: set_targets[:target_reps],
          target_weight_kg: set_targets[:target_weight_kg]
        )
      end
    end

    template
  end

  def self.template_set_targets(workout_exercise)
    working_sets = workout_exercise.exercise_sets.select { |set| set.is_warmup == false }
    {
      target_sets: working_sets.size.nonzero?,
      target_reps: averaged_value(working_sets.filter_map(&:reps), scale: 0)&.to_i,
      target_weight_kg: averaged_value(working_sets.filter_map(&:weight_kg), scale: 2)
    }
  end

  def self.averaged_value(values, scale:)
    return nil if values.empty?

    total = values.reduce(BigDecimal('0')) { |sum, value| sum + BigDecimal(value.to_s) }
    average = total / BigDecimal(values.size.to_s)
    average.round(scale)
  end

  private_class_method :template_set_targets, :averaged_value
end
