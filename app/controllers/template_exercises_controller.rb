# frozen_string_literal: true

# Controller for managing exercises within workout templates
class TemplateExercisesController < ApplicationController
  before_action :set_template
  before_action :set_template_exercise, only: [ :edit, :update, :destroy ]
  before_action :set_removed_template_exercise, only: [ :restore ]

  # GET /workout_templates/:workout_template_id/exercises/new
  # Shows exercise picker modal
  def new
    @template_exercise = TemplateExercise.new
    load_new_exercise_options
  end

  # POST /workout_templates/:workout_template_id/exercises
  # Adds an exercise to the template
  def create
    attributes = template_exercise_params
    block_id = attributes.delete(:block_id)
    @template.with_lock do
      block = if block_id.present?
        @template.template_blocks.find(block_id)
      else
        @template.template_blocks.create!(position: next_block_position, rest_seconds: 90)
      end
      @template_exercise = block.template_exercises.build(attributes)
      @template_exercise.save!
    end
    redirect_to @template, notice: 'Exercise added to template.'
  rescue ActiveRecord::RecordInvalid
    @template_exercise ||= TemplateExercise.new
    load_new_exercise_options
    render :new, status: :unprocessable_entity
  end

  # GET /workout_templates/:workout_template_id/exercises/:id/edit
  # Shows form to edit exercise details
  def edit
    load_equipment
  end

  # PATCH /workout_templates/:workout_template_id/exercises/:id
  def update
    if @template_exercise.update(template_exercise_params.except(:block_id))
      redirect_to @template, notice: 'Exercise updated.'
    else
      load_equipment
      render :edit, status: :unprocessable_entity
    end
  end

  # DELETE /workout_templates/:workout_template_id/exercises/:id
  # Removes the exercise from current template behavior while preserving any
  # instantiated workout exercises that reference it as historical context.
  def destroy
    if @template_exercise.update(removed_at: Time.current)
      redirect_to @template, notice: 'Exercise removed from template.'
    else
      redirect_to @template, alert: @template_exercise.errors.full_messages.to_sentence
    end
  end

  def restore
    @template_exercise.restore_to_template!
    redirect_to @template, notice: 'Exercise restored to template.', status: :see_other
  rescue ActiveRecord::RecordInvalid => error
    redirect_to @template, alert: error.record.errors.full_messages.to_sentence, status: :see_other
  end

  private

  def set_template
    @template = Current.user.workout_templates.find(params[:workout_template_id])
  end

  def set_template_exercise
    @template_exercise = @template.template_exercises.find(params[:id])
  end

  def set_removed_template_exercise
    @template_exercise = TemplateExercise.removed
      .joins(:template_block)
      .where(template_blocks: { workout_template_id: @template.id })
      .find(params[:id])
  end

  def template_exercise_params
    input = params.require(:template_exercise).permit(
      :exercise_id,
      :machine_id,
      :target_sets,
      :target_reps,
      :target_weight_kg,
      :target_weight,
      :target_weight_unit,
      :persistent_notes,
      :block_id
    )
    unit = input.delete(:target_weight_unit)
    if input.key?(:target_weight)
      @target_weight = input.delete(:target_weight)
      @target_weight_unit = unit.presence_in(User::UNITS)
      input[:target_weight_kg] = canonical_target_weight
    end
    input
  end

  def canonical_target_weight
    return if @target_weight.blank?

    value = Float(@target_weight, exception: false)
    return 'invalid' unless @target_weight_unit && value&.finite? && value >= 0

    WeightConverter.to_kg(value, @target_weight_unit)
  end

  def load_new_exercise_options
    @template_blocks = @template.template_blocks.ordered
    @exercises = Exercise.for_user(Current.user).ordered
    load_equipment
  end

  def load_equipment
    @machines = Machine.where(gym_id: Current.user.gym_ids).ordered
  end

  def next_block_position
    @template.all_template_blocks.maximum(:position).to_i + 1
  end
end
