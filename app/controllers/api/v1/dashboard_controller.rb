module Api
  module V1
    class DashboardController < BaseController
      def show
        user = mobile_user
        analytics = DashboardAnalyticsCalculator.new(user: user)
        records = analytics.cached('pr_timeline')
        overview = DashboardPageDataBuilder.new(user: user, analytics_fetcher: analytics.method(:cached)).overview_data(records)
        render json: {
          unit: user.preferred_unit,
          prs_this_month: overview.fetch(:prs_this_month),
          today_session: overview.fetch(:today_session),
          current_weight: WeightConverter.from_kg(user.body_metrics.current_weight_kg, user.preferred_unit),
          week_comparison: analytics.cached('week_comparison'),
          streak: analytics.cached('streaks'),
          workout_frequency: analytics.cached('workout_frequency'),
          load_volume: analytics.cached('tonnage'),
          periods: analytics.cached('training_period_totals'),
          rep_ranges: analytics.cached('rep_range_distribution').map { |label, count| { label: label, count: count } },
          records: records.last(12).reverse.map { |record| record.except(:exercise_id) },
          personal_record_timeline: records,
          recent_workouts: recent_workouts(user),
          advanced: {
            density: analytics.cached('training_density'),
            muscle_volume: analytics.cached('muscle_volume_distribution'),
            strength_curves: analytics.cached('strength_curves'),
            lift_ratios: analytics.cached('lift_ratios').slice(:labels, :values, :reason),
            strength_scores: analytics.cached('strength_score_trend'),
            history_signals: history_signals(analytics)
          }
        }
      end

      private

      def history_signals(analytics)
        consistency = analytics.cached('consistency')
        {
          weeks: consistency.fetch(:twelve_weeks).map { |row| row.slice(:label, :count) },
          weekdays: consistency.fetch(:day_pattern).map { |row| { label: row.fetch(:day), count: row.fetch(:count) } },
          exercise_frequency: analytics.cached('exercise_frequency').map { |row| { label: row.fetch(:exercise), count: row.fetch(:count) } },
          session_durations: analytics.session_durations,
          muscle_recency: analytics.cached('muscle_group_volume').filter_map do |muscle, row|
            label = Exercise::MUSCLE_GROUP_LABELS[muscle]
            { muscle: label, days_since: row.fetch(:days_since) } if label
          end,
          muscle_balance: analytics.cached('muscle_balance').map { |row| row.slice(:muscle, :value) }
        }
      end

      def recent_workouts(user)
        user.workouts.where.not(finished_at: nil).includes(:gym).order(finished_at: :desc, id: :desc).limit(5).map do |workout|
          { id: workout.id, gym: workout.gym&.name || 'Unknown gym', started_at: workout.started_at.iso8601, finished_at: workout.finished_at.iso8601 }
        end
      end
    end
  end
end
