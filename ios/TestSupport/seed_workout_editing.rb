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
template = user.workout_templates.create!(name: 'Editing template')
template.template_blocks.create!(position: 1).template_exercises.create!(exercise: press)

user.exercises.insert_all!(Array.new(101) { |index|
  { name: "Catalog exercise #{index}", exercise_type: 'reps', has_weight: true, primary_muscle_group: 'chest' }
})
[ [ older_machine, 2.days.ago ], [ recent_machine, 1.day.ago ] ].each do |machine, date|
  past = user.workouts.create!(gym: gym, started_at: date, finished_at: date + 45.minutes)
  past.workout_blocks.create!.workout_exercises.create!(exercise: row, machine: machine)
end
