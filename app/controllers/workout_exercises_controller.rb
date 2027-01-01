# Manages individual exercise entries within a workout
# Handles two types of notes: session_notes (temporary) and persistent_notes (carried forward)
# Supports moving exercises between blocks for creating/breaking supersets
class WorkoutExercisesController < ApplicationController
  include ActionView::RecordIdentifier

  before_action :set_workout
  before_action :set_workout_exercise

  # GET /workouts/:workout_id/workout_exercises/:id
  # Returns to display mode after editing notes (Turbo Stream)
  def show
    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: turbo_stream.replace(
          "workout_exercise_notes_#{@workout_exercise.id}",
          partial: 'workout_exercises/notes_display',
          locals: { workout: @workout, workout_exercise: @workout_exercise }
        )
      end
      format.html { redirect_to @workout }
    end
  end

  # GET /workouts/:workout_id/workout_exercises/:id/edit
  # Switches to inline edit form for notes (Turbo Stream)
  def edit
    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: turbo_stream.replace(
          "workout_exercise_notes_#{@workout_exercise.id}",
          partial: 'workout_exercises/notes_form',
          locals: { workout: @workout, workout_exercise: @workout_exercise }
        )
      end
      format.html { redirect_to @workout }
    end
  end

  def update
    if @workout_exercise.update(workout_exercise_params)
      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: turbo_stream.replace(
            dom_id(@workout_exercise),
            partial: 'workouts/workout_exercise',
            locals: { workout: @workout, workout_exercise: @workout_exercise, superset_label: superset_label_for(@workout_exercise) }
          )
        end
        format.html { redirect_to @workout, notice: 'Updated.' }
      end
    else
      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: turbo_stream.replace(
            dom_id(@workout_exercise),
            partial: 'workouts/workout_exercise',
            locals: { workout: @workout, workout_exercise: @workout_exercise, superset_label: superset_label_for(@workout_exercise) }
          )
        end
        format.html { redirect_to @workout, alert: 'Could not update.' }
      end
    end
  end

  # DELETE /workouts/:workout_id/workout_exercises/:id
  # Removes exercise from workout and cleans up empty blocks
  def destroy
    @workout.with_lock { @workout_exercise.remove_from_workout! }

    redirect_to @workout, notice: 'Exercise removed.'
  end

  # POST /workouts/:workout_id/workout_exercises/:id/move_to_block
  # Moves exercise to different block (for creating/breaking supersets)
  # Supports creating new block via target_block_id='new'
  def move_to_block
    target = params[:target_block_id]
    raise ActiveRecord::RecordNotFound if target.blank?

    target_id = target == 'new' ? nil : target
    @workout.with_lock { @workout_exercise.reload.move_to_block!(target_id) }

    redirect_to @workout, notice: 'Exercise moved.'
  end

  # GET/POST /workouts/:workout_id/workout_exercises/:id/swap_exercise
  # Multi-step flow: 1) Select exercise, 2) Select machine, 3) Swap in-place
  # Preserves block position, sets, and session_notes; refreshes persistent_notes
  def swap_exercise
    if request.post?
      perform_swap
    else
      if params[:select_exercise].present?
        @selected_exercise = Exercise.for_user(Current.user).find(params[:select_exercise])
        load_equipment
      else
        @exercises = Exercise.for_user(Current.user)
        @exercises = @exercises.where('LOWER(name) LIKE LOWER(?)', "%#{params[:search]}%") if params[:search].present?
        @exercises = @exercises.ordered.limit(50)
      end

      render :swap_exercise
    end
  end

  def change_equipment
    if request.post?
      machine_id = params[:machine_id]
      unless machine_id.nil? || (machine_id.is_a?(String) && machine_id.match?(/\A[1-9]\d*\z/))
        return head :bad_request
      end

      entry = @workout_exercise.change_equipment!(machine_id)
      if entry
        redirect_to workout_path(@workout, anchor: dom_id(entry)), notice: 'Equipment updated.', status: :see_other
      else
        redirect_to @workout, alert: 'This workout has already finished.', status: :see_other
      end
    elsif @workout.in_progress?
      @changing_equipment = true
      @selected_exercise = @workout_exercise.exercise
      load_equipment(excluding: @workout_exercise.machine_id)
      render :swap_exercise
    else
      redirect_to @workout
    end
  end

  # POST /workouts/:workout_id/workout_exercises/:id/generate_warmups
  # Auto-generates warmup sets based on target working weight
  def generate_warmups
    created_sets = @workout.with_lock do
      @workout_exercise.reload
      if params.key?(:expected_machine_id) && params[:expected_machine_id].to_s != @workout_exercise.machine_id.to_s
        next
      end

      WarmupGenerator.create_for(workout_exercise: @workout_exercise, working_weight_kg: warmup_working_weight_kg)
    end
    unless created_sets
      return redirect_to workout_path(@workout, anchor: dom_id(@workout_exercise)),
        alert: 'Equipment changed. Review the current equipment before generating warmups.', status: :see_other
    end

    respond_to do |format|
      if created_sets.any?
        @workout.reload
        format.turbo_stream do
          render turbo_stream: [
            # Append each warmup set
            *created_sets.map.with_index do |set, idx|
              turbo_stream.append(
                "sets_list_#{@workout_exercise.id}",
                partial: 'exercise_sets/exercise_set',
                locals: {
                  set: set,
                  workout_exercise: @workout_exercise,
                  workout: @workout,
                  index: idx + 1
                }
              )
            end,
            # Update workout stats
            turbo_stream.replace(
              'workout_stats',
              partial: 'workouts/stats',
              locals: { workout: @workout }
            ),
            # Hide the warmup generator form
            turbo_stream.update(
              "warmup_generator_#{@workout_exercise.id}",
              html: ''
            ),
            turbo_stream.append(
              dom_id(@workout_exercise),
              partial: 'exercise_sets/set_added_marker',
              locals: { workout_exercise: @workout_exercise, restart_timer: false }
            )
          ]
        end
        format.html { redirect_to @workout, notice: "#{created_sets.count} warmup sets added." }
      else
        format.turbo_stream do
          render turbo_stream: turbo_stream.update(
            "warmup_generator_#{@workout_exercise.id}",
            html: "<div class='alert alert-warning small'>Could not generate warmups. Working weight may be too light.</div>"
          )
        end
        format.html { redirect_to @workout, alert: 'Could not generate warmups.' }
      end
    end
  end

  private

  def set_workout
    @workout = Workout.for_member(Current.user).find(params[:workout_id])
  end

  def set_workout_exercise
    @workout_exercise = @workout.workout_exercises.find(params[:id])
  end

  def load_equipment(excluding: nil)
    scope = @workout.gym.machines.active.with_attached_photos
    scope = scope.where.not(id: excluding) if excluding
    recent_ids = @workout.gym.recently_used_machine_ids(@selected_exercise)
    @machines = scope.ordered
    @recent_machines = scope.in_order_of(:id, recent_ids)
  end

  def warmup_working_weight_kg
    if @workout_exercise.machine
      WeightConverter.machine_to_kg(params[:working_weight].to_f, @workout_exercise.machine,
        fallback_unit: Current.user.preferred_unit)
    elsif params[:working_weight].present?
      WeightConverter.to_kg(params[:working_weight].to_f, Current.user.preferred_unit)
    else
      params[:working_weight_kg].to_f
    end
  end

  # Compute superset label (e.g. "A1", "A2") for re-rendering the workout_exercise partial
  def superset_label_for(workout_exercise)
    block = workout_exercise.workout_block
    return nil unless block.workout_exercises.count > 1

    index = block.workout_exercises.order(:position).pluck(:id).index(workout_exercise.id)
    "#{(block.position + 64).chr}#{index + 1}"
  end

  # Swaps exercise and/or machine on existing workout_exercise
  # Preserves block position, sets, and session_notes
  # Refreshes persistent_notes from new exercise+machine history
  def perform_swap
    @workout.with_lock do
      exercise = Exercise.for_user(Current.user).find(params[:exercise_id])
      machine = @workout.gym.machines.active.find(params[:machine_id]) if params[:machine_id].present?
      @workout_exercise.reload.replace_context!(exercise: exercise, machine: machine)
    end

    redirect_to @workout, notice: 'Exercise swapped.'
  end

  # Strong params for both types of notes
  # session_notes: specific to this workout ("elbow hurt on set 3")
  # persistent_notes: carried to future workouts ("use neutral grip handle")
  def workout_exercise_params
    params.require(:workout_exercise).permit(:session_notes, :persistent_notes, :grip_width, :stance, :incline_angle, :bar_type)
  end
end
