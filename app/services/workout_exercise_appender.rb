class WorkoutExerciseAppender
  def self.call(workout:, exercise:, machine:, block: nil)
    WorkoutExercise.transaction do
      target = block || workout.workout_blocks.create!
      workout_exercise = target.workout_exercises.create!(exercise: exercise, machine: machine,
        position: target.workout_exercises.count + 1)
      notes = workout_exercise.previous_workout_exercise&.persistent_notes
      workout_exercise.update(persistent_notes: notes) if notes.present?
      workout_exercise
    end
  end
end
