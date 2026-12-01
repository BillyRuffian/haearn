module Api
  module V1
    class DashboardController < BaseController
      def show
        user = mobile_user
        analytics = DashboardAnalyticsCalculator.new(user: user)
        render json: {
          unit: user.preferred_unit,
          current_weight: WeightConverter.from_kg(user.body_metrics.current_weight_kg, user.preferred_unit),
          week_comparison: analytics.cached('week_comparison'),
          streak: analytics.cached('streaks'),
          workout_frequency: analytics.cached('workout_frequency'),
          load_volume: analytics.cached('tonnage'),
          periods: analytics.cached('training_period_totals'),
          rep_ranges: analytics.cached('rep_range_distribution').map { |label, count| { label: label, count: count } },
          records: analytics.cached('pr_timeline').last(12).reverse,
          recent_workouts: recent_workouts(user),
          advanced: {
            density: analytics.cached('training_density'),
            muscle_volume: analytics.cached('muscle_volume_distribution'),
            strength_curves: analytics.cached('strength_curves'),
            lift_ratios: analytics.cached('lift_ratios').slice(:labels, :values, :reason),
            strength_scores: analytics.cached('strength_score_trend')
          }
        }
      end

      private

      def recent_workouts(user)
        user.workouts.where.not(finished_at: nil).includes(:gym).order(finished_at: :desc, id: :desc).limit(5).map do |workout|
          { id: workout.id, gym: workout.gym&.name || 'Unknown gym', started_at: workout.started_at.iso8601, finished_at: workout.finished_at.iso8601 }
        end
      end
    end
  end
end
