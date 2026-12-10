abort 'Workout editing fixtures require Rails test mode' unless Rails.env.test?
fixture = File.realpath(ENV.fetch('HAEARN_IOS_FIXTURE_ROOT'))
database = File.realpath(ActiveRecord::Base.connection_db_config.database)
abort 'Workout editing fixtures require an isolated database' unless database.start_with?("#{fixture}/")

user = User.create!(email_address: 'editor@example.com', name: 'Workout Editor', password: 'password', preferred_unit: 'kg')
gym = user.gyms.create!(name: 'Editing Gym')
recent_machine = gym.machines.create!(name: 'Editing Smith Machine', equipment_type: 'smith_machine', display_unit: 'kg')
older_machine = gym.machines.create!(name: 'A Spare Pulley', equipment_type: 'cables', display_unit: 'kg')
workout = user.workouts.create!(gym: gym, started_at: Time.current)
press, row, curl = [ 'Editing Press', 'ZZZ Editing Row', 'Editing Curl' ].map do |name|
  user.exercises.create!(name: name, exercise_type: 'reps', has_weight: true, primary_muscle_group: 'chest')
end
source = workout.workout_blocks.create!.workout_exercises.create!(exercise: press)
source.exercise_sets.create!(weight_kg: 42.5, reps: 9, is_warmup: false, completed_at: Time.current)
workout.workout_blocks.create!.workout_exercises.create!(exercise: curl)

user.exercises.insert_all!(Array.new(101) { |index|
  { name: "Catalog exercise #{index}", exercise_type: 'reps', has_weight: true, primary_muscle_group: 'chest' }
})
[ [ older_machine, 2.days.ago ], [ recent_machine, 1.day.ago ] ].each do |machine, date|
  past = user.workouts.create!(gym: gym, started_at: date, finished_at: date + 45.minutes)
  past.workout_blocks.create!.workout_exercises.create!(exercise: row, machine: machine)
end

library_user = User.create!(email_address: 'library-editor@example.com', name: 'Library Editor', password: 'password')
history_gym = library_user.gyms.create!(name: 'History Gym')
spare_gym = library_user.gyms.create!(name: 'Spare Test Gym')
library_user.update!(default_gym: spare_gym)
cable = history_gym.machines.create!(name: 'Template Cable', equipment_type: 'cables')
pulldown = library_user.exercises.create!(name: 'Library Pulldown', exercise_type: 'reps', has_weight: true, primary_muscle_group: 'back')
past = library_user.workouts.create!(gym: history_gym, started_at: 2.hours.ago, finished_at: 1.hour.ago)
past.workout_blocks.create!.workout_exercises.create!(exercise: pulldown, machine: cable)
library_template = library_user.workout_templates.create!(name: 'Library template')
library_template.template_blocks.create!(position: 1).template_exercises.create!(exercise: pulldown, machine: cable)

# Each deletion flow signs in separately and keeps the normal code delivery interval.
exercise_owner = User.create!(email_address: 'exercise-removal@example.com', name: 'Exercise Owner', password: 'password')
exercise_gym = exercise_owner.gyms.create!(name: 'Exercise Test Gym')
protected_press = exercise_owner.exercises.create!(name: 'Protected Press', exercise_type: 'reps', has_weight: true, primary_muscle_group: 'chest')
recorded_workout = exercise_owner.workouts.create!(gym: exercise_gym, started_at: 2.hours.ago, finished_at: 1.hour.ago)
recorded_entry = recorded_workout.workout_blocks.create!.workout_exercises.create!(exercise: protected_press)
recorded_entry.exercise_sets.create!(weight_kg: 40, reps: 8)
exercise_template = exercise_owner.workout_templates.create!(name: 'Exercise template')
exercise_template.template_blocks.create!(position: 1).template_exercises.create!(exercise: protected_press)
