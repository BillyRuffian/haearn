# Handles CRUD operations for individual exercise sets within workout exercises
# Uses Turbo Streams for smooth, inline editing without full page reloads
class ExerciseSetsController < ApplicationController
  include ActionView::RecordIdentifier
  include OfflineWorkoutReplay

  before_action :verify_offline_workout_owner, only: :create, if: :offline_workout_replay?
  before_action :set_workout_and_exercise
  before_action :set_exercise_set, only: %i[edit update destroy duplicate]

  # POST /workouts/:workout_id/workout_exercises/:workout_exercise_id/exercise_sets
  # Creates a new set and updates the workout stats via Turbo Stream
  def create
    return create_offline_set if offline_workout_replay?

    result = @workout.with_lock do
      @workout_exercise.reload
      @exercise_set = existing_logged_set
      next :replayed if @exercise_set
      next :equipment_changed if equipment_changed?

      @exercise_set = build_logged_set
      @exercise_set.save ? :saved : :invalid
    end

    if result == :replayed
      respond_to_replayed_create
      return
    end

    if result == :equipment_changed
      redirect_to workout_path(@workout, anchor: dom_id(@workout_exercise)),
        alert: 'Equipment changed. Review the current equipment before logging this set.', status: :see_other
      return
    end

    respond_to do |format|
      if result == :saved
        @workout.reload # Reload to get updated counts for stats display
        index = @workout_exercise.exercise_sets.count
        # Return multiple Turbo Streams: append new set, reset form, update stats
        format.turbo_stream do
          streams = [
            turbo_stream.append("sets_list_#{@workout_exercise.id}",
              partial: 'exercise_sets/exercise_set',
              locals: { set: @exercise_set, workout_exercise: @workout_exercise, workout: @workout, index: index }),
            turbo_stream.replace("new_set_#{@workout_exercise.id}",
              partial: 'exercise_sets/form',
              locals: {
                workout_exercise: @workout_exercise,
                workout: @workout,
                set: @workout_exercise.exercise_sets.build
              }),
            turbo_stream.replace('workout_stats',
              partial: 'workouts/stats',
              locals: { workout: @workout })
          ]

          # Hide warmup generator after first set is logged
          if @workout_exercise.exercise_sets.count == 1
            streams << turbo_stream.remove("warmup_generator_#{@workout_exercise.id}")
          end

          append_volume_comparison_stream(streams)
          append_set_added_stream(streams)
          render turbo_stream: streams
        end
        format.html { redirect_to workout_path(@workout) }
      else
        format.turbo_stream do
          render turbo_stream: turbo_stream.replace("new_set_#{@workout_exercise.id}",
            partial: 'exercise_sets/form',
            locals: {
              workout_exercise: @workout_exercise,
              workout: @workout,
              set: @exercise_set
            })
        end
        format.html { redirect_to workout_path(@workout), alert: 'Could not save set.' }
      end
    end
  end

  # GET /workouts/:workout_id/workout_exercises/:workout_exercise_id/exercise_sets/:id/edit
  # Replaces set display with inline edit form via Turbo Frame
  def edit
    # Calculate the set number for display (1-indexed)
    index = @workout_exercise.exercise_sets.order(:created_at).pluck(:id).index(@exercise_set.id) + 1
    render partial: 'exercise_sets/edit_form',
           locals: { set: @exercise_set, workout_exercise: @workout_exercise, workout: @workout, index: index }
  end

  # PATCH /workouts/:workout_id/workout_exercises/:workout_exercise_id/exercise_sets/:id
  # Updates set and refreshes both the set display and workout stats
  def update
    respond_to do |format|
      if @exercise_set.update(exercise_set_params)
        @workout.reload # Reload to get updated volume for stats
        # Calculate set number again after update
        index = @workout_exercise.exercise_sets.order(:created_at).pluck(:id).index(@exercise_set.id) + 1
        format.turbo_stream do
          streams = [
            turbo_stream.replace(@exercise_set,
              partial: 'exercise_sets/exercise_set',
              locals: { set: @exercise_set, workout_exercise: @workout_exercise, workout: @workout, index: index }),
            turbo_stream.replace('workout_stats',
              partial: 'workouts/stats',
              locals: { workout: @workout })
          ]

          append_volume_comparison_stream(streams)
          render turbo_stream: streams
        end
        format.html { redirect_to workout_path(@workout) }
      else
        format.turbo_stream do
          render turbo_stream: turbo_stream.replace(@exercise_set,
            partial: 'exercise_sets/edit_form',
            locals: { set: @exercise_set, workout_exercise: @workout_exercise, workout: @workout })
        end
        format.html { redirect_to workout_path(@workout), alert: 'Could not update set.' }
      end
    end
  end

  # DELETE /workouts/:workout_id/workout_exercises/:workout_exercise_id/exercise_sets/:id
  # Removes set and updates workout stats
  def destroy
    @exercise_set.destroy
    @workout.reload # Reload to get updated counts for stats

    respond_to do |format|
      format.turbo_stream do
        streams = [
          turbo_stream.remove(@exercise_set),
          turbo_stream.replace('workout_stats',
            partial: 'workouts/stats',
            locals: { workout: @workout })
        ]

        append_volume_comparison_stream(streams)
        render turbo_stream: streams
      end
      format.html { redirect_to workout_path(@workout) }
    end
  end

  # POST /workouts/:workout_id/workout_exercises/:workout_exercise_id/exercise_sets/:id/duplicate
  # Copies the set with a new position and timestamp
  def duplicate
    new_set = @exercise_set.dup
    new_set.client_request_id = nil
    new_set.position = @workout_exercise.exercise_sets.count + 1
    new_set.completed_at = Time.current

    if new_set.save
      @workout.reload
      index = @workout_exercise.exercise_sets.count

      respond_to do |format|
        format.turbo_stream do
          streams = [
            turbo_stream.append("sets_list_#{@workout_exercise.id}",
              partial: 'exercise_sets/exercise_set',
              locals: { set: new_set, workout_exercise: @workout_exercise, workout: @workout, index: index }),
            turbo_stream.replace('workout_stats',
              partial: 'workouts/stats',
              locals: { workout: @workout })
          ]

          append_volume_comparison_stream(streams)
          append_set_added_stream(streams)
          render turbo_stream: streams
        end
        format.html { redirect_to workout_path(@workout) }
      end
    else
      redirect_to workout_path(@workout), alert: 'Could not duplicate set.'
    end
  end

  private

  def create_offline_set
    return head :unprocessable_content if exercise_set_params[:client_request_id].blank?

    result = @workout.with_lock do
      @workout_exercise.reload
      next :ok if existing_logged_set
      next :conflict if @workout.completed? || equipment_changed?

      build_logged_set.save ? :ok : :unprocessable_content
    end
    result == :ok ? acknowledge_offline_workout(@workout) : head(result)
  end

  def equipment_changed?
    params.key?(:expected_machine_id) && params[:expected_machine_id].to_s != @workout_exercise.machine_id.to_s
  end

  def existing_logged_set
    request_id = exercise_set_params[:client_request_id]
    @workout_exercise.exercise_sets.find_by(client_request_id: request_id) if request_id.present?
  end

  def build_logged_set
    @workout_exercise.exercise_sets.build(exercise_set_params.merge(
      position: @workout_exercise.exercise_sets.count + 1, completed_at: Time.current
    ))
  end

  # Load workout and workout_exercise from nested route params
  def set_workout_and_exercise
    @workout = Workout.for_member(Current.user).find(params[:workout_id])
    @workout_exercise = @workout.workout_exercises.find(params[:workout_exercise_id])
  end

  def set_exercise_set
    @exercise_set = @workout_exercise.exercise_sets.find(params[:id])
  end

  # Re-render the workout exercise card to reflect current and maximum volume.
  def append_volume_comparison_stream(streams)
    @workout_exercise.reload
    template_id = @workout_exercise.template_exercise_id
    prescription = if template_id
      @workout.program_session_execution&.progress_rows&.find { |row| row['template_exercise_id'] == template_id }
    end
    streams << turbo_stream.replace(dom_id(@workout_exercise),
      partial: 'workouts/workout_exercise',
      locals: {
        workout_exercise: @workout_exercise,
        workout: @workout,
        superset_label: superset_label_for(@workout_exercise),
        volume_comparison: WorkoutExerciseVolumeComparison.for(@workout_exercise),
        prescription: prescription
      })
    return unless prescription

    progress = "#{prescription['actual_sets']}/#{prescription['target_sets']} sets"
    @workout.workout_exercises.where(template_exercise_id: template_id).where.not(id: @workout_exercise.id).ids.each do |entry_id|
      streams << turbo_stream.update("workout_exercise_prescription_#{entry_id}", progress)
    end
  end

  def append_set_added_stream(streams)
    streams << turbo_stream.append(dom_id(@workout_exercise),
      partial: 'exercise_sets/set_added_marker',
      locals: { workout_exercise: @workout_exercise })
  end

  # Compute superset label (e.g. "A1", "A2") for re-rendering the workout_exercise partial
  def superset_label_for(workout_exercise)
    block = workout_exercise.workout_block
    return nil unless block.workout_exercises.count > 1

    index = block.workout_exercises.order(:position).pluck(:id).index(workout_exercise.id)
    "#{(block.position + 64).chr}#{index + 1}"
  end

  # Strong params with weight conversion logic
  # Converts user's input weight (in their preferred unit) to kg for database storage
  # Handles machine-specific weight ratios (e.g., 2:1 pulley systems)
  def exercise_set_params
    permitted = params.require(:exercise_set).permit(
      :client_request_id,
      :weight_kg, :weight_value, :reps, :duration_seconds, :distance_meters,
      :is_warmup, :rpe, :rir,
      :is_amrap, :set_type,
      :tempo_eccentric, :tempo_pause_bottom, :tempo_concentric, :tempo_pause_top,
      :belt, :knee_sleeves, :wrist_wraps, :straps,
      :is_failed, :spotter_assisted, :pain_flag, :is_bfr,
      :partial_reps, :pain_note, :band_tension_kg, :chain_weight_kg
    )

    ExerciseSetInput.normalize(permitted, workout_exercise: @workout_exercise, unit: Current.user.preferred_unit)
  end

  def respond_to_replayed_create
    respond_to do |format|
      format.turbo_stream { head :no_content }
      format.html { redirect_to workout_path(@workout) }
    end
  end
end
