# frozen_string_literal: true

class ExerciseHistory
  ORDER = 'workouts.started_at DESC, workouts.id DESC, COALESCE(workout_blocks.position, 0), ' \
    'COALESCE(workout_exercises.position, 0), workout_exercises.id'

  def initialize(user:, exercise:)
    @user = user
    @exercise = exercise
  end

  def entries
    @user.workout_exercises.with_recorded_sets.where(exercise_id: @exercise.id)
      .joins(workout_block: :workout).reorder(Arel.sql(ORDER))
  end

  def self.working_sets(entry)
    entry.exercise_sets.reject(&:is_warmup)
  end

  def self.volume(sets)
    sets.sum { |set| (set.weight_kg || 0) * (set.reps || 0) }
  end

  def self.trend(sets)
    # The history chart uses Epley; the record card uses PrCalculator's multi-formula estimate.
    best_set = sets.select { |set| set.reps.to_i.positive? && set.weight_kg.to_f.positive? }
      .max_by { |set| set.weight_kg * (1 + set.reps / 30.0) }
    {
      weight_kg: sets.filter_map(&:weight_kg).max || 0,
      volume_kg: volume(sets),
      e1rm_kg: best_set && best_set.weight_kg * (1 + best_set.reps / 30.0),
      estimated_from: best_set
    }
  end
end
