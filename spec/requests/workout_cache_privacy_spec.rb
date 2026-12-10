require 'rails_helper'

RSpec.describe 'Private browser workout caching', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { users(:system) }
  let(:workout) { workouts(:active_logging) }
  let(:lease_header) { 'X-Haearn-Offline-Workout' }
  let(:cookie_name) { :haearn_workout_scope }

  before do
    allow(TurnstileVerifier).to receive(:call).with(token: nil, remote_ip: anything, expected_action: 'login').and_return(:verified)
  end

  def sign_in_with_password(account)
    post session_path, params: { email_address: account.email_address, password: 'password' }
    expect(response).to have_http_status(:redirect)
    expect(cookies[cookie_name]).to match(/\A[0-9a-f]{64}\z/)
    cookies[cookie_name]
  end

  it 'grants a four-hour lease only for the browser session’s complete active workout page' do
    travel_to Time.zone.local(2026, 12, 10, 10) do
      scope = sign_in_with_password(user)
      get workout_path(workout)

      expect(response).to have_http_status(:ok)
      expect(response.headers[lease_header]).to eq("#{scope}:#{4.hours.from_now.to_i}")
      expect(response.headers['Cache-Control']).to eq('no-store')
      expect(response.body).to include('<meta name="turbo-cache-control" content="no-cache">')
    end
  end

  it 'declines a lease for dashboard, history, completed workouts, and partial workout views' do
    sign_in_with_password(user)

    [ root_path, workouts_path, workout_path(workouts(:previous_logging)), workout_path(workout, editing_notes: 1) ].each do |path|
      get path
      expect(response).to have_http_status(:ok)
      expect(response.headers[lease_header]).to be_nil
      expect(response.headers['Cache-Control']).to eq('no-store')
    end

    get workout_path(workout), headers: { 'Turbo-Frame' => 'workout-notes' }
    expect(response).to have_http_status(:ok)
    expect(response.headers[lease_header]).to be_nil
  end

  it 'clears the scope on sign-out and issues a fresh scope for the next session' do
    original_scope = sign_in_with_password(user)
    delete session_path
    expect(response).to have_http_status(:see_other)
    expect(cookies[cookie_name]).to be_blank

    get workout_path(workout)
    expect(response).to redirect_to(new_session_path)
    expect(response.headers[lease_header]).to be_nil

    expect(sign_in_with_password(users(:two))).not_to eq(original_scope)
    get workout_path(workout)
    expect(response).to have_http_status(:not_found)
    expect(response.headers[lease_header]).to be_nil

    expect(sign_in_with_password(user)).not_to eq(original_scope)
    cookies[cookie_name] = original_scope
    get workout_path(workout)
    expect(response).to have_http_status(:ok)
    expect(response.headers[lease_header]).to be_nil
  end

  it 'keeps live workouts available to sessions created before the offline scope was introduced' do
    sign_in_as user
    get workout_path(workout)
    expect(response).to have_http_status(:ok)
    expect(response.headers[lease_header]).to be_nil
    expect(response.headers['Cache-Control']).to eq('no-store')
  end

  it 'keeps the intended page when a background request arrives before sign-in' do
    get workout_path(workout)
    post presence_notifications_path
    sign_in_with_password(user)

    expect(response).to redirect_to(workout_url(workout))
  end
end
