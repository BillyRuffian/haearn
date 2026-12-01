module Api
  module V1
    class TemplatesController < BaseController
      before_action :find_template, except: %i[index create]

      def index
        render json: mobile_user.workout_templates.recent.map { |template| summary(template) }
      end

      def show
        render json: detail
      end

      def create
        @template = mobile_user.workout_templates.create!(template_input)
        render json: detail, status: :created
      end

      def update
        @template.update!(template_input)
        render json: detail
      end

      def destroy
        unless @template.destroy
          return render json: { error: 'validation_failed', details: @template.errors.full_messages }, status: :unprocessable_entity
        end

        head :no_content
      end

      def start
        workout = mobile_user.with_lock do
          active = mobile_user.active_workout
          gym_id = params[:gym_id].presence || mobile_user.default_gym_id
          gym = active ? active.gym : mobile_user.gyms.find(gym_id)
          WorkoutTemplateInstantiator.new(user: mobile_user, workout_template: @template, gym: gym, workout: active).call
        end
        render json: { workout_id: workout.id }
      end

      def add_exercise
        attributes = exercise_input
        block_id = attributes.delete(:block_id)
        @template.with_lock do
          block = if block_id.present?
            @template.template_blocks.find(block_id)
          else
            @template.template_blocks.create!(position: @template.all_template_blocks.maximum(:position).to_i + 1, rest_seconds: 90)
          end
          block.template_exercises.create!(attributes)
        end
        render json: detail, status: :created
      end

      def update_exercise
        @template.template_exercises.find(params[:exercise_id]).update!(exercise_input.except(:block_id))
        render json: detail
      end

      def archive_exercise
        @template.template_exercises.find(params[:exercise_id]).update!(removed_at: Time.current)
        render json: detail
      end

      def restore_exercise
        restored = archived.find(params[:exercise_id])
        verify_exercise!(restored.exercise_id, restored.machine_id)
        restored.restore_to_template!
        render json: detail
      end

      def archive_block
        @template.template_blocks.find(params[:block_id]).remove_from_template!
        render json: detail
      end

      def reorder
        requested = params.expect(block_ids: []).map { |id| Integer(id, exception: false) }
        @template.with_lock do
          blocks = @template.template_blocks.index_by(&:id)
          unless requested.size == blocks.size && requested.to_set == blocks.keys.to_set
            return render_error(:bad_request, 'invalid_block_order')
          end

          requested.each_with_index { |id, index| blocks.fetch(id).update!(position: index + 1) }
        end
        render json: detail
      end

      private

      def find_template
        @template = mobile_user.workout_templates.find(params[:id])
      end

      def template_input
        params.expect(template: %i[name description pinned])
      end

      def exercise_input
        input = params.expect(exercise: %i[exercise_id machine_id block_id target_sets target_reps target_weight_kg persistent_notes])
        verify_exercise!(input[:exercise_id], input[:machine_id])
        input
      end

      def verify_exercise!(exercise_id, machine_id)
        Exercise.for_user(mobile_user).find(exercise_id) if exercise_id.present?
        Machine.where(gym_id: mobile_user.gym_ids).find(machine_id) if machine_id.present?
      end

      def archived
        TemplateExercise.removed.joins(:template_block).where(template_blocks: { workout_template_id: @template.id })
      end

      def summary(template)
        { id: template.id, name: template.name, description: template.description, pinned: template.pinned? }
      end

      def detail
        blocks = @template.template_blocks.ordered.includes(template_exercises: [ :exercise, { machine: :gym } ])
        summary(@template).merge(
          blocks: blocks.map do |block|
            { id: block.id, rest_seconds: block.rest_seconds,
              exercises: block.template_exercises.filter_map { |entry| serialize_exercise(entry) } }
          end,
          archived_exercises: archived.includes(:exercise, machine: :gym).order(:id).filter_map { |entry| serialize_exercise(entry) }
        )
      end

      def serialize_exercise(entry)
        return unless entry.references_available_to?(mobile_user)

        { id: entry.id, exercise_id: entry.exercise_id, name: entry.exercise.name,
          machine_id: entry.machine_id, machine: entry.machine&.name, target_sets: entry.target_sets,
          target_reps: entry.target_reps, target_weight_kg: entry.target_weight_kg&.to_f, persistent_notes: entry.persistent_notes }
      end
    end
  end
end
