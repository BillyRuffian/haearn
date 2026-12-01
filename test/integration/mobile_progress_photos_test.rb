require 'test_helper'

class MobileProgressPhotosTest < ActionDispatch::IntegrationTest
  test 'upload, view and delete require ownership and the web uses the authenticated image route' do
    user = users(:system)
    owner = bearer(user)
    stranger = bearer(users(:two))
    image = Vips::Image.black(48, 60).jpegsave_buffer
    input = { taken_at: Time.current.change(usec: 0).iso8601, category: 'side_left', notes: 'Check-in',
              image_base64: Base64.strict_encode64(image) }

    assert_difference 'ProgressPhoto.count', 1 do
      post '/api/v1/progress-photos', params: { progress_photo: input }, headers: owner, as: :json
      assert_response :created
    end
    entry = user.progress_photos.find(response.parsed_body.fetch('id'))
    assert schema('ProgressPhoto').valid?(response.parsed_body)
    path = "/api/v1/progress-photos/#{entry.id}"

    get "#{path}/image"
    assert_response :unauthorized
    get "#{path}/image", headers: stranger
    assert_response :not_found
    delete path, headers: stranger
    assert_response :not_found
    get '/api/v1/progress-photos', params: { before_id: entry.id }, headers: stranger
    assert_response :not_found

    get '/api/v1/progress-photos', params: { category: 'side_left' }, headers: owner
    assert_response :ok
    assert schema('ProgressPhotoPage').valid?(response.parsed_body)
    assert_equal [ entry.id ], response.parsed_body.fetch('photos').pluck('id')

    get "#{path}/image", headers: owner
    assert_response :ok
    assert_equal 'no-store', response.headers['Cache-Control']
    assert schema('ProgressPhotoImage').valid?(response.parsed_body)
    bytes = Base64.strict_decode64(response.parsed_body.fetch('image_base64'))
    assert_equal 48, Vips::Image.new_from_buffer(bytes, '').width

    sign_in_as users(:two)
    get image_progress_photo_path(entry)
    assert_response :not_found
    sign_in_as user
    get progress_photo_path(entry)
    assert_response :ok
    assert_select 'img[src=?]', image_progress_photo_path(entry)
    get image_progress_photo_path(entry)
    assert_response :ok
    assert_equal 'image/jpeg', response.media_type
    assert_equal 'no-store', response.headers['Cache-Control']

    delete path, headers: owner
    assert_response :no_content
    get "#{path}/image", headers: owner
    assert_response :not_found
  end

  test 'reject malformed and oversized uploads before creating attachment records' do
    headers = bearer(users(:system))
    payload = { taken_at: Time.current.iso8601, category: 'front' }

    assert_no_difference [ 'ProgressPhoto.count', 'ActiveStorage::Blob.count' ] do
      [ Base64.strict_encode64('<svg/>'), '!', 'A' * 3_333_340 ].each do |bytes|
        post '/api/v1/progress-photos', params: { progress_photo: payload.merge(image_base64: bytes) },
          headers: headers, as: :json
        assert_response :unprocessable_entity
        assert_equal 'invalid_progress_photo', response.parsed_body.fetch('error')
      end
    end
  end

  private

  def bearer(user)
    tokens = user.mobile_sessions.create!(expires_at: 1.day.from_now).issue
    { 'Authorization' => "Bearer #{tokens.fetch(:access_token)}" }
  end

  def schema(name)
    JSONSchemer.openapi(YAML.safe_load_file(Rails.root.join('ios/openapi.yml'))).schema(name)
  end
end
