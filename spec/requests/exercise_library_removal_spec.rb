require 'rails_helper'

RSpec.describe 'Exercise library removal', type: :request do
  let(:user) { users(:one) }
  let(:exercise) do
    user.exercises.create!(name: 'Test press', exercise_type: 'reps', primary_muscle_group: 'chest', has_weight: true)
  end
  let(:workout) { user.workouts.create!(gym: gyms(:one), started_at: 1.day.ago, finished_at: 23.hours.ago) }
  let(:block) { workout.workout_blocks.create! }
  let(:entry) { block.workout_exercises.create!(exercise: exercise) }
  let!(:recorded_set) { entry.exercise_sets.create!(weight_kg: 40, reps: 8) }
  let(:mobile_path) { "/api/v1/library/exercises/#{exercise.id}" }
  let(:owner_headers) { mobile_headers(user) }

  before { sign_in_as(user) }

  it 'preserves workouts and template entries when either client tries to delete a referenced exercise' do
    template = user.workout_templates.create!(name: 'Strength session')
    template_block = template.template_blocks.create!(position: 1)
    template_entry = template_block.template_exercises.create!(exercise: exercise)

    delete exercise_path(exercise, force: 'true')
    expect(response).to redirect_to(exercises_path)
    expect(flash[:alert]).to include('A workout template still references this exercise')
    expect(recorded_set.reload.reps).to eq(8)

    template_entry.update!(removed_at: Time.current)
    delete mobile_path, params: { force: 'true' }, headers: owner_headers
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to include('error' => 'exercise_in_template')
    expect(recorded_set.reload.weight_kg).to eq(40)
    expect(template_entry.reload.exercise).to eq(exercise)
    expect(block.reload.workout).to eq(workout)
  end

  it 'requires confirmation and removes only the deleted exercise from each workout' do
    remaining_exercise = user.exercises.create!(name: 'Other press', exercise_type: 'reps', primary_muscle_group: 'chest')
    remaining_entry = block.workout_exercises.create!(exercise: remaining_exercise)
    remaining_set = remaining_entry.exercise_sets.create!(reps: 4)
    empty_after_removal = workout.workout_blocks.create!
    empty_after_removal.workout_exercises.create!(exercise: exercise).exercise_sets.create!(reps: 5)

    delete mobile_path, headers: owner_headers
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to include('error' => 'exercise_in_use')
    expect(recorded_set.reload.reps).to eq(8)

    delete exercise_path(exercise)
    expect(flash[:alert]).to include('Confirm deletion')
    expect(ExerciseSet.exists?(recorded_set.id)).to be(true)
    delete exercise_path(exercise, force: 'true')
    expect(response).to redirect_to(exercises_path)
    expect(flash[:notice]).to eq('Exercise deleted.')
    expect(Exercise.exists?(exercise.id)).to be(false)
    expect(ExerciseSet.exists?(recorded_set.id)).to be(false)
    expect(WorkoutBlock.exists?(empty_after_removal.id)).to be(false)
    expect(remaining_set.reload.reps).to eq(4)
    expect(block.reload.workout_exercises).to contain_exactly(remaining_entry)
  end

  it 'rolls back workout entries and sets if deletion fails after history has been removed' do
    allow_any_instance_of(Exercise).to receive(:destroy!).and_raise(ActiveRecord::InvalidForeignKey)

    delete exercise_path(exercise, force: 'true')

    expect(response).to redirect_to(exercises_path)
    expect(flash[:alert]).to include('Its workout history was kept')
    expect(recorded_set.reload.reps).to eq(8)
    expect(entry.reload.workout_block).to eq(block)
    expect(exercise.reload.name).to eq('Test press')
  end

  it 'rejects a foreign request and preserves legacy cross-account workout references' do
    stranger = users(:two)
    foreign_workout = stranger.workouts.create!(gym: gyms(:two), started_at: 2.days.ago, finished_at: 47.hours.ago)
    legacy_entry = foreign_workout.workout_blocks.create!.workout_exercises.create!(exercise: exercise)
    legacy_set = legacy_entry.exercise_sets.create!(weight_kg: 45, reps: 5)

    delete mobile_path, params: { force: 'true' }, headers: mobile_headers(stranger)
    expect(response).to have_http_status(:not_found)
    delete mobile_path, params: { force: 'true' }, headers: owner_headers
    expect(response).to have_http_status(:conflict)
    expect(recorded_set.reload.reps).to eq(8)
    expect(legacy_set.reload.reps).to eq(5)
  end

  it 'lets the owner confirm removal through the API' do
    delete mobile_path, params: { force: 'true' }, headers: owner_headers

    expect(response).to have_http_status(:no_content)
    expect(Exercise.exists?(exercise.id)).to be(false)
    expect(WorkoutBlock.exists?(block.id)).to be(false)
    expect(Workout.exists?(workout.id)).to be(true)
  end

  def mobile_headers(account)
    token = account.mobile_sessions.create!(expires_at: 1.day.from_now).issue.fetch(:access_token)
    { 'Authorization' => "Bearer #{token}" }
  end
end
