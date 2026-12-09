abort 'Coaching fixtures require Rails test mode' unless Rails.env.test?
fixture = File.realpath(ENV.fetch('HAEARN_IOS_FIXTURE_ROOT'))
database = File.realpath(ActiveRecord::Base.connection_db_config.database)
abort 'Coaching fixtures require an isolated database' unless database.start_with?("#{fixture}/")

user = User.create!(email_address: 'coaching@example.com', name: 'Coaching Tester', password: 'password', preferred_unit: 'kg')
gym = user.gyms.create!(name: 'Coaching Gym')
workout = user.workouts.create!(gym: gym, started_at: 2.hours.ago, finished_at: 1.hour.ago)
attributes = { model: 'fixture', prompt_version: 'fixture', workout_finished_at: workout.finished_at }
previous = workout.workout_analyses.in_flight.first_or_initialize
previous.update!(**attributes, request_key: 'fixture-coaching-previous', status: 'completed',
  summary: 'An earlier coaching review', response_data: {})
workout.workout_analyses.create!(**attributes, request_key: 'fixture-coaching-pending', status: 'pending')
File.write(File.join(fixture, 'coaching.json'), {
  workout_id: workout.id, previous_review_id: previous.id, secret: SecureRandom.hex(24)
}.to_json)
