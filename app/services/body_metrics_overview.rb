class BodyMetricsOverview
  def initialize(metrics)
    @metrics = metrics
  end

  def recent_weights
    @recent_weights ||= ordered_weights.includes(:apple_health_weight_import).limit(30).to_a
  end

  def recent_measurements
    @metrics.with_measurements.ordered.order(id: :desc).includes(:apple_health_weight_import).limit(10)
  end

  def weight_trend
    @metrics.with_weight.where('measured_at >= ?', 90.days.ago).order(:measured_at, :id)
      .pluck(:id, :measured_at, :weight_kg)
  end

  def weight_changes_kg
    return {} if recent_weights.empty?

    groups = recent_weights.group_by(&:measured_at).values
    older_weight = ordered_weights.where('measured_at < ?', recent_weights.last.measured_at).pick(:weight_kg)
    groups.each_with_index.each_with_object({}) do |(entries, index), changes|
      previous = groups[index + 1]&.first&.weight_kg || older_weight
      entries.each { |entry| changes[entry.id] = entry.weight_kg - previous } if previous
    end
  end

  private

  def ordered_weights
    @metrics.with_weight.ordered.order(id: :desc)
  end
end
