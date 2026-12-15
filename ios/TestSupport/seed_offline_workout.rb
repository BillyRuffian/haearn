abort 'Offline workout fixtures require Rails test mode' unless Rails.env.test?
fixture = File.realpath(ENV.fetch('HAEARN_IOS_FIXTURE_ROOT'))
database = File.realpath(ActiveRecord::Base.connection_db_config.database)
abort 'Offline workout fixtures require an isolated database' unless database.start_with?("#{fixture}/")

account = User.create!(email_address: 'offline@example.com', name: 'Offline Workout Tester',
  password: 'password', preferred_unit: 'lbs')
gym = account.gyms.create!(name: 'Offline Gym')
workout = account.workouts.create!(gym: gym, started_at: Time.current)
bench_press = account.available_exercises.find_by!(name: 'Bench Press')
squat = account.exercises.create!(name: 'Custom Squat', exercise_type: 'reps', has_weight: true,
  primary_muscle_group: 'quadriceps')
removed = workout.workout_blocks.create!.workout_exercises.create!(exercise: bench_press)
workout.workout_blocks.create!.workout_exercises.create!(exercise: squat)

session = account.mobile_sessions.create!(expires_at: 45.minutes.from_now)
access_token = session.issue.fetch(:access_token)
# The test runner starts after Xcode builds, which can exceed the normal access token lifetime.
session.mobile_credentials.sole.update!(access_expires_at: session.expires_at)
File.write(File.join(fixture, 'offline-workout.json'), {
  access_token: access_token, workout_id: workout.id, exercise_id: removed.id
}.to_json)

%w[rotation other-session].each do |name|
  User.create!(email_address: "#{name}@example.com", name: "Offline #{name}", password: 'password', preferred_unit: 'kg')
end
