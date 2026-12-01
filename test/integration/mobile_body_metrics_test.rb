require 'test_helper'

class MobileBodyMetricsTest < ActionDispatch::IntegrationTest
  test 'body metrics are private and native mutations use the same stored measurements as the web' do
    user = users(:system)
    user.update!(preferred_unit: 'lbs')
    headers = bearer(user)
    stranger = bearer(users(:one))
    date = Time.current.change(usec: 0)

    get '/api/v1/body-metrics'
    assert_response :unauthorized
    post '/api/v1/body-metrics', params: { body_metric: {
      weight: 180, weight_unit: 'lbs', waist_cm: 78, notes: 'Morning measurement', measured_at: date.iso8601
    } }, as: :json, headers: headers
    assert_response :created
    entry = user.body_metrics.find(response.parsed_body.fetch('id'))
    assert_in_delta 81.65, entry.weight_kg, 0.01
    assert_equal date, entry.measured_at
    assert schema('BodyMetricEntry').valid?(response.parsed_body)
    path = "/api/v1/body-metrics/#{entry.id}"

    get '/api/v1/body-metrics', headers: stranger
    assert_response :ok
    assert_not_includes response.parsed_body.fetch('entries').pluck('id'), entry.id
    assert_equal 'no-store', response.headers['Cache-Control']
    patch path, params: { body_metric: { measured_at: date.iso8601, weight: 1, weight_unit: 'kg' } }, as: :json, headers: stranger
    assert_response :not_found
    delete path, headers: stranger
    assert_response :not_found

    get '/api/v1/body-metrics', headers: headers
    assert_response :ok
    assert schema('BodyMetricsFeed').valid?(response.parsed_body)
    assert_equal 'lbs', response.parsed_body.fetch('unit')
    assert_in_delta 180, response.parsed_body.fetch('entries').first.fetch('weight'), 0.02

    sign_in_as user
    get body_metrics_path
    assert_response :ok
    assert_select 'span', text: 'Morning measurement'

    patch path, params: { body_metric: { measured_at: date.iso8601, waist_cm: '78cm' } }, as: :json, headers: headers
    assert_response :bad_request
    patch path, params: { body_metric: { measured_at: date.iso8601, notes: 'Edited on iPhone' } }, as: :json, headers: headers
    assert_response :ok
    assert_in_delta 81.65, entry.reload.weight_kg, 0.01
    patch path, params: { body_metric: { measured_at: date.iso8601, weight: nil, waist_cm: 79 } }, as: :json, headers: headers
    assert_response :ok
    assert_nil entry.reload.weight_kg
    assert_equal 79, entry.waist_cm

    delete path, headers: headers
    assert_response :no_content
    assert_not BodyMetric.exists?(entry.id)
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
