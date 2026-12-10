require 'rails_helper'

RSpec.describe 'Template target weight units', type: :request do
  let(:user) { users(:system) }
  let(:template) { user.workout_templates.create!(name: 'Strength') }
  let(:collection) { workout_template_template_exercises_path(template) }

  before do
    user.update!(preferred_unit: 'lbs')
    sign_in_as user
  end

  it 'stores a pound target in kilograms and renders pounds when reopening the editor' do
    get new_workout_template_template_exercise_path(template)
    expect(response.body).to include('Weight (lbs)')

    post collection, params: { template_exercise: { exercise_id: exercises(:system_press).id,
      target_weight: '100', target_weight_unit: 'lbs' } }
    expect(response).to redirect_to(workout_template_path(template))
    entry = template.template_exercises.sole
    expect(entry.target_weight_kg).to eq(45.36.to_d)

    get edit_workout_template_template_exercise_path(template, entry)
    form = Nokogiri::HTML(response.body)
    expect(form.at_css('label[for="template_exercise_target_weight"]').text).to eq('Weight (lbs)')
    expect(form.at_css('#template_exercise_target_weight')['value'].to_d).to eq(100.to_d)
    expect(form.at_css('#template_exercise_target_weight_unit')['value']).to eq('lbs')

    user.update!(preferred_unit: 'kg')
    patch workout_template_template_exercise_path(template, entry),
      params: { template_exercise: { target_weight: '110', target_weight_unit: 'lbs' } }
    expect(response).to redirect_to(workout_template_path(template))
    expect(entry.reload.target_weight_kg).to eq(49.90.to_d)
  end

  it 'keeps canonical clients compatible and distinguishes zero from a cleared target' do
    post collection, params: { template_exercise: { exercise_id: exercises(:system_press).id, target_weight_kg: 50 } }
    expect(response).to redirect_to(workout_template_path(template))
    entry = template.template_exercises.sole
    path = workout_template_template_exercise_path(template, entry)
    expect(entry.target_weight_kg).to eq(50.to_d)

    patch path, params: { template_exercise: { target_weight: '0', target_weight_unit: 'lbs' } }
    expect(entry.reload.target_weight_kg).to eq(0.to_d)
    patch path, params: { template_exercise: { target_weight: '', target_weight_unit: 'lbs' } }
    expect(entry.reload.target_weight_kg).to be_nil
  end

  it 'rejects bad values and unsupported units without leaving an empty block' do
    [ [ 'text', 'lbs' ], [ '50', 'oz' ], [ '-1', 'lbs' ], [ 'Infinity', 'kg' ] ].each do |weight, unit|
      expect do
        post collection, params: { template_exercise: { exercise_id: exercises(:system_press).id,
          target_weight: weight, target_weight_unit: unit } }
      end.not_to change(TemplateBlock, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include('Target weight kg is not a number')
    end
  end
end
