require 'rails_helper'

RSpec.describe 'Equipment photo upload storage', type: :request do
  fixtures :users, :gyms, :machines

  it 'cleans a partial write and allows the same photo to be retried' do
    machine = machines(:logging_machine)
    user = machine.gym.user
    token = user.mobile_sessions.create!(expires_at: 1.day.from_now).issue.fetch(:access_token)
    headers = { 'Authorization' => "Bearer #{token}" }
    path = "/api/v1/library/equipment/#{machine.id}/photos"
    bytes = Vips::Image.black(48, 60).jpegsave_buffer
    input = { equipment_photo: { image_base64: Base64.strict_encode64(bytes) } }
    service = ActiveStorage::Blob.service
    failed_key = nil

    allow(service).to receive(:upload).and_wrap_original do |upload, key, io, **options|
      upload.call(key, io, **options)
      if failed_key.nil?
        failed_key = key
        raise IOError, 'simulated interrupted photo write'
      end
    end

    expect { post path, params: input, as: :json, headers: headers }.to raise_error(IOError, 'simulated interrupted photo write')
    expect(machine.photos_attachments.reload).to be_empty
    expect(ActiveStorage::Blob.exists?(key: failed_key)).to be(false)
    expect(service.exist?(failed_key)).to be(false)
    post path, params: input, as: :json, headers: headers
    expect(response).to have_http_status(:created)
    expect(machine.photos_attachments.reload.size).to eq(1)
  end
end
