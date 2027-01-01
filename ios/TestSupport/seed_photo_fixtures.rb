abort 'Photo fixtures require Rails test mode' unless Rails.env.test?
fixture = File.realpath(ENV.fetch('HAEARN_IOS_FIXTURE_ROOT'))
database = File.realpath(ActiveRecord::Base.connection_db_config.database)
abort 'Photo fixtures require an isolated database' unless database.start_with?("#{fixture}/")

account = User.find_by!(email_address: 'two@example.com')
[ 'First check-in', 'Second check-in' ].each_with_index do |notes, index|
  bytes = (Vips::Image.black(100, 120) + 80 * (index + 1)).jpegsave_buffer
  account.progress_photos.create!(category: 'front', taken_at: index.days.ago, notes: notes,
    photo: { io: StringIO.new(bytes), filename: 'fixture.jpg', content_type: 'image/jpeg' })
end

machine = account.gyms.first!.machines.create!(name: 'Cable stack', equipment_type: 'cables', display_unit: 'lbs')
[ 70, 145 ].each do |shade|
  bytes = (Vips::Image.black(120, 90) + shade).jpegsave_buffer
  machine.photos.attach(io: StringIO.new(bytes), filename: 'equipment-fixture.jpg', content_type: 'image/jpeg')
end

# Keep the upload test independent of the UI account's sign-in code cooldown.
uploader = User.create!(email_address: 'photo-upload@example.com', name: 'Photo Tester',
  password: 'password', preferred_unit: 'kg')
gym = uploader.gyms.create!(name: 'Photo Gym')
gym.machines.create!(name: 'Photo Station', equipment_type: 'cables', display_unit: 'kg')

User.create!(email_address: 'health-sync@example.com', name: 'Weight Sync',
  password: 'password', preferred_unit: 'lbs')
