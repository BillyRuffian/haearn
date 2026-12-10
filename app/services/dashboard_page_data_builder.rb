# frozen_string_literal: true

# Builds the data hashes used by dashboard pages so the controller can stay
# focused on routing and rendering while the underlying analytics calculations
# remain unchanged.
class DashboardPageDataBuilder
  def initialize(user:, analytics_fetcher:)
    @user = user
    @analytics_fetcher = analytics_fetcher
  end

  def index_data
    shared_analytics = shared_analytics_data
    shared_analytics.merge(overview_data(shared_analytics.fetch(:pr_timeline_data)),
      workouts_this_week: workouts_this_week,
      volume_this_week: volume_this_week,
      current_weight_kg: @user.body_metrics.current_weight_kg,
      recent_workouts: recent_workouts
    )
  end

  def overview_data(records)
    today = Date.current
    month = today.beginning_of_month.iso8601..today.end_of_month.iso8601
    {
      prs_this_month: records.count { |record| month.cover?(record.fetch(:date)) },
      today_session: today_session_data(today)
    }
  end

  def analytics_data
    shared_analytics_data.merge(
      muscle_volume_distribution_data: analytics('muscle_volume_distribution'),
      strength_curve_data: analytics('strength_curves'),
      lift_ratio_data: analytics('lift_ratios'),
      strength_score_trend_data: analytics('strength_score_trend')
    )
  end

  private

  def shared_analytics_data
    @shared_analytics_data ||= {
      pr_timeline_data: analytics('pr_timeline'),
      workout_frequency: analytics('workout_frequency'),
      consistency_data: analytics('consistency'),
      rep_range_data: analytics('rep_range_distribution'),
      session_duration_data: DashboardAnalyticsCalculator.new(user: @user).session_durations,
      exercise_frequency_data: analytics('exercise_frequency'),
      streak_data: analytics('streaks'),
      week_comparison_data: analytics('week_comparison'),
      tonnage_data: analytics('tonnage'),
      training_period_totals: analytics('training_period_totals'),
      training_density_data: analytics('training_density'),
      muscle_group_data: analytics('muscle_group_volume'),
      muscle_balance_data: analytics('muscle_balance')
    }
  end

  def analytics(key)
    @analytics_fetcher.call(key)
  end

  def workouts_this_week
    @user.workouts
      .where(finished_at: Time.current.beginning_of_week..Time.current)
      .count
  end

  def volume_this_week
    volume = @user.workouts
      .joins(workout_exercises: :exercise_sets)
      .where(finished_at: Time.current.beginning_of_week..Time.current)
      .where(exercise_sets: { is_warmup: false })
      .sum('exercise_sets.weight_kg * exercise_sets.reps')

    display_volume(volume)
  end

  def recent_workouts
    @user.workouts
      .where.not(finished_at: nil)
      .order(finished_at: :desc)
      .limit(5)
  end

  def today_session_data(date)
    cycle = @user.active_program_cycle
    return unless cycle

    sessions = cycle.scheduled_sessions_on(date).to_a
    executions = cycle.program_session_executions.where(program_session: sessions).index_by(&:program_session_id)
    {
      date: date,
      program_name: cycle.training_program.name,
      week: cycle.week_number_on(date),
      starts_on: cycle.starts_on,
      status: today_status(cycle, date, sessions),
      sessions: sessions.map { |session| executions[session.id]&.display_name || session.display_name },
      exercise_count: sessions.sum do |session|
        execution = executions[session.id]
        (execution&.prescription || ProgramPrescription.new(program_session: session).rows).size
      end
    }
  end

  def today_status(cycle, date, sessions)
    if cycle.not_started?(date)
      'upcoming'
    elsif cycle.expired?(date)
      'cycle_ended'
    elsif sessions.empty?
      'rest_day'
    else
      'scheduled'
    end
  end

  def display_volume(volume)
    if @user.preferred_unit == 'lbs'
      (volume * 2.20462).round
    else
      volume.round
    end
  end
end
