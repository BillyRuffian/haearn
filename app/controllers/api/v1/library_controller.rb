module Api
  module V1
    class LibraryController < BaseController
      EXERCISE_PAGE_SIZE = 50

      def options
        render json: {
          exercise_types: Exercise::EXERCISE_TYPES,
          muscle_groups: Exercise::MUSCLE_GROUPS,
          lift_keys: Exercise::STRENGTH_LIFT_KEYS,
          equipment_types: Machine::EQUIPMENT_TYPES
        }
      end

      def gyms
        render json: mobile_user.gyms.ordered.map { |gym| gym_payload(gym) }
      end

      def show_gym
        gym = find_gym
        machines = gym.machines.ordered
        previews = machines.preview_photo_ids
        rows = machines.map do |machine|
          payload = machine_payload(machine)
          payload[:preview_photo_id] = previews[machine.id] if previews.key?(machine.id)
          payload
        end
        render json: gym_payload(gym).merge(machines: rows)
      end

      def create_gym
        render json: gym_payload(mobile_user.gyms.create!(gym_input)), status: :created
      end

      def update_gym
        gym = find_gym
        gym.update!(gym_input)
        render json: gym_payload(gym)
      end

      def delete_gym
        case find_gym.remove_from_library!
        when :deleted then head :no_content
        when :used_in_workout then render_error(:conflict, 'gym_in_use')
        when :used_in_template then render_error(:conflict, 'gym_equipment_in_template')
        else render_error(:conflict, 'gym_removal_conflict')
        end
      end

      def default_gym
        gym = find_gym
        mobile_user.update!(default_gym: gym)
        render json: gym_payload(gym)
      end

      def create_machine
        gym = find_gym
        input = machine_input
        input[:display_unit] = mobile_user.preferred_unit if input[:display_unit].blank?
        render json: machine_payload(gym.machines.create!(input)), status: :created
      end

      def update_machine
        machine = find_machine
        machine.update!(machine_input)
        render json: machine_payload(machine)
      end

      def delete_machine
        case find_machine.remove_from_library!
        when :deleted then head :no_content
        when :used_in_template then render_error(:conflict, 'equipment_in_template')
        else render_error(:conflict, 'equipment_in_use')
        end
      end

      def machine_availability
        return render_error(:bad_request, 'invalid_request') unless [ true, false ].include?(params[:retired])

        machine = find_machine
        machine.update!(retired_at: params[:retired] ? Time.current : nil)
        render json: machine_payload(machine)
      end

      def exercises
        records = Exercise.for_user(mobile_user).ordered.order(id: :asc)
        if params[:q].is_a?(String) && params[:q].present?
          records = records.where('name LIKE ?', "%#{Exercise.sanitize_sql_like(params[:q].truncate(80, omission: ''))}%")
        end
        records = records.where(user_id: mobile_user.id) if params[:owned] == 'true'
        records = records.where(exercise_type: params[:type]) if Exercise::EXERCISE_TYPES.include?(params[:type])
        render json: records.limit(200).map { |record| exercise_payload(record) }
      end

      def search_exercises
        query, type, weighted, source, after_id = params.values_at(:q, :type, :weighted, :source, :after_id)
        return render_error(:bad_request, 'invalid_request') unless valid_exercise_search?(query, type, weighted, source, after_id)

        records = Exercise.library_for(mobile_user, query: query, type: type, weighted: weighted, source: source)
        if after_id
          anchor = records.find(after_id)
          records = records.where('name > :name OR (name = :name AND id > :id)', name: anchor.name, id: anchor.id)
        end
        matches = records.limit(EXERCISE_PAGE_SIZE + 1).to_a
        page = matches.first(EXERCISE_PAGE_SIZE)
        render json: {
          exercises: page.map { |record| exercise_payload(record) },
          next_after_id: (page.last.id if matches.size > EXERCISE_PAGE_SIZE)
        }
      end

      def create_exercise
        render json: exercise_payload(mobile_user.exercises.create!(exercise_input)), status: :created
      end

      def exercise_history
        exercise = Exercise.for_user(mobile_user).find(params[:id])
        equipment = params.fetch(:equipment, 'all')
        before_id = params[:before_id]
        unless equipment.is_a?(String) && equipment.match?(/\A(?:all|none|[1-9]\d{0,18})\z/) &&
            (before_id.nil? || before_id.is_a?(String) && before_id.match?(/\A[1-9]\d{0,18}\z/))
          return render_error(:bad_request, 'invalid_request')
        end

        options = { exercise: exercise, user: mobile_user, equipment: equipment, before_id: before_id }
        result = MobileExerciseHistory.new(**options).payload
        render json: result.merge(exercise: exercise_payload(exercise))
      end

      def update_exercise
        exercise = mobile_user.exercises.find(params[:id])
        exercise.update!(exercise_input)
        render json: exercise_payload(exercise)
      end

      def delete_exercise
        exercise = mobile_user.exercises.find(params[:id])
        case exercise.remove_from_library!(force: params[:force] == 'true')
        when :deleted then head :no_content
        when :used_in_template then render_error(:conflict, 'exercise_in_template')
        else render_error(:conflict, 'exercise_in_use')
        end
      end

      private

      def valid_exercise_search?(query, type, weighted, source, after_id)
        (query.nil? || (query.is_a?(String) && query.length <= 80)) &&
          (type.nil? || Exercise::EXERCISE_TYPES.include?(type)) &&
          (weighted.nil? || %w[true false].include?(weighted)) &&
          (source.nil? || %w[global mine].include?(source)) &&
          (after_id.nil? || (after_id.is_a?(String) && after_id.match?(/\A[1-9]\d{0,18}\z/)))
      end

      def find_gym
        mobile_user.gyms.find(params[:gym_id] || params[:id])
      end

      def find_machine
        find_gym.machines.find(params[:id])
      end

      def gym_input
        params.expect(gym: %i[name location notes])
      end

      def machine_input
        params.expect(machine: %i[name equipment_type weight_ratio display_unit notes seat_setting pin_setting handle_setting])
      end

      def exercise_input
        input = params.expect(exercise: %i[name exercise_type has_weight description primary_muscle_group form_cues strength_lift_key])
        input[:strength_lift_key] = nil if input.key?(:strength_lift_key) && input[:strength_lift_key].blank?
        input
      end

      def gym_payload(gym)
        { id: gym.id, name: gym.name, location: gym.location, notes: gym.notes, default: gym.id == mobile_user.default_gym_id }
      end

      def machine_payload(record)
        { id: record.id, name: record.name, equipment_type: record.equipment_type, weight_ratio: record.weight_ratio&.to_f,
          display_unit: record.display_unit, notes: record.notes, seat_setting: record.seat_setting, pin_setting: record.pin_setting,
          handle_setting: record.handle_setting, retired: record.retired_at.present? }
      end

      def exercise_payload(exercise)
        { id: exercise.id, name: exercise.name, exercise_type: exercise.exercise_type, has_weight: exercise.has_weight?,
          description: exercise.description, primary_muscle_group: exercise.primary_muscle_group, form_cues: exercise.form_cues,
          strength_lift_key: exercise.strength_lift_key, owned: exercise.user_id == mobile_user.id }
      end
    end
  end
end
