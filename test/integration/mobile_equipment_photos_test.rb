require 'test_helper'
require 'tmpdir'

class MobileEquipmentPhotosTest < ActionDispatch::IntegrationTest
  test 'workout recaps keep preview IDs scoped to each entry and the signed-in owner' do
    entry = workout_exercises(:active_logging)
    workout = entry.workout
    path = "/api/v1/workouts/#{workout.id}"
    owner = bearer(workout.user)
    first = attach_photo(entry.machine)
    second = attach_photo(entry.machine)
    other = workout.gym.machines.create!(name: 'Other cable', equipment_type: 'cables')
    added = workout.workout_blocks.create!.workout_exercises.create!(exercise: entry.exercise, machine: other)
    read_previews = lambda do
      get path, headers: owner
      assert_response :ok
      errors = schema('WorkoutDetail').validate(response.parsed_body).map { |error| error.slice('data_pointer', 'error') }
      assert_empty errors
      response.parsed_body.fetch('blocks').flat_map { |block| block.fetch('exercises') }
        .to_h { |row| [ row.fetch('id'), row.fetch('preview_photo_id') ] }
    end

    get path, headers: bearer(users(:two))
    assert_response :not_found
    assert_equal({ entry.id => first.id, added.id => nil }, read_previews.call)
    photo = attach_photo(other)
    first.purge
    assert_equal({ entry.id => second.id, added.id => photo.id }, read_previews.call)
    foreign_machine = machines(:two)
    attach_photo(foreign_machine)
    added.update_column(:machine_id, foreign_machine.id)
    get path, headers: owner
    assert_response :not_found
    assert_equal({ 'error' => 'not_found' }, response.parsed_body)
  end

  test 'equipment lists preview the first private photo and advance on deletion' do
    machine = machines(:logging_machine)
    owner = bearer(machine.gym.user)
    machine.photos.attach(io: StringIO.new(jpeg(800)), filename: 'wide.jpg', content_type: 'image/jpeg')
    first = machine.photos_attachments.first
    second = attach_photo(machine)
    path = "/api/v1/library/equipment/#{machine.id}/photos/#{first.id}"
    gym = "/api/v1/library/gyms/#{machine.gym_id}"
    picker = "/api/v1/workouts/#{workouts(:active_logging).id}/equipment/for_exercise/#{exercises(:system_press).id}"
    get gym, headers: owner
    assert_response :ok
    assert_equal first.id, response.parsed_body.fetch('machines').find { |row| row['id'] == machine.id }.fetch('preview_photo_id')
    get picker, headers: owner
    assert_response :ok
    assert_equal first.id, response.parsed_body.find { |row| row['id'] == machine.id }.fetch('preview_photo_id')

    get "#{path}/thumbnail"
    assert_response :unauthorized
    get "#{path}/thumbnail", headers: bearer(users(:two))
    assert_response :not_found
    get "#{path}/thumbnail", headers: owner
    assert_response :ok
    assert_includes response.headers['Cache-Control'], 'no-store'
    image = Vips::Image.new_from_buffer(Base64.strict_decode64(response.parsed_body.fetch('image_base64')), '')
    assert_equal [ 400, 30 ], [ image.width, image.height ]

    delete path, headers: owner
    assert_response :no_content
    get "#{path}/thumbnail", headers: owner
    assert_response :not_found
    get picker, headers: owner
    assert_equal second.id, response.parsed_body.find { |row| row['id'] == machine.id }.fetch('preview_photo_id')
  end

  test 'the app and website share private attachments and an upload retry keeps one copy' do
    machine = machines(:logging_machine)
    user = machine.gym.user
    owner = bearer(user)
    stranger = bearer(users(:two))
    path = "/api/v1/library/equipment/#{machine.id}/photos"
    content = 'private fixture note'
    bytes = jpeg.dup.insert(2, "\xff\xfe".b + [ content.bytesize + 2 ].pack('n') + content)
    input = { equipment_photo: { image_base64: Base64.strict_encode64(bytes) } }

    get path
    assert_response :unauthorized
    get path, headers: stranger
    assert_response :not_found
    assert_no_difference 'ActiveStorage::Blob.count' do
      post path, params: input, headers: stranger, as: :json
      assert_response :not_found
    end

    assert_difference 'ActiveStorage::Attachment.count', 1 do
      post path, params: input, headers: owner, as: :json
      assert_response :created
    end
    data = response.parsed_body
    assert schema('EquipmentPhoto').valid?(data)
    attachment = machine.photos_attachments.find(data.fetch('id'))
    refute_includes attachment.blob.download, content
    assert_no_difference 'ActiveStorage::Attachment.count' do
      post path, params: input, headers: owner, as: :json
      assert_response :created
      assert_equal attachment.id, response.parsed_body.fetch('id')
    end

    web_path = photo_gym_machine_path(machine.gym, machine, attachment)
    sign_in_as users(:two)
    get web_path
    assert_response :not_found
    sign_in_as user
    get edit_gym_machine_path(machine.gym, machine)
    assert_response :ok
    assert_select 'img[src=?]', photo_gym_machine_path(machine.gym, machine, attachment, size: 'thumbnail')
    get web_path
    assert_response :ok
    assert_equal 'image/jpeg', response.media_type
    assert_equal 'no-store', response.headers['Cache-Control']
    refute_includes response.body, content

    get "#{path}/#{attachment.id}/image", headers: stranger
    assert_response :not_found
    delete "#{path}/#{attachment.id}", headers: stranger
    assert_response :not_found
    get "#{path}/#{attachment.id}/image", headers: owner
    assert_response :ok
    assert_equal 'no-store', response.headers['Cache-Control']
    assert schema('ProgressPhotoImage').valid?(response.parsed_body)
    assert_equal 48, Vips::Image.new_from_buffer(Base64.strict_decode64(response.parsed_body.fetch('image_base64')), '').width

    machine.update!(retired_at: Time.current)
    get path, headers: owner
    assert_response :ok
    assert schema('EquipmentPhotoPage').valid?(response.parsed_body)
    assert_equal [ attachment.id ], response.parsed_body.fetch('photos').pluck('id')
    delete "#{path}/#{attachment.id}", headers: owner
    assert_response :no_content
    get web_path
    assert_response :not_found
  end

  test 'browser appends shared photos and rejects an attachment from another machine' do
    machine = machines(:logging_machine)
    user = machine.gym.user
    other_machine = machine.gym.machines.create!(name: 'Other machine', equipment_type: 'machine')
    original = attach_photo(machine)
    foreign = attach_photo(other_machine)
    owner = bearer(user)
    path = "/api/v1/library/equipment/#{machine.id}/photos"
    get "#{path}/#{foreign.id}/thumbnail", headers: owner
    assert_response :not_found
    get "#{path}/#{foreign.id}/image", headers: owner
    assert_response :not_found
    get path, params: { before_id: foreign.id }, headers: owner
    assert_response :not_found
    get path, params: { before_id: [ original.id ] }, headers: owner
    assert_response :bad_request

    sign_in_as user
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'web.jpg')
      File.binwrite(file, jpeg(60))
      upload = Rack::Test::UploadedFile.new(file, 'image/jpeg')
      patch gym_machine_path(machine.gym, machine), params: { machine: { photos: [ upload ] } }
    end
    assert_redirected_to gym_path(machine.gym)
    get path, headers: owner
    assert_response :ok
    ids = response.parsed_body.fetch('photos').pluck('id')
    assert_equal 2, ids.size
    assert_equal original.id, ids.last
    get "#{path}/#{ids.first}/image", headers: owner
    assert_response :ok
    assert_equal 60, Vips::Image.new_from_buffer(Base64.strict_decode64(response.parsed_body.fetch('image_base64')), '').width
  end

  test 'invalid bytes and oversized requests leave the media library unchanged' do
    machine = machines(:logging_machine)
    path = "/api/v1/library/equipment/#{machine.id}/photos"
    owner = bearer(machine.gym.user)
    assert_no_difference [ 'ActiveStorage::Attachment.count', 'ActiveStorage::Blob.count' ] do
      [ Base64.strict_encode64('<svg/>'), '!', 'A' * 3_333_340 ].each do |bytes|
        post path, params: { equipment_photo: { image_base64: bytes } }, headers: owner, as: :json
        assert_response :unprocessable_entity
        assert_equal 'invalid_equipment_photo', response.parsed_body.fetch('error')
      end
    end
  end

  test 'older equipment photos page by attachment id without repeats' do
    machine = machines(:logging_machine)
    image = jpeg
    machine.photos.attach(Array.new(26) { { io: StringIO.new(image), filename: 'page.jpg', content_type: 'image/jpeg' } })
    path = "/api/v1/library/equipment/#{machine.id}/photos"
    owner = bearer(machine.gym.user)

    get path, headers: owner
    assert_response :ok
    first = response.parsed_body
    assert_equal 25, first.fetch('photos').size
    assert_equal first.fetch('photos').last.fetch('id'), first.fetch('next_before_id')
    get path, params: { before_id: first.fetch('next_before_id') }, headers: owner
    assert_response :ok
    second = response.parsed_body
    assert_equal 1, second.fetch('photos').size
    assert_nil second.fetch('next_before_id')
    assert_empty first.fetch('photos').pluck('id') & second.fetch('photos').pluck('id')
  end

  private

  def attach_photo(machine)
    machine.photos.attach(io: StringIO.new(jpeg), filename: 'fixture.jpg', content_type: 'image/jpeg')
    machine.photos_attachments.last
  end

  def jpeg(width = 48)
    Vips::Image.black(width, 60).jpegsave_buffer
  end

  def bearer(user)
    tokens = user.mobile_sessions.create!(expires_at: 1.day.from_now).issue
    { 'Authorization' => "Bearer #{tokens.fetch(:access_token)}" }
  end

  def schema(name)
    JSONSchemer.openapi(YAML.safe_load_file(Rails.root.join('ios/openapi.yml'))).schema(name)
  end
end
