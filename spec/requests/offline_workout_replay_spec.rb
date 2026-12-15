require 'rails_helper'

RSpec.describe 'Offline workout replay', type: :request do
  let(:user) { users(:system) }
  let(:workout) { workouts(:active_logging) }
  let(:entry) { workout_exercises(:active_logging) }
  let(:headers) do
    { 'Accept' => 'application/json', 'X-Haearn-Offline-Replay' => '1', 'X-Haearn-Workout-Owner' => user.id.to_s }
  end
  let(:set_path) { workout_workout_exercise_exercise_sets_path(workout, entry) }
  let(:input) { { exercise_set: { reps: 8, weight_value: 42.5, client_request_id: 'workout-replay-test' } } }

  it 'serves imported modules with a JavaScript content type' do
    %w[workout_replay.mjs plate_loading.mjs].each do |name|
      get ActionController::Base.helpers.asset_path(name)
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq('text/javascript')
    end
  end

  it 'acknowledges an accepted set and its retry only once, including after the workout is finished' do
    sign_in_as user

    expect { post set_path, params: input, headers: headers }.to change(ExerciseSet, :count).by(1)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq('workout_id' => workout.id.to_s)
    expect(response.headers['Cache-Control']).to eq('no-store')

    patch finish_workout_path(workout), headers: headers
    expect(response.parsed_body).to eq('workout_id' => workout.id.to_s)
    expect(workout.reload).to be_completed
    expect { post set_path, params: input, headers: headers }.not_to change(ExerciseSet, :count)
    expect(response.parsed_body).to eq('workout_id' => workout.id.to_s)
    expect { post set_path, params: { exercise_set: input.fetch(:exercise_set).merge(client_request_id: 'after-finish') }, headers: headers }
      .not_to change(ExerciseSet, :count)
    expect(response).to have_http_status(:conflict)
  end

  it 'checks the account on the queued item before either mutation' do
    sign_in_as user
    wrong_owner = headers.merge('X-Haearn-Workout-Owner' => users(:two).id.to_s)
    expect { post set_path, params: input, headers: wrong_owner }.not_to change(ExerciseSet, :count)
    expect(response).to have_http_status(:conflict)
    patch finish_workout_path(workout), headers: wrong_owner
    expect(response).to have_http_status(:conflict)
    expect(workout.reload).to be_in_progress
  end

  it 'returns an error for a set that could not be saved' do
    sign_in_as user
    invalid = { exercise_set: input.fetch(:exercise_set).merge(reps: 0) }
    expect { post set_path, params: invalid, headers: headers }.not_to change(ExerciseSet, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.headers['Cache-Control']).to eq('no-store')
  end

  it 'keeps a queued set unacknowledged when it was entered for different equipment' do
    sign_in_as user
    stale_input = input.merge(expected_machine_id: '')
    expect { post set_path, params: stale_input, headers: headers }.not_to change(ExerciseSet, :count)
    expect(response).to have_http_status(:conflict)

    expect { post set_path, params: input.merge(expected_machine_id: entry.machine_id), headers: headers }
      .to change(ExerciseSet, :count).by(1)
    expect(response.parsed_body).to eq('workout_id' => workout.id.to_s)
  end

  it 'verifies that a legacy queue target belongs to the signed-in account' do
    sign_in_as user
    head workout_path(workout), headers: headers
    expect(response).to have_http_status(:no_content)
    expect(response.headers['X-Haearn-Workout-Owner']).to eq(user.id.to_s)

    sign_in_as users(:two)
    head workout_path(workout), headers: headers.merge('X-Haearn-Workout-Owner' => users(:two).id.to_s)
    expect(response).to have_http_status(:not_found)
    expect(response.headers['X-Haearn-Workout-Owner']).to be_nil
  end

  it 'rejects a signed-out replay with an unauthorized response' do
    expect { post set_path, params: input, headers: headers }.not_to change(ExerciseSet, :count)
    expect(response).to have_http_status(:unauthorized)
    expect(response.headers['Location']).to be_nil
    expect(response.headers['Cache-Control']).to eq('no-store')
    expect(response.headers['X-Haearn-Workout-Owner']).to be_nil
  end
end
