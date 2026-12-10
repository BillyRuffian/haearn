abort 'Cycle history fixtures require Rails test mode' unless Rails.env.test?
fixture = File.realpath(ENV.fetch('HAEARN_IOS_FIXTURE_ROOT'))
database = File.realpath(ActiveRecord::Base.connection_db_config.database)
abort 'Cycle history fixtures require an isolated database' unless database.start_with?("#{fixture}/")

user = User.find_by!(email_address: 'one@example.com')
monday = Date.current.beginning_of_week
template = user.workout_templates.create!(name: 'Historical strength template')
template.template_blocks.create!(position: 1).template_exercises
  .create!(exercise: user.exercises.first!, target_sets: 2, target_reps: 8, target_weight_kg: 40)
program = user.training_programs.create!(name: 'Archived strength cycle', weeks_count: 2)
completed = program.program_sessions.create!(workout_template: template, name: 'Saved strength session', weekday: 1, week_number: 1)
skipped = program.program_sessions.create!(workout_template: template, name: 'Saved skipped session', weekday: 1, week_number: 1)
program.program_sessions.create!(workout_template: template, name: 'Future training session', weekday: 1, week_number: 2)
cycle = program.activate!(starts_on: monday)
day = TodaysPrescription.new(user: user, date: monday)
day.skip(skipped.id, skip_reason: 'time', skip_notes: 'Evening shift')
workout = day.start(completed.id, gym_id: user.gyms.first!.id).workout
workout.workout_exercises.sole.exercise_sets.create!(weight_kg: 40, reps: 8)
workout.finish!
cycle.complete!
program.archive!

logging_user = User.create!(email_address: 'prescription@example.com', name: 'Program Member', password: 'password', preferred_unit: 'kg')
logging_gym = logging_user.gyms.create!(name: 'Program Gym')
machine = logging_gym.machines.create!(name: 'Program Pulley', equipment_type: 'cables', display_unit: 'lbs', weight_ratio: 0.5)
exercise = logging_user.exercises.create!(name: 'Program Row', exercise_type: 'reps', has_weight: true, primary_muscle_group: 'back',
  form_cues: "Keep your chest still\nPause at the finish")
logging_template = logging_user.workout_templates.create!(name: 'Cable strength')
logging_template.template_blocks.create!(position: 1).template_exercises.create!(
  exercise: exercise, machine: machine, target_sets: 3, target_reps: 8, target_weight_kg: 45.36
)
logging_program = logging_user.training_programs.create!(name: 'Cable program', weeks_count: 2)
logging_session = logging_program.program_sessions.create!(workout_template: logging_template, weekday: Date.current.cwday, week_number: 1)
logging_program.activate!(starts_on: monday)
logging_workout = TodaysPrescription.new(user: logging_user).start(logging_session.id, gym_id: logging_gym.id).workout
logging_entry = logging_workout.workout_exercises.sole
logging_entry.exercise_sets.create!(weight_kg: 22.68, reps: 5, is_warmup: true, completed_at: Time.current)
logging_entry.exercise_sets.create!(weight_kg: 45.36, reps: 8, is_warmup: false, completed_at: Time.current)
last_session = logging_user.workouts.create!(gym: logging_gym, started_at: 30.minutes.ago, finished_at: Time.current)
last_entry = last_session.workout_blocks.create!.workout_exercises.create!(exercise: exercise, machine: machine)
last_entry.exercise_sets.create!(weight_kg: 25, reps: 8, is_warmup: false, completed_at: last_session.finished_at - 1.minute)
last_entry.exercise_sets.create!(weight_kg: 30, reps: 8, is_warmup: false, completed_at: last_session.finished_at)
