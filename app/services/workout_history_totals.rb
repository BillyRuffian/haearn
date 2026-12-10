class WorkoutHistoryTotals
  def self.for(workouts)
    sets = ExerciseSet.joins(workout_exercise: :workout_block)
      .where(workout_blocks: { workout_id: workouts.reselect(:id).reorder(nil) })
    {
      workout_count: workouts.count,
      working_set_count: sets.working.count,
      volume_kg: sets.sum(Arel.sql('exercise_sets.weight_kg * exercise_sets.reps')).to_d
    }
  end
end
