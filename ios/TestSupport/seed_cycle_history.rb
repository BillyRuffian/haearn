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
