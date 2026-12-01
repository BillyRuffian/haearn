abort 'Progress photo fixtures require Rails test mode' unless Rails.env.test?
fixture = File.realpath(ENV.fetch('HAEARN_IOS_FIXTURE_ROOT'))
database = File.realpath(ActiveRecord::Base.connection_db_config.database)
abort 'Progress photo fixtures require an isolated database' unless database.start_with?("#{fixture}/")

account = User.find_by!(email_address: 'two@example.com')
[ 'First check-in', 'Second check-in' ].each_with_index do |notes, index|
  bytes = (Vips::Image.black(100, 120) + 80 * (index + 1)).jpegsave_buffer
  account.progress_photos.create!(category: 'front', taken_at: index.days.ago, notes: notes,
    photo: { io: StringIO.new(bytes), filename: 'fixture.jpg', content_type: 'image/jpeg' })
end
