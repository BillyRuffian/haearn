require 'rails_helper'

RSpec.describe 'Gym and equipment removal', type: :request do
  let(:user) { users(:system) }
  let(:history_gym) { gyms(:system) }
  let(:gym) { user.gyms.create!(name: 'Spare gym') }
  let(:machine) { gym.machines.create!(name: 'Spare cable', equipment_type: 'cables') }
  let(:mobile_gym) { "/api/v1/library/gyms/#{gym.id}" }
  let(:mobile_machine) { "#{mobile_gym}/machines/#{machine.id}" }
  let(:headers) { mobile_headers(user) }

  before { sign_in_as(user) }

  it 'clears an unused default gym when the owner deletes it through the website or API' do
    user.update!(default_gym: gym)
    equipment_id = machine.id
    delete gym_path(gym)
    expect(response).to redirect_to(gyms_path)
    expect(flash[:notice]).to eq('Gym deleted.')
    expect(user.reload.default_gym_id).to be_nil
    expect(Machine.exists?(equipment_id)).to be(false)

    api_gym = user.gyms.create!(name: 'Another default gym')
    user.update!(default_gym: api_gym)
    delete "/api/v1/library/gyms/#{api_gym.id}", headers: headers
    expect(response).to have_http_status(:no_content)
    expect(user.reload.default_gym_id).to be_nil
    expect(Gym.exists?(api_gym.id)).to be(false)
  end

  it 'keeps the gym and equipment attached to workout history on both clients' do
    workout = workouts(:active_logging)
    entry = workout_exercises(:active_logging)
    get gyms_path
    delete_form = Nokogiri::HTML5(response.body).at_css(%(form[action="#{gym_path(history_gym)}"][data-turbo-frame="_top"]))
    expect(delete_form.at_css('input[name="_method"]')['value']).to eq('delete')
    delete gym_path(history_gym)
    expect(response).to redirect_to(gyms_path)
    follow_redirect!
    expect(response.body).to include('This gym or its equipment is used in workout history.')
    expect(workout.reload.gym).to eq(history_gym)
    expect(entry.reload.machine).to eq(machines(:logging_machine))

    # The session can use this equipment even after its gym is changed.
    entry.update!(machine: machine)
    delete mobile_gym, headers: headers
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to include('error' => 'gym_in_use')
    expect(entry.reload.machine).to eq(machine)
    expect(entry.exercise_sets.first.reps).to eq(9)
  end

  it 'keeps equipment referenced by a template during direct and gym deletion attempts' do
    template = user.workout_templates.create!(name: 'Cable session')
    entry = template.template_blocks.create!(position: 1).template_exercises.create!(
      exercise: exercises(:bench_press), machine: machine
    )
    user.update!(default_gym: gym)

    delete gym_machine_path(gym, machine)
    expect(response).to redirect_to(gym_path(gym))
    expect(flash[:alert]).to include('A workout template still uses this equipment')
    delete mobile_machine, headers: headers
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to include('error' => 'equipment_in_template')

    delete mobile_gym, headers: headers
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to include('error' => 'gym_equipment_in_template')
    expect(entry.reload.machine).to eq(machine)
    expect(user.reload.default_gym_id).to eq(gym.id)
  end

  it 'restores the default gym if the delete transaction fails' do
    user.update!(default_gym: gym)
    allow_any_instance_of(Gym).to receive(:destroy!).and_raise(ActiveRecord::InvalidForeignKey)

    delete mobile_gym, headers: headers

    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to include('error' => 'gym_removal_conflict')
    expect(user.reload.default_gym_id).to eq(gym.id)
    expect(gym.reload.name).to eq('Spare gym')
  end

  it 'rejects foreign deletions and still lets the owner delete unreferenced equipment' do
    stranger_headers = mobile_headers(users(:two))
    delete mobile_gym, headers: stranger_headers
    expect(response).to have_http_status(:not_found)
    delete mobile_machine, headers: stranger_headers
    expect(response).to have_http_status(:not_found)

    delete mobile_machine, headers: headers
    expect(response).to have_http_status(:no_content)
    expect(Machine.exists?(machine.id)).to be(false)
    expect(Gym.exists?(gym.id)).to be(true)
  end

  def mobile_headers(account)
    token = account.mobile_sessions.create!(expires_at: 1.day.from_now).issue.fetch(:access_token)
    { 'Authorization' => "Bearer #{token}" }
  end
end
