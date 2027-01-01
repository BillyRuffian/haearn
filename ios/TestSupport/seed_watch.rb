abort unless Rails.env.test?
root = File.realpath(ENV.fetch('HAEARN_IOS_FIXTURE_ROOT'))
abort unless File.realpath(ActiveRecord::Base.connection_db_config.database).start_with?("#{root}/")

User.create!(name: 'Grant Test', email_address: 'watch-grant@example.com', password: 'password', preferred_unit: 'kg')

user = User.create!(name: 'Watch Test', email_address: 'watch@example.com', password: 'password',
  preferred_unit: 'kg', default_rest_seconds: 120)
gym = user.gyms.create!(name: 'Watch Gym')
gym.machines.create!(name: 'Watch Station', equipment_type: 'cables', display_unit: 'lbs')
user.exercises.create!(name: 'Watch Press', exercise_type: 'reps', has_weight: true, primary_muscle_group: 'chest')

paired = User.create!(name: 'Companion Test', email_address: 'pair@example.com', password: 'password', preferred_unit: 'kg')
paired.gyms.create!(name: 'Shared Gym')
paired.exercises.create!(name: 'Shared Press', exercise_type: 'reps', has_weight: true, primary_muscle_group: 'chest')
MobileSignInChallenge.create!(user: paired, public_id: '00000000-0000-4000-8000-000000000027',
  created_at: 2.minutes.ago, expires_at: 20.minutes.from_now)

recovery = User.create!(name: 'Recovery', email_address: 'watch-recovery@example.com', password: 'password', preferred_unit: 'kg')
gym = recovery.gyms.create!(name: 'Recovery Gym')
workout = recovery.workouts.create!(gym: gym, started_at: Time.current)
[ 'Press', 'Curl', 'Row' ].each do |name|
  exercise = recovery.exercises.create!(name: "Recovery #{name}", exercise_type: 'reps', has_weight: true, primary_muscle_group: 'chest')
  workout.workout_blocks.create!.workout_exercises.create!(exercise: exercise) unless name == 'Row'
end
