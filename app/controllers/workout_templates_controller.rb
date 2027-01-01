class WorkoutTemplatesController < ApplicationController
  before_action :set_template, only: [ :show, :edit, :update, :destroy, :start_workout, :reorder_blocks, :toggle_pin ]

  # GET /workout_templates
  def index
    @templates = Current.user.workout_templates.includes(
      template_blocks: { template_exercises: [ :exercise, :machine ] }
    ).recent
  end

  # GET /workout_templates/:id
  def show
    @template_blocks = @template.template_blocks.includes(
      template_exercises: [ :exercise, :machine ]
    ).ordered
    @archived_template_exercises = TemplateExercise.removed
      .joins(:template_block)
      .where(template_blocks: { workout_template_id: @template.id })
      .includes(:exercise, :machine, :template_block)
      .order(Arel.sql('template_blocks.position ASC, template_exercises.id ASC'))
  end

  # GET /workout_templates/new
  def new
    @template = Current.user.workout_templates.build
    @gyms = Current.user.gyms.ordered
  end

  # POST /workout_templates
  def create
    @template = Current.user.workout_templates.build(template_params)

    if @template.save
      redirect_to @template, notice: 'Template created successfully.'
    else
      @gyms = Current.user.gyms.ordered
      render :new, status: :unprocessable_entity
    end
  end

  # GET /workout_templates/:id/edit
  def edit
    @gyms = Current.user.gyms.ordered
  end

  # PATCH /workout_templates/:id
  def update
    if @template.update(template_params)
      redirect_to @template, notice: 'Template updated successfully.'
    else
      @gyms = Current.user.gyms.ordered
      render :edit, status: :unprocessable_entity
    end
  end

  # DELETE /workout_templates/:id
  def destroy
    if @template.destroy
      redirect_to workout_templates_path, notice: 'Template deleted successfully.'
    else
      redirect_to @template, alert: @template.errors.full_messages.to_sentence
    end
  end

  # POST /workout_templates/:id/start_workout
  # Creates a new workout, or appends the template to the active workout.
  def start_workout
    active_workout = Current.user.active_workout
    workout = WorkoutTemplateInstantiator.new(
      user: Current.user,
      workout_template: @template,
      gym: active_workout&.gym || Current.user.default_gym,
      workout: active_workout
    ).call
    notice = if active_workout
      "Added template \"#{@template.name}\" to your active workout."
    else
      "Started workout from template \"#{@template.name}\"."
    end
    redirect_to workout, notice:
  rescue ActiveRecord::RecordInvalid => error
    redirect_to @template, alert: "Failed to start workout: #{error.record.errors.full_messages.to_sentence}"
  end

  # POST /workout_templates/:id/toggle_pin
  # Pin or unpin a template for quick dashboard access
  def toggle_pin
    @template.toggle_pin!
    status = @template.pinned? ? 'pinned' : 'unpinned'

    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: turbo_stream.replace(dom_id(@template, :pin),
          partial: 'workout_templates/pin_button',
          locals: { template: @template })
      end
      format.html do
        if turbo_frame_request?
          render partial: 'workout_templates/pin_button', locals: { template: @template }
        else
          redirect_back fallback_location: @template, notice: "Template #{status}."
        end
      end
    end
  end

  # PATCH /workout_templates/:id/reorder_blocks
  # Updates block positions for drag-and-drop reordering
  def reorder_blocks
    block_ids = params[:block_ids]

    return head :bad_request unless block_ids.is_a?(Array)

    ActiveRecord::Base.transaction do
      block_ids.each_with_index do |block_id, index|
        block = @template.template_blocks.find(block_id)
        block.update!(position: index + 1)
      end
    end

    head :ok
  rescue ActiveRecord::RecordNotFound
    head :not_found
  rescue ActiveRecord::RecordInvalid
    head :unprocessable_entity
  end

  # POST /workouts/:workout_id/save_as_template
  # Creates a template from an existing workout
  def create_from_workout
    source_workout = Workout.for_member(Current.user)
      .includes(workout_blocks: { workout_exercises: [ :exercise, :machine, :exercise_sets ] })
      .find(params[:workout_id])

    template = WorkoutTemplateFromSession.build(source_workout, name: params[:name], description: params[:description])

    if template.save
      redirect_to template, notice: "Template \"#{template.name}\" created successfully."
    else
      redirect_to source_workout, alert: "Failed to create template: #{template.errors.full_messages.join(', ')}"
    end
  end

  private

  def set_template
    @template = Current.user.workout_templates.find(params[:id])
  end

  def template_params
    params.require(:workout_template).permit(:name, :description)
  end
end
