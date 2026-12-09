abort 'Workout editing fixtures require Rails test mode' unless Rails.env.test?
fixture = File.realpath(ENV.fetch('HAEARN_IOS_FIXTURE_ROOT'))
database = File.realpath(ActiveRecord::Base.connection_db_config.database)
abort 'Workout editing fixtures require an isolated database' unless database.start_with?("#{fixture}/")

user = User.create!(email_address: 'editor@example.com', name: 'Workout Editor', password: 'password', preferred_unit: 'kg')
gym = user.gyms.create!(name: 'Editing Gym')
gym.machines.create!(name: 'Editing Cable Stack', equipment_type: 'machine', display_unit: 'kg')
workout = user.workouts.create!(gym: gym, started_at: Time.current)
press, _, curl = [ 'Editing Press', 'Editing Row', 'Editing Curl' ].map do |name|
  user.exercises.create!(name: name, exercise_type: 'reps', has_weight: true, primary_muscle_group: 'chest')
end
source = workout.workout_blocks.create!.workout_exercises.create!(exercise: press)
source.exercise_sets.create!(weight_kg: 42.5, reps: 9, is_warmup: false, completed_at: Time.current)
workout.workout_blocks.create!.workout_exercises.create!(exercise: curl)
