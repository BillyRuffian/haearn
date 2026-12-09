abort 'Record timeline fixtures require Rails test mode' unless Rails.env.test?
fixture = File.realpath(ENV.fetch('HAEARN_IOS_FIXTURE_ROOT'))
database = File.realpath(ActiveRecord::Base.connection_db_config.database)
abort 'Record timeline fixtures require an isolated database' unless database.start_with?("#{fixture}/")

user = User.find_by!(email_address: 'system@example.com')
gym = user.gyms.create!(name: 'Timeline Gym')
started_at = 2.weeks.ago.beginning_of_hour
workout = user.workouts.create!(gym: gym, started_at: started_at, finished_at: started_at + 45.minutes)
exercise = user.exercises.create!(
  name: 'Timeline Press', exercise_type: 'reps', has_weight: true, primary_muscle_group: 'chest'
)
machine = gym.machines.create!(name: 'Timeline Machine', equipment_type: 'machine', display_unit: 'kg')
equipped = workout.workout_blocks.create!.workout_exercises.create!(exercise: exercise, machine: machine)
equipment_free = workout.workout_blocks.create!.workout_exercises.create!(exercise: exercise)
equipped.exercise_sets.create!(weight_kg: 20, reps: 5, is_warmup: false, completed_at: workout.started_at + 16.minutes)
equipped.exercise_sets.create!(weight_kg: 25, reps: 5, is_warmup: false, completed_at: workout.started_at + 17.minutes)
equipment_free.exercise_sets.create!(weight_kg: 30, reps: 10, is_warmup: false, completed_at: workout.started_at + 18.minutes)
equipment_free.exercise_sets.create!(weight_kg: 25, reps: 14, is_warmup: false, completed_at: workout.started_at + 19.minutes)
