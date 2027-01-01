class WorkoutCalendar
  Day = Struct.new(:date, :workouts) do
    def set_count
      workouts.sum { |workout| workout.exercise_sets.size }
    end

    def volume_kg
      @volume_kg ||= workouts.sum(&:total_volume_kg)
    end
  end

  attr_reader :month, :today

  def initialize(user, month: nil, zone: Time.zone)
    @user = user
    @zone = zone
    @today = zone.today
    @month = month ? self.class.parse_month(month) : today.beginning_of_month
  end

  def self.parse_month(value)
    raise ArgumentError unless value.is_a?(String) && /\A\d{4}-(?:0[1-9]|1[0-2])\z/.match?(value)

    date = Date.iso8601("#{value}-01")
    raise ArgumentError unless date.year.positive?

    date
  end

  def previous_month
    month.prev_month if month.prev_month.year.positive?
  end

  def next_month
    month.next_month if month.next_month <= today.beginning_of_month.next_month
  end

  def days
    @days ||= begin
      first = month.beginning_of_week(:monday)
      last = month.end_of_month.end_of_week(:monday)
      workouts = Workout.for_member(@user).started_on_local_days(from: first.iso8601, through: last.iso8601, zone: @zone)
        .includes(:gym, :exercise_sets, :workout_exercises).order(:started_at, :id)
        .group_by { |workout| workout.started_at.in_time_zone(@zone).to_date }
      (first..last).map { |date| Day.new(date, workouts.fetch(date, [])) }
    end
  end

  def month_days
    @month_days ||= days.select { |day| day.date.month == month.month && day.workouts.any? }
  end
end
