class WorkoutSetHistory
  def initialize(workout_exercise)
    @workout_exercise = workout_exercise
  end

  def previous_sets
    return ordered_session_sets(earlier_occurrence.exercise_sets) if earlier_occurrence

    ordered_session_sets(ExerciseSet.where(workout_exercise_id: finished_session_sources.select(:id)))
  end

  def seed_set
    current = ordered_session_sets(@workout_exercise.exercise_sets).load.last
    return current if current

    earlier_occurrence ? previous_sets.load.last : previous_sets.first
  end

  def earlier_in_workout?
    earlier_occurrence.present?
  end

  private

  def ordered_session_sets(exercise_sets)
    exercise_sets.reorder(:position, Arel.sql('COALESCE(completed_at, created_at) ASC'), :created_at)
  end

  def earlier_occurrence
    return @earlier_occurrence if defined?(@earlier_occurrence)

    workout_exercise = @workout_exercise
    @earlier_occurrence = workout_exercise.workout.workout_exercises
      .with_recorded_sets
      .joins(:workout_block)
      .where(exercise_id: workout_exercise.exercise_id, machine_id: workout_exercise.machine_id)
      .where.not(id: workout_exercise.id)
      .where(
        'workout_blocks.position < :block_position OR (workout_blocks.position = :block_position AND workout_exercises.position < :exercise_position)',
        block_position: workout_exercise.workout_block.position,
        exercise_position: workout_exercise.position
      )
      .order(Arel.sql('workout_blocks.position DESC, workout_exercises.position DESC'))
      .first
  end

  def finished_session_sources
    workout_exercise = @workout_exercise
    user = workout_exercise.workout.user
    matching_history = user.workout_exercises
      .with_recorded_sets
      .joins(workout_block: :workout)
      .where(exercise_id: workout_exercise.exercise_id, machine_id: workout_exercise.machine_id)
      .where.not(workouts: { id: workout_exercise.workout.id })
      .where.not(workouts: { finished_at: nil })

    latest_workout_id = matching_history
      .reorder(Arel.sql('workouts.started_at DESC, workouts.finished_at DESC, workout_blocks.position DESC, workout_exercises.position DESC'))
      .limit(1)
      .pick('workouts.id')

    return WorkoutExercise.none unless latest_workout_id

    user.workout_exercises
      .joins(:workout_block)
      .where(exercise_id: workout_exercise.exercise_id, machine_id: workout_exercise.machine_id)
      .where(workout_blocks: { workout_id: latest_workout_id })
      .order(Arel.sql('workout_blocks.position ASC, workout_exercises.position ASC'))
  end
end
