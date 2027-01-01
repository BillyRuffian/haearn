abort 'Workout editing fixtures require Rails test mode' unless Rails.env.test?
fixture = File.realpath(ENV.fetch('HAEARN_IOS_FIXTURE_ROOT'))
database = File.realpath(ActiveRecord::Base.connection_db_config.database)
abort 'Workout editing fixtures require an isolated database' unless database.start_with?("#{fixture}/")

user = User.create!(email_address: 'editor@example.com', name: 'Workout Editor', password: 'password', preferred_unit: 'kg')
gym = user.gyms.create!(name: 'Editing Gym')
recent_machine = gym.machines.create!(name: 'Editing Smith Machine', equipment_type: 'smith_machine', display_unit: 'kg', seat_setting: '4', pin_setting: '0')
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
cable = history_gym.machines.create!(name: 'Template Cable', equipment_type: 'cables',
  seat_setting: '4', pin_setting: '0', handle_setting: 'Rope')
[ cable, recent_machine ].each do |machine|
  machine.photos.attach(io: StringIO.new(Vips::Image.black(820, 600).jpegsave_buffer),
    filename: 'preview.jpg', content_type: 'image/jpeg')
end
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

history_owner = User.create!(email_address: 'history@example.com', name: 'History Member', password: 'password', preferred_unit: 'kg')
north = history_owner.gyms.create!(name: 'North Training')
south = history_owner.gyms.create!(name: 'South Training')
history_exercise = history_owner.exercises.create!(name: 'History Press', exercise_type: 'reps', has_weight: true, primary_muscle_group: 'chest')
north_workout = history_owner.workouts.create!(gym: north, started_at: 90.minutes.ago, finished_at: 45.minutes.ago)
north_entry = north_workout.workout_blocks.create!.workout_exercises.create!(exercise: history_exercise)
north_entry.exercise_sets.create!(weight_kg: 20, reps: 5, is_warmup: true)
north_entry.exercise_sets.create!(weight_kg: 42.5, reps: 8, is_warmup: false)
north_entry.exercise_sets.create!(weight_kg: 40, reps: 8, is_warmup: false)
south_workout = history_owner.workouts.create!(gym: south, started_at: 1.day.ago, finished_at: 1.day.ago + 30.minutes)
south_workout.workout_blocks.create!.workout_exercises.create!(exercise: history_exercise).exercise_sets.create!(weight_kg: 50, reps: 4, is_warmup: false)

User.create!(email_address: 'phone-grant@example.com', name: 'Phone Grant', password: 'password', preferred_unit: 'kg')

revision_user = User.create!(email_address: 'set-revision@example.com', name: 'Revision Test',
  password: 'password', preferred_unit: 'kg')
revision_gym = revision_user.gyms.create!(name: 'Revision Gym')
revision_workout = revision_user.workouts.create!(gym: revision_gym, started_at: Time.current)
revision_press = revision_user.exercises.create!(name: 'Revision Press', exercise_type: 'reps', has_weight: true, primary_muscle_group: 'chest')
revision_entry = revision_workout.workout_blocks.create!.workout_exercises.create!(exercise: revision_press)
revision_entry.exercise_sets.create!(weight_kg: 40, reps: 8, rir: 0, is_warmup: false, completed_at: Time.current)
