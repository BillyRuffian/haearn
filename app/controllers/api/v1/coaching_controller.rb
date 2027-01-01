module Api
  module V1
    class CoachingController < BaseController
      before_action :find_workout

      def index
        versions = @workout.workout_analyses.newest_first.limit(10)
        render json: { review: versions.first && review(versions.first), versions: versions.map { |item| version(item) },
          live_updates: true }
      end

      def status
        latest = @workout.workout_analyses.newest_first.select(:id, :status, :updated_at).first
        render json: { status: latest&.member_status || 'none' }
      end

      def show
        render json: review(@workout.workout_analyses.find(params[:id]))
      end

      def create
        render json: review(Ai::RequestWorkoutAnalysis.call(@workout)), status: :accepted
      end

      def read
        analysis = @workout.workout_analyses.completed.find(params[:id])
        mobile_user.notifications.where(workout_analysis: analysis).unread.update_all(read_at: Time.current, updated_at: Time.current)
        head :no_content
      end

      private

      def find_workout
        @workout = Workout.for_member(mobile_user).completed.find(params[:workout_id])
      end

      def version(analysis)
        { id: analysis.id, status: analysis.member_status, created_at: analysis.created_at.iso8601 }
      end

      def review(analysis)
        published = analysis.completed? ? analysis.response_data : nil
        version(analysis).merge(
          retry_later: analysis.retry_later?, summary: published && analysis.summary,
          rating: published&.dig('overall', 'rating'),
          confidence: published&.dig('overall', 'confidence'),
          observations: published&.fetch('workout_observations', []) || [],
          recommendations: published&.fetch('programme_recommendations', []) || [],
          exercises: published ? exercise_feedback(analysis, published) : []
        )
      end

      def exercise_feedback(analysis, data)
        contexts = analysis.input_data&.fetch('exercises', []) || []
        data.fetch('exercise_feedback', []).map do |feedback|
          context = contexts.find { |candidate| candidate.values_at('exercise_id', 'machine_id') == feedback.values_at('exercise_id', 'machine_id') } || {}
          target = feedback.fetch('next_session', {})
          unit = context['display_unit'].presence || mobile_user.preferred_unit
          weight = target['weight_kg']
          ratio = context['machine_weight_ratio'].to_f
          weight /= ratio if weight && context['machine_id'] && ratio.positive?
          {
            exercise: feedback.fetch('exercise_name'), machine: context['machine_name'], status: feedback['status'],
            summary: feedback['summary'], observations: feedback.fetch('observations', []),
            target_weight: WeightConverter.from_kg(weight, unit), unit: unit, target_sets: target['sets'],
            target_reps: target['target_reps'], instruction: target['instruction']
          }
        end
      end
    end
  end
end
