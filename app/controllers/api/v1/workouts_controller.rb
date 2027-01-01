module Api
  module V1
    class WorkoutsController < BaseController
      TRACKING_NUMBERS = MobileWorkoutSetPayload::TRACKING_NUMBERS
      TRACKING_FLAGS = MobileWorkoutSetPayload::TRACKING_FLAGS
      TRACKING_FIELDS = MobileWorkoutSetPayload::TRACKING_FIELDS

      before_action :find_workout, only: %i[
        show finish repeat continue update_notes update_times change_gym reorder_blocks destroy share_text save_template add_exercise remove_exercise replace_exercise change_equipment move_exercise equipment exercise_equipment exercise_context generate_warmups update_exercise_notes update_variations create_set update_set duplicate_set delete_set
      ]

      def index
        workouts = Workout.for_member(mobile_user)
        records = workouts.preload(:gym).recent.limit(50)
        render json: { active_id: workouts.in_progress.pick(:id), workouts: records.map { |record| summary(record) } }
      end

      def history
        workouts = Workout.for_member(mobile_user).order(started_at: :desc, id: :desc)
        workouts = workouts.completed unless include_active_history?
        filtered = filter_history(workouts)
        workouts = filtered
        if params.key?(:before_id)
          before = workouts.find(history_id(params[:before_id]))
          workouts = workouts.where('started_at < :time OR (started_at = :time AND id < :id)', time: before.started_at, id: before.id)
        end

        page = workouts.limit(51).preload(:gym, :exercise_sets, workout_exercises: :exercise).to_a
        totals = WorkoutHistoryTotals.for(filtered)
        render json: {
          workouts: page.first(50).map { |record| summary(record).merge(history: workout_history_metrics(record)) },
          next_before_id: page.size > 50 ? page[49].id : nil,
          totals: totals.except(:volume_kg).merge(unit: mobile_user.preferred_unit, volume: mobile_user.display_weight(totals[:volume_kg]))
        }
      rescue ArgumentError
        render_error(:bad_request, 'invalid_request')
      end

      def calendar
        calendar = WorkoutCalendar.new(mobile_user, month: params[:month], zone: history_zone)
        render json: {
          month: calendar.month.strftime('%Y-%m'), today: calendar.today.iso8601,
          previous_month: calendar.previous_month&.strftime('%Y-%m'), next_month: calendar.next_month&.strftime('%Y-%m'),
          unit: mobile_user.preferred_unit,
          workout_count: calendar.month_days.sum { |day| day.workouts.size },
          training_days: calendar.month_days.size,
          volume: mobile_user.display_weight(calendar.month_days.sum(&:volume_kg)).to_f,
          days: calendar.days.map do |day|
            { date: day.date.iso8601, workout_count: day.workouts.size, active_count: day.workouts.count(&:in_progress?),
              set_count: day.set_count, volume: mobile_user.display_weight(day.volume_kg).to_f }
          end
        }
      rescue ArgumentError
        render_error(:bad_request, 'invalid_request')
      end

      def save_template
        input = params.expect(template: %i[name description])
        template = WorkoutTemplateFromSession.build(@workout, name: input[:name], description: input[:description])
        template.save!
        render json: { id: template.id, name: template.name }, status: :created
      end

      def show
        render json: detail
      end

      def create
        mobile_user.with_lock do
          @workout = Workout.active_for_member(mobile_user)
          next if @workout

          gym = mobile_user.gyms.find(params[:gym_id])
          @workout = mobile_user.workouts.create!(gym: gym, started_at: Time.current)
        end
        render json: detail
      rescue ActiveRecord::RecordNotUnique
        @workout = Workout.active_for_member(mobile_user)
        raise unless @workout

        render json: detail
      end

      def finish
        @workout.finish!
        render json: detail
      end

      def repeat
        @workout = @workout.repeat_for_owner!
        render json: detail
      rescue ActiveRecord::RecordNotUnique
        @workout = Workout.active_for_member(mobile_user)
        raise unless @workout

        render json: detail
      end

      def continue
        case @workout.continue_for_owner!
        when :too_old then render_error(:conflict, 'workout_cannot_continue')
        when :active_workout then render_error(:conflict, 'active_workout_exists')
        else render json: detail
        end
      end

      def update_notes
        notes = params[:notes]
        return render_error(:bad_request, 'invalid_request') unless notes.is_a?(String) && notes.length <= 10_000

        @workout.update!(notes: notes.presence)
        render json: detail
      end

      def update_times
        started_at = workout_timestamp(params[:started_at])
        finished_at = workout_timestamp(params[:finished_at])
        unless started_at && params.key?(:finished_at) && (params[:finished_at].nil? || finished_at)
          return render_error(:bad_request, 'invalid_request')
        end

        case @workout.correct_times(started_at: started_at, finished_at: finished_at)
        when :updated then render json: detail
        when :state_changed then render_error(:conflict, 'workout_state_changed')
        else render_error(:unprocessable_content, 'invalid_workout_times')
        end
      end

      def change_gym
        gym = mobile_user.gyms.find(params[:gym_id])
        @workout.with_lock { @workout.update!(gym: gym) }
        render json: detail
      end

      def reorder_blocks
        ids = params[:block_ids]
        return render_error(:bad_request, 'invalid_request') unless ids.is_a?(Array) && ids.all? { |id| id.is_a?(Integer) }

        result = @workout.reorder_blocks!(ids)
        return render_error(:conflict, result.to_s) unless result == :reordered

        render json: detail
      end

      def destroy
        @workout.with_lock { @workout.destroy! }
        head :no_content
      end

      def share_text
        render json: { text: WorkoutShareText.call(@workout) }
      end

      def equipment
        render json: @workout.gym.machines.active.ordered.map { |machine| { id: machine.id, name: machine.name } }
      end

      def exercise_equipment
        gym = @workout.gym
        exercise = Exercise.for_user(mobile_user).find(params[:exercise_id])
        ranks = gym.recently_used_machine_ids(exercise).each_with_index.to_h
        machines = gym.machines.active.ordered
        previews = machines.preview_photo_ids
        render json: machines.map { |machine|
          payload = { id: machine.id, name: machine.name, recent_rank: ranks[machine.id]&.succ }
          payload[:preview_photo_id] = previews[machine.id] if previews.key?(machine.id)
          payload
        }
      end

      def add_exercise
        exercise = Exercise.for_user(mobile_user).find(params[:exercise_id])
        added = @workout.with_lock do
          next unless @workout.in_progress?

          machine = @workout.gym.machines.active.find(params[:machine_id]) if params[:machine_id].present?
          block = @workout.workout_blocks.find(params[:block_id]) if params[:block_id].present?
          WorkoutExerciseAppender.call(workout: @workout, exercise: exercise, machine: machine, block: block)
        end
        return render_error(:conflict, 'workout_finished') unless added
        render json: detail, status: :created
      end

      def remove_exercise
        removed = @workout.with_lock do
          next unless @workout.in_progress?

          find_exercise.remove_from_workout!
          true
        end
        return render_error(:conflict, 'workout_finished') unless removed

        render json: detail
      end

      def replace_exercise
        exercise_id = params[:exercise_id]
        machine_id = params[:machine_id]
        unless positive_id?(exercise_id) && (machine_id.nil? || positive_id?(machine_id))
          return render_error(:bad_request, 'invalid_request')
        end

        edit_workout_exercise do |entry|
          exercise = Exercise.for_user(mobile_user).find(exercise_id)
          machine = @workout.gym.machines.active.find(machine_id) if machine_id
          entry.replace_context!(exercise: exercise, machine: machine)
        end
      end

      def move_exercise
        block_id = params[:target_block_id]
        unless params.key?(:target_block_id) && (block_id.nil? || positive_id?(block_id))
          return render_error(:bad_request, 'invalid_request')
        end

        edit_workout_exercise do |entry|
          entry.move_to_block!(block_id) if block_id || entry.workout_block.superset?
        end
      end

      def change_equipment
        machine_id = params[:machine_id]
        unless params.key?(:machine_id) && (machine_id.nil? || positive_id?(machine_id))
          return render_error(:bad_request, 'invalid_request')
        end

        entry = find_exercise.change_equipment!(machine_id)
        return render_error(:conflict, 'workout_finished') unless entry

        render json: { workout: detail, workout_exercise_id: entry.id }
      end

      def exercise_context
        entry = find_exercise
        history = WorkoutSetHistory.new(entry)
        previous = history.previous_sets.limit(100).to_a
        volume = WorkoutExerciseVolumeComparison.for(entry)
        previous_max = WeightConverter.from_kg(volume.fetch(:previous_max_volume_kg), mobile_user.preferred_unit)
        current = WeightConverter.from_kg(volume.fetch(:current_volume_kg), mobile_user.preferred_unit)
        estimated = estimated_max(entry)
        render json: {
          previous_sets: previous.map { |set| set_payload(set, entry) },
          previous_date: previous.first&.workout&.started_at&.iso8601,
          earlier_in_workout: history.earlier_in_workout?,
          current_volume: current, previous_max_volume: previous_max, volume_unit: mobile_user.preferred_unit,
          estimated_max: estimated && input_weight(estimated, entry),
          record_ids: entry.exercise_sets.select(&:weight_pr?).map(&:id)
        }
      end

      def generate_warmups
        entry = find_exercise
        weight = Float(params[:working_weight], exception: false)
        request_id = params[:client_request_id]
        unless valid_request_id?(request_id) && weight&.finite? && weight.positive?
          return render_error(:bad_request, 'invalid_request')
        end

        candidate_ids = WarmupGenerator::DEFAULT_PROGRESSION.each_index.map { |index| warmup_request_id(request_id, index) }
        outcome = @workout.with_lock do
          entry.reload
          if entry.exercise_sets.exists?(client_request_id: candidate_ids)
            next :saved
          end
          next :workout_finished unless @workout.in_progress?
          if params.key?(:logging_context) && logging_context(entry) != logging_context_input
            next :logging_context_changed
          end
          next :invalid_warmup unless entry.exercise.exercise_type == 'reps'

          kg = ExerciseSetInput.normalize({ weight_value: weight }, workout_exercise: entry,
            unit: mobile_user.preferred_unit).fetch(:weight_kg)
          warmups = WarmupGenerator.new(working_weight_kg: kg, user: mobile_user, machine: entry.machine,
            exercise: entry.exercise).generate
          next :invalid_warmup if warmups.empty?

          warmups.each_with_index do |warmup, index|
            entry.exercise_sets.create!(warmup.slice(:weight_kg, :reps, :is_warmup).merge(
              client_request_id: warmup_request_id(request_id, index), completed_at: Time.current))
          end
          :saved
        end
        return render_error(:unprocessable_entity, outcome.to_s) if outcome == :invalid_warmup
        return render_error(:conflict, outcome.to_s) unless outcome == :saved

        render json: detail
      rescue ActiveRecord::RecordNotUnique
        render_error(:conflict, 'mutation_conflict')
      end

      def create_set
        exercise = find_exercise
        request_id = params[:client_request_id]
        unless valid_request_id?(request_id)
          return render_error(:bad_request, 'invalid_request')
        end

        saved = @workout.with_lock do
          exercise.reload
          existing = exercise.exercise_sets.find_by(client_request_id: request_id)
          next :saved if existing
          next :workout_finished unless @workout.in_progress?
          if params.key?(:logging_context) && logging_context(exercise) != logging_context_input
            next :logging_context_changed
          end

          exercise.exercise_sets.create!(set_input(exercise).merge(client_request_id: request_id, completed_at: Time.current))
          :saved
        end
        return render_error(:conflict, saved.to_s) unless saved == :saved

        render json: detail
      rescue ActiveRecord::RecordNotUnique
        return render_error(:conflict, 'mutation_conflict') unless exercise.exercise_sets.exists?(client_request_id: request_id)

        render json: detail
      end

      def update_exercise_notes
        input = params.expect(workout_exercise: %i[session_notes persistent_notes])
        unless input.values.all? { |value| value.nil? || (value.is_a?(String) && value.bytesize <= 32.kilobytes) }
          return render_error(:bad_request, 'invalid_request')
        end

        find_exercise.update!(input)
        render json: detail
      end

      def update_variations
        input = params.expect(workout_exercise: WorkoutExercise::VARIATION_FIELDS)
        valid = input.to_h.all? do |field, value|
          value.nil? || (field == 'incline_angle' ? value.is_a?(Integer) : value.is_a?(String))
        end
        return render_error(:bad_request, 'invalid_request') unless valid

        edit_workout_exercise { |entry| entry.update!(input) }
      end

      def update_set
        exercise = find_exercise
        conflict = @workout.with_lock do
          exercise.reload
          next 'logging_context_changed' if params.key?(:logging_context) && logging_context(exercise) != logging_context_input

          set = exercise.exercise_sets.lock.find(params[:set_id])
          if params.key?(:expected_revision) && params[:expected_revision] != set_revision(set)
            next 'set_changed'
          end
          set.update!(set_input(exercise))
          nil
        end
        return render_error(:conflict, conflict) if conflict

        render json: detail
      end

      def duplicate_set
        exercise = find_exercise
        original = exercise.exercise_sets.find(params[:set_id])
        request_id = params[:client_request_id]
        return render_error(:bad_request, 'invalid_request') unless valid_request_id?(request_id)

        @workout.with_lock do
          next if exercise.exercise_sets.exists?(client_request_id: request_id)

          set = original.dup
          set.assign_attributes(client_request_id: request_id, position: nil, completed_at: Time.current)
          set.save!
        end
        render json: detail
      end

      def delete_set
        find_exercise.exercise_sets.find(params[:set_id]).destroy!
        render json: detail
      end

      private

      def workout_history_metrics(workout)
        {
          exercise_count: workout.workout_exercises.size,
          set_count: workout.exercise_sets.size,
          duration_minutes: workout.completed? ? workout.duration_minutes : nil,
          volume: mobile_user.display_weight(workout.total_volume_kg),
          muscle_groups: workout.muscle_groups_worked.filter_map { |group| Exercise::MUSCLE_GROUP_LABELS[group] }
        }
      end

      def include_active_history?
        case params[:include_active]
        when nil, 'false' then false
        when 'true'
          raise ArgumentError if params[:day].blank?

          true
        else
          raise ArgumentError
        end
      end

      def history_zone
        name = params[:zone].presence || 'UTC'
        zone = Time.find_zone(name) if name.is_a?(String) && name.bytesize <= 100
        raise ArgumentError unless zone

        zone
      end

      def filter_history(workouts)
        day = params[:day].presence
        from = params[:from]
        to = params[:to]
        raise ArgumentError if day && (params.key?(:from) || params.key?(:to))

        if day || params.key?(:from) || params.key?(:to)
          workouts = workouts.started_on_local_days(from: day || from, through: day || to, zone: history_zone)
        end
        if params.key?(:gym_id)
          workouts = workouts.where(gym: mobile_user.gyms.find(history_id(params[:gym_id])))
        end
        workouts
      end

      def history_id(value)
        raise ArgumentError unless value.is_a?(String) && /\A[1-9]\d{0,18}\z/.match?(value)

        id = value.to_i
        raise ArgumentError if id > 9_223_372_036_854_775_807

        id
      end

      def workout_timestamp(value)
        return unless value.is_a?(String) &&
          /\A\d{4}-\d{2}-\d{2}T(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d{1,6})?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)\z/.match?(value)

        DateTime.iso8601(value).to_time
      rescue ArgumentError
        nil
      end

      def find_workout
        @workout = Workout.for_member(mobile_user).find(params[:id])
      end

      def find_exercise
        @workout.workout_exercises.find(params[:workout_exercise_id])
      end

      def edit_workout_exercise
        edited = @workout.with_lock do
          next unless @workout.in_progress?

          yield find_exercise
          true
        end
        return render_error(:conflict, 'workout_finished') unless edited

        render json: detail
      end

      def positive_id?(value)
        value.is_a?(Integer) && value.positive?
      end

      def valid_request_id?(value)
        value.is_a?(String) && /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i.match?(value)
      end

      def set_input(exercise)
        input = params.expect(exercise_set: [ :weight_value, :reps, :duration_seconds, :distance_meters, :is_warmup,
          { details: TRACKING_FIELDS } ])
        if input.key?(:details)
          input.merge!(tracking_input(input.delete(:details)))
        end
        if input[:weight_value].present?
          value = Float(input[:weight_value], exception: false)
          unless value&.finite? && value >= 0
            raise ActionController::ParameterMissing, :weight_value
          end
          input[:weight_value] = value
        elsif input.key?(:weight_value)
          input[:weight_kg] = nil
        end
        input.delete(:weight_value) if input[:weight_value].nil?
        ExerciseSetInput.normalize(input, workout_exercise: exercise, unit: mobile_user.preferred_unit)
      end

      def tracking_input(input)
        valid_numbers = TRACKING_NUMBERS.all? { |key| input[key].nil? || (input[key].is_a?(Numeric) && input[key].finite?) }
        valid_flags = TRACKING_FLAGS.all? { |key| !input.key?(key) || [ true, false ].include?(input[key]) }
        pain_note = input[:pain_note]
        unless valid_numbers && valid_flags && (pain_note.nil? || (pain_note.is_a?(String) && pain_note.length <= 255))
          raise ActionController::ParameterMissing, :details
        end

        TRACKING_NUMBERS.index_with { |key| input[key] }.merge(
          TRACKING_FLAGS.index_with { |key| input.fetch(key, false) },
          set_type: input.fetch(:set_type, 'normal'), pain_note: pain_note.presence
        )
      end

      def warmup_request_id(request_id, index)
        "warmup:#{request_id.downcase}:#{index}"
      end

      def estimated_max(entry)
        sets = mobile_user.exercise_sets
          .joins(workout_exercise: { workout_block: :workout })
          .where(workout_exercises: { exercise_id: entry.exercise_id, machine_id: entry.machine_id })
          .where.not(workouts: { finished_at: nil })
          .where(is_warmup: false)
          .where.not(weight_kg: nil).where('exercise_sets.reps > 0')
        OneRmCalculator.best_estimated_1rm(sets)&.dig(:estimated_1rm)
      end

      def logging_context_input
        params.expect(logging_context: %i[exercise_id machine_id unit weight_ratio]).to_h.symbolize_keys
      end

      def logging_context(entry)
        { exercise_id: entry.exercise_id, machine_id: entry.machine_id,
          unit: entry.machine&.display_unit.presence || mobile_user.preferred_unit,
          weight_ratio: entry.machine&.weight_ratio&.to_f || 1.0 }
      end

      def summary(workout)
        { id: workout.id, gym: workout.gym&.name || 'Unknown gym', started_at: workout.started_at.iso8601, finished_at: workout.finished_at&.iso8601 }
      end

      def detail
        blocks = @workout.workout_blocks.includes(workout_exercises: [ :exercise, :exercise_sets, :template_exercise, { machine: :gym } ]).to_a
        execution = @workout.program_session_execution
        entries = blocks.flat_map(&:workout_exercises)
        machines = entries.filter_map(&:machine).uniq
        raise ActiveRecord::RecordNotFound if machines.any? { |machine| machine.gym.user_id != mobile_user.id }

        previews = Machine.where(id: machines.map(&:id)).preview_photo_ids
        progress = execution&.progress_rows(entries: entries)&.index_by { |row| row['template_exercise_id'] } || {}
        summary(@workout).merge(gym_id: @workout.gym_id, notes: @workout.notes, can_continue: @workout.can_continue?, supports_exercise_editing: true,
          supports_equipment_change: true, supports_coaching_status: true,
          variation_options: variation_options, program_session: program_session_payload, blocks: blocks.map do |block|
            { id: block.id, rest_seconds: block.rest_seconds,
              exercises: block.workout_exercises.sort_by(&:position).map do |exercise|
                exercise_payload(exercise, progress[exercise.template_exercise_id], previews[exercise.machine_id])
              end }
          end)
      end

      def program_session_payload
        execution = @workout.program_session_execution
        return unless execution

        { name: execution.display_name, program: execution.program_cycle.training_program.name,
          scheduled_on: execution.scheduled_on.iso8601, adherence_score: execution.adherence_score }
      end

      def variation_options
        {
          grip_widths: WorkoutExercise::GRIP_WIDTHS.map { |id| { id: id, name: id.titleize } },
          stances: WorkoutExercise::STANCES.map { |id| { id: id, name: id.titleize } },
          bar_types: WorkoutExercise::BAR_TYPE_LABELS.map { |id, name| { id: id, name: name } },
          min_angle: WorkoutExercise::INCLINE_ANGLES.min, max_angle: WorkoutExercise::INCLINE_ANGLES.max
        }
      end

      def exercise_payload(entry, prescription, preview_photo_id)
        machine = entry.machine
        unit = machine&.display_unit.presence || mobile_user.preferred_unit
        {
          id: entry.id, name: entry.exercise.name, exercise_type: entry.exercise.exercise_type,
          has_weight: entry.exercise.has_weight?, machine: machine&.name, unit: unit,
          session_notes: entry.session_notes, persistent_notes: entry.persistent_notes, logging_context: logging_context(entry),
          equipment_setup: machine&.setup_memory_summary.presence, preview_photo_id: preview_photo_id,
          form_cues: entry.exercise.cues_list,
          variations: entry.attributes.slice(*WorkoutExercise::VARIATION_FIELDS.map(&:to_s)).transform_values(&:presence),
          variation_summary: entry.variation_summary.presence,
          plate_loaded: machine&.plate_loaded? || false,
          prescription: prescription_payload(entry, prescription),
          prescription_working_set_count: prescription&.fetch('actual_sets'),
          sets: entry.exercise_sets.sort_by { |set| [ set.position, set.id ] }.map { |set| set_payload(set, entry) }
        }
      end

      def prescription_payload(entry, prescription)
        return unless prescription

        weight = prescription['target_weight_kg'].to_f
        { sets: prescription['target_sets'], reps: prescription['target_reps'],
          weight: weight.positive? ? input_weight(weight, entry) : nil }
      end

      def input_weight(kg, entry)
        if entry.machine
          WeightConverter.kg_to_machine(kg, entry.machine, fallback_unit: mobile_user.preferred_unit)
        else
          WeightConverter.from_kg(kg, mobile_user.preferred_unit)
        end
      end

      def set_revision(set)
        # An editor opened during a workout must refresh after another client finishes it.
        "#{set.id}:#{set.updated_at.utc.iso8601(6)}:#{@workout.finished_at&.utc&.iso8601(6)}"
      end

      def set_payload(set, entry)
        MobileWorkoutSetPayload.build(set, entry: entry, user: mobile_user).merge(revision: set_revision(set))
      end
    end
  end
end
