require 'rails_helper'

RSpec.describe ApnsClient do
  include ActiveSupport::Testing::TimeHelpers

  it 'loads a sandbox key from a separate encrypted file without configuring production' do
    Dir.mktmpdir do |directory|
      master_key = File.join(directory, 'master.key')
      File.write(master_key, ActiveSupport::EncryptedFile.generate_key)
      credentials = ActiveSupport::EncryptedConfiguration.new(config_path: File.join(directory, 'apns.yml.enc'),
        key_path: master_key, env_key: 'HAEARN_UNUSED_APNS_TEST_KEY', raise_if_missing_key: true)
      key = OpenSSL::PKey::EC.generate('prime256v1')
      credentials.write({ 'apns' => { 'development' => {
        'team_id' => 'TESTTEAM01', 'key_id' => 'TESTPUSH01', 'private_key' => key.private_to_pem
      } } }.to_yaml)
      allow(Rails.application).to receive(:credentials).and_return({})
      allow(Rails.application).to receive(:encrypted).with('storage/apns.yml.enc').and_return(credentials)

      expect(described_class.for('development')).to be_a(described_class)
      expect(described_class.for('production')).to be_nil
    end
  end

  it 'signs the APNs request with ES256 and uses the fixed app topic and alert headers' do
    key = OpenSSL::PKey::EC.generate('prime256v1')
    public_key = OpenSSL::PKey.read(key.public_to_pem)
    transport = instance_double(HTTPX::Session)
    response = instance_double(HTTPX::Response, status: 200, version: '2.0')
    client = described_class.new(host: described_class::HOSTS.fetch('development'),
      team_id: 'TESTTEAM01', key_id: 'TESTPUSH01', key: key, transport: transport)
    device_token = '12' * 32
    payload = { aps: { alert: { title: 'Haearn', body: 'An alert is ready.' } } }
    headers_seen = []
    allow(transport).to receive(:post) do |url, json:, headers:|
      expect(url).to eq("https://api.sandbox.push.apple.com/3/device/#{device_token}")
      expect(json).to eq(payload)
      expect(headers).to include('apns-topic' => 'com.haearn.ios', 'apns-push-type' => 'alert',
        'apns-expiration' => '0', 'apns-priority' => '10', 'apns-collapse-id' => 'haearn-7')
      credentials, signing = JWT.decode(headers.fetch('authorization').delete_prefix('bearer '), public_key, true, algorithm: 'ES256')
      expect(credentials).to include('iss' => 'TESTTEAM01', 'iat' => Time.current.to_i)
      expect(signing).to include('kid' => 'TESTPUSH01', 'alg' => 'ES256')
      headers_seen << headers.fetch('authorization')
      response
    end

    freeze_time do
      2.times { expect(client.send_alert(device_token: device_token, payload: payload, collapse_id: 'haearn-7').status).to eq(200) }
      expect(headers_seen.uniq.size).to eq(1)
    end
    expect { client.send_alert(device_token: '../other', payload: payload, collapse_id: 'haearn-7') }.to raise_error(ArgumentError)
  end
end
