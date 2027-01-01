# Core workout management: creating sessions, logging exercises, tracking progress
# Supports workout blocks for organizing exercises and enabling supersets
# Each workout has a start time, optional finish time, gym, and multiple workout blocks
class WorkoutsController < ApplicationController
  include OfflineWorkoutReplay

  before_action :verify_offline_workout_owner, only: %i[show finish], if: :offline_workout_replay?
  before_action :set_workout, only: %i[show edit update destroy finish continue_workout add_exercise copy reorder_blocks share_text]

  # GET /workouts
  # Lists all workouts with optional filters (gym, date range)
  def index
    workouts = Workout.for_member(Current.user).order(started_at: :desc)
    @workouts = filter_workouts(workouts).preload(:gym, :exercise_sets, workout_exercises: :exercise)
    @history_totals = WorkoutHistoryTotals.for(@workouts)
    @gyms = Current.user.gyms.ordered
    @active_workout = workouts.in_progress.first
  end

  def calendar
    @calendar = WorkoutCalendar.new(Current.user, month: params[:month].presence)
  rescue ArgumentError
    @calendar = WorkoutCalendar.new(Current.user)
  end

  # GET /workouts/:id
  # Shows workout detail with all exercises, sets, and statistics
  # This is the main workout logging interface
  def show
    if request.head? && offline_workout_replay?
      response.headers['X-Haearn-Workout-Owner'] = Current.user.id.to_s
      return head :no_content
    end

    # Eager load all nested associations for performance
    @workout_blocks = @workout.workout_blocks.includes(
      workout_exercises: [ :exercise, { machine: :photos_attachments }, :exercise_sets ]
    ).order(:position).to_a
    entries = @workout_blocks.flat_map(&:workout_exercises)
    @volume_comparisons = WorkoutExerciseVolumeComparison.for_many(entries)
    @prescription_progress = @workout.program_session_execution&.progress_rows(entries: entries)&.index_by { |row| row['template_exercise_id'] }
    @editing_notes = params[:editing_notes].present?
    if @workout.completed?
      @workout_analysis = params[:analysis_id].present? ? @workout.workout_analyses.find(params[:analysis_id]) : @workout.workout_analyses.newest_first.first
    elsif request.get? && request.format.html? && request.query_string.empty? && !turbo_frame_request? && session[:admin_session_id].blank?
      scope = workout_cache_scope
      if cookies[:haearn_workout_scope] == scope
        response.headers['X-Haearn-Offline-Workout'] = "#{scope}:#{4.hours.from_now.to_i}"
      end
    end
  end

  def new
    if (active_workout = Current.user.active_workout)
      redirect_to active_workout, notice: 'Your active workout is already in progress.'
      return
    end

    @workout = Current.user.workouts.build
    @workout.gym_id = Current.user.default_gym_id if Current.user.default_gym_id.present?
    @gyms = Current.user.gyms.ordered
  end

  # POST /workouts
  # Starts a new workout session
  def create
    if (active_workout = Current.user.active_workout)
      redirect_to active_workout, notice: 'Your active workout is already in progress.'
      return
    end

    input = params.require(:workout).permit(:gym_id, :notes)
    @workout = Current.user.workouts.build(owned_workout_attributes(input))
    @workout.started_at = Time.current

    if @workout.save
      redirect_to @workout, notice: "Workout started! Let's go! 💪"
    else
      @gyms = Current.user.gyms.ordered
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    @gyms = Current.user.gyms.ordered
  end

  def update
    input = params.require(:workout).permit(:gym_id, :notes, :started_at, :finished_at)
    attributes = owned_workout_attributes(input)
    updated = if input.key?(:started_at) || input.key?(:finished_at)
      update_workout_times(input, attributes)
    else
      @workout.update(attributes)
    end
    if updated
      redirect_to @workout, notice: 'Workout updated.'
    else
      @gyms = Current.user.gyms.ordered
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    @workout.destroy
    redirect_to workouts_path, notice: 'Workout deleted.'
  end

  # POST /workouts/:id/finish
  # Marks workout as complete by setting finished_at timestamp
  def finish
    @workout.finish!
    return acknowledge_offline_workout(@workout) if offline_workout_replay?

    redirect_to @workout, notice: 'Workout complete! 🎉'
  end
  # Continue a recently finished workout (within 1 hour)
  # Sets finished_at back to nil, making it the active workout again
  def continue_workout
    case @workout.continue_for_owner!
    when :too_old
      redirect_to @workout, alert: 'This workout was finished more than 1 hour ago and cannot be continued.'
    when :active_workout
      redirect_to Current.user.active_workout || @workout, alert: 'You already have an active workout. Finish it first.'
    else
      redirect_to @workout, notice: 'Workout continued! Keep going 💪'
    end
  end

  # GET/POST /workouts/:id/add_exercise
  # Multi-step flow: 1) Select exercise, 2) Select machine (optional), 3) Add to workout
  # Supports adding to existing block (for supersets) via to_block param
  def add_exercise
    # GET shows exercise/machine picker, POST actually adds the exercise
    if request.post?
      add_exercise_to_workout
    else
      # Check if adding to an existing block (superset)
      @target_block = params[:to_block].present? ? @workout.workout_blocks.find(params[:to_block]) : nil

      # Step 2: If exercise selected, show machine picker
      if params[:select_exercise].present?
        @selected_exercise = Exercise.for_user(Current.user).find(params[:select_exercise])
        @machines = @workout.gym.machines.active.with_attached_photos.ordered

        recent_ids = @workout.gym.recently_used_machine_ids(@selected_exercise)
        @recent_machines = @workout.gym.machines.active.with_attached_photos.in_order_of(:id, recent_ids)

        # If machine_id is also present (coming back from creating a machine), auto-add the exercise
        if params[:machine_id].present?
          @selected_machine = @workout.gym.machines.active.find_by(id: params[:machine_id])
          if @selected_machine
            # Directly add the exercise with the selected machine
            params[:exercise_id] = @selected_exercise.id
            add_exercise_to_workout
            return
          end
        end
      else
        # Step 1: Show exercise list
        @exercises = Exercise.for_user(Current.user)
        @exercises = @exercises.where('LOWER(name) LIKE LOWER(?)', "%#{params[:search]}%") if params[:search].present?
        @exercises = @exercises.ordered.limit(50)
      end

      render :add_exercise
    end
  end

  # POST /workouts/:id/copy
  # Creates new workout with same structure (blocks + exercises) but no sets
  # Preserves persistent notes but not session-specific notes or sets
  def copy
    if (active_workout = Current.user.active_workout)
      redirect_to active_workout, notice: 'Your active workout is already in progress.'
      return
    end

    redirect_to @workout.repeat_for_owner!, notice: 'Workout copied! Ready to go! 💪'
  rescue ActiveRecord::RecordInvalid
    redirect_to @workout, alert: 'Could not copy workout.'
  end

  # PATCH /workouts/:id/reorder_blocks
  # Updates block positions for drag-and-drop reordering
  # Expects block_ids array in desired order
  def reorder_blocks
    block_ids = params[:block_ids]
    return head :bad_request unless block_ids.is_a?(Array) && block_ids.all? { |id| id.to_s.match?(/\A[1-9]\d*\z/) }

    if @workout.reorder_blocks!(block_ids.map(&:to_i)) == :reordered
      head :ok
    else
      head :conflict
    end
  rescue ActiveRecord::RecordInvalid
    head :unprocessable_entity
  end

  # GET /workouts/:id/share_text
  # Returns workout as formatted text for sharing/copying
  # NOTE: This endpoint exists but is not currently used due to iOS PWA clipboard issues
  # Text is now embedded directly in HTML for synchronous clipboard access
  def share_text
    text = helpers.generate_workout_text(@workout)
    render json: { text: text }
  end

  private

  # Helper to add exercise to workout (called from add_exercise POST)
  # Handles both new blocks and adding to existing blocks (supersets)
  # Copies persistent notes from previous workout if available
  def add_exercise_to_workout
    exercise = Exercise.for_user(Current.user).find(params[:exercise_id])
    machine = params[:machine_id].present? ? @workout.gym&.machines&.active&.find(params[:machine_id]) : nil

    block = @workout.workout_blocks.find(params[:to_block]) if params[:to_block].present?
    WorkoutExerciseAppender.call(workout: @workout, exercise: exercise, machine: machine, block: block)

    redirect_to @workout
  end

  def set_workout
    @workout = Workout.for_member(Current.user).find(params[:id])
  end

  def owned_workout_attributes(input)
    attributes = input.slice(:gym_id, :notes).to_h.symbolize_keys
    attributes[:gym_id] = Current.user.gyms.find(attributes[:gym_id]).id if attributes[:gym_id].present?
    attributes
  end

  def update_workout_times(input, attributes)
    start_time = local_workout_time(input[:started_at])
    finish_time = local_workout_time(input[:finished_at])
    if input.key?(:finished_at) && !finish_time
      @workout.errors.add(:finished_at, 'must be a valid date and time')
      return false
    end

    result = @workout.correct_times(started_at: start_time, finished_at: finish_time, attributes: attributes)
    @workout.errors.add(:base, 'Workout status changed. Reload the workout before editing its times.') if result == :state_changed
    result == :updated
  end

  def local_workout_time(value)
    return unless value.is_a?(String) && /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2})?\z/.match?(value)

    parsed = Time.zone.iso8601(value)
    precision = value.length == 16 ? '%Y-%m-%dT%H:%M' : '%Y-%m-%dT%H:%M:%S'
    parsed if parsed.strftime(precision) == value
  rescue ArgumentError
    nil
  end

  def filter_workouts(workouts)
    filtered = workouts.started_on_local_days(from: params[:from].presence, through: params[:to].presence)
    return filtered unless params[:gym_id].present?

    filtered.where(gym_id: Current.user.gyms.where(id: params[:gym_id]))
  rescue ArgumentError
    @history_filter_error = 'Enter valid dates with the end date on or after the start date.'
    workouts.none
  end
end
