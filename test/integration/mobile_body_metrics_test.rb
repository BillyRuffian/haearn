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

  test 'weight trends and changes use the weight history beyond the mixed-entry limit' do
    user = users(:system)
    user.update!(preferred_unit: 'kg')
    older = user.body_metrics.create!(measured_at: 94.days.ago, weight_kg: 77)
    prior = user.body_metrics.create!(measured_at: 32.days.ago, weight_kg: 79)
    recorded_at = 20.days.ago
    first = user.body_metrics.create!(measured_at: recorded_at, weight_kg: 82)
    latest = user.body_metrics.create!(measured_at: recorded_at, weight_kg: 83)
    # Measurement-only records can fill the entire legacy feed without hiding weights.
    user.body_metrics.insert_all!(Array.new(101) { { measured_at: 1.day.ago, hips_cm: 92 } })
    leg = user.body_metrics.create!(measured_at: Time.current, right_leg_cm: 57)
    private_weight = users(:one).body_metrics.create!(measured_at: 1.day.ago, weight_kg: 141)

    get '/api/v1/body-metrics', headers: bearer(user)
    assert_response :ok
    feed = response.parsed_body
    assert schema('BodyMetricsFeed').valid?(feed)
    assert_equal 100, feed.fetch('entries').size
    assert_empty feed.fetch('entries').filter_map { |entry| entry['weight'] }

    overview = feed.fetch('overview')
    weights = overview.fetch('weight_entries')
    assert_equal [ latest.id, first.id, prior.id, older.id ], weights.pluck('id')
    assert_equal [ 4, 3, 2, nil ], weights.pluck('weight_change')
    assert_equal [ prior.id, first.id, latest.id ], overview.fetch('weight_trend').pluck('id')
    refute_includes overview.fetch('weight_trend').pluck('id'), private_weight.id
    assert_equal 10, overview.fetch('measurement_entries').size
    assert_equal leg.id, overview.fetch('measurement_entries').first.fetch('id')

    sign_in_as user
    get body_metrics_path
    assert_response :ok
    assert_select '[data-chart-points-value]' do |nodes|
      assert_equal [ 79, 82, 83 ], JSON.parse(nodes.first['data-chart-points-value'])
    end
    assert_includes response.body, '57.0 cm'
  end

  test 'Apple Health import is account scoped and remembers intentionally removed samples' do
    user = users(:system)
    other = users(:one)
    measured_at = Time.current.change(usec: 0)
    sample = { sample_id: SecureRandom.uuid, kilograms: 84.75, measured_at: measured_at.iso8601 }
    input = { account_id: user.id, apple_health_weights: [ sample, sample ] }
    url = '/api/v1/body-metrics/apple-health-import'
    headers = bearer(user)

    post url, params: input, as: :json
    assert_response :unauthorized
    assert_no_difference [ 'BodyMetric.count', 'AppleHealthWeightImport.count' ] do
      post url, params: input, as: :json, headers: bearer(other)
      assert_response :not_found
    end

    assert_difference [ 'BodyMetric.count', 'AppleHealthWeightImport.count' ], 1 do
      post url, params: input, as: :json, headers: headers
      assert_response :ok
      assert schema('AppleHealthWeightImportResult').valid?(response.parsed_body)
      assert_equal 1, response.parsed_body.fetch('imported')
    end
    entry = user.apple_health_weight_imports.last.body_metric
    assert_equal 84.75, entry.weight_kg
    assert_equal measured_at, entry.measured_at

    get '/api/v1/body-metrics', headers: headers
    imported = response.parsed_body.fetch('entries').find { |row| row.fetch('id') == entry.id }
    assert imported.fetch('from_apple_health')
    assert response.parsed_body.dig('overview', 'weight_entries', 0, 'from_apple_health')

    sign_in_as user
    get body_metrics_path
    assert_response :ok
    assert_select 'span', text: 'Apple Health'

    assert_no_difference [ 'BodyMetric.count', 'AppleHealthWeightImport.count' ] do
      post url, params: { account_id: user.id, apple_health_weights: [ sample.merge(sample_id: sample[:sample_id].upcase) ] },
        as: :json, headers: headers
      assert_response :ok
      assert_equal 0, response.parsed_body.fetch('imported')
    end

    delete "/api/v1/body-metrics/#{entry.id}", headers: headers
    assert_response :no_content
    assert_nil user.apple_health_weight_imports.last.body_metric_id
    assert_no_difference 'BodyMetric.count' do
      post url, params: input, as: :json, headers: headers
      assert_response :ok
      assert_equal 0, response.parsed_body.fetch('imported')
    end
  end

  test 'Apple Health import rejects invalid batches without saving any samples' do
    user = users(:system)
    valid = { sample_id: SecureRandom.uuid, kilograms: 80, measured_at: Time.current.iso8601 }
    invalid = valid.merge(kilograms: 500, sample_id: SecureRandom.uuid)
    assert_no_difference [ 'BodyMetric.count', 'AppleHealthWeightImport.count' ] do
      post '/api/v1/body-metrics/apple-health-import', params: { account_id: user.id, apple_health_weights: [ valid, invalid ] },
        as: :json, headers: bearer(user)
      assert_response :bad_request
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
