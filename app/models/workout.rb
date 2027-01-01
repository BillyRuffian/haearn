# == Schema Information
#
# Table name: workouts
#
#  id                           :integer          not null, primary key
#  finished_at                  :datetime
#  notes                        :text
#  started_at                   :datetime
#  created_at                   :datetime         not null
#  updated_at                   :datetime         not null
#  gym_id                       :integer          not null
#  program_session_execution_id :integer
#  user_id                      :integer          not null
#
# Indexes
#
#  index_workouts_on_created_at                    (created_at)
#  index_workouts_on_gym_id                        (gym_id)
#  index_workouts_on_one_active_per_user           (user_id) UNIQUE WHERE finished_at IS NULL
#  index_workouts_on_program_session_execution_id  (program_session_execution_id) UNIQUE
#  index_workouts_on_user_id                       (user_id)
#  index_workouts_on_user_id_and_finished_at       (user_id,finished_at)
#
# Foreign Keys
#
#  gym_id                        (gym_id => gyms.id)
#  program_session_execution_id  (program_session_execution_id => program_session_executions.id)
#  user_id                       (user_id => users.id)
#
# Supersets:
# Block with multiple exercises = superset
# User alternates between exercises in the block
# Example: Block A has [Bench Press, Bent Row]
#   Do: A1 set 1 → A2 set 1 → rest → A1 set 2 → A2 set 2 → etc.
class Workout < ApplicationRecord
  ANALYTICS_KEYS = DashboardAnalyticsCache::ANALYTICS_KEYS.freeze
  ANALYTICS_UPDATE_COLUMNS = %w[finished_at started_at gym_id user_id].freeze

  belongs_to :user
  belongs_to :gym
  belongs_to :program_session_execution, optional: true
  has_many :workout_blocks, -> { order(:position) }, dependent: :destroy
  has_many :workout_exercises, through: :workout_blocks
  has_many :exercise_sets, through: :workout_exercises
  has_many :workout_analyses, dependent: :destroy

  validates :gym, presence: { message: 'must be selected' }
  validates :user_id,
    uniqueness: {
      conditions: -> { where(finished_at: nil) },
      message: 'already has an active workout'
    },
    if: :in_progress?

  # Validate the whole session before a controller reads it or changes any sets.
  # Earlier sets may still reference equipment at another gym owned by the member.
  def self.for_member(user)
    gym_ids = user.gyms.select(:id)
    equipment = Machine.where(gym_id: gym_ids).select(:id)
    entries = WorkoutExercise.joins(:workout_block).where('workout_blocks.workout_id = workouts.id')
    invalid = entries.where.not(exercise_id: Exercise.for_user(user).select(:id))
      .or(entries.where.not(machine_id: nil).where.not(machine_id: equipment))
    user.workouts.where(gym_id: gym_ids).where(invalid.arel.exists.not)
  end

  # A hidden invalid session must not be mistaken for permission to start a second one.
  def self.active_for_member(user)
    active = user.active_workout
    for_member(user).find(active.id) if active
  end

  scope :recent, -> { order(started_at: :desc) }
  scope :completed, -> { where.not(finished_at: nil) }
  scope :in_progress, -> { where(finished_at: nil) }
  after_commit :invalidate_dashboard_analytics_cache_after_create_destroy, on: %i[create destroy]
  after_commit :invalidate_dashboard_analytics_cache_after_update, on: :update
  after_commit :request_workout_coaching, on: %i[create update],
    if: -> { completed? && previous_changes.key?('finished_at') && previous_changes['finished_at'].first.nil? }

  def self.started_on_local_days(from: nil, through: nil, zone: Time.zone)
    first_day, last_day = [ from, through ].map do |value|
      next if value.nil?
      raise ArgumentError, 'Invalid workout history date' unless value.is_a?(String) && /\A\d{4}-\d{2}-\d{2}\z/.match?(value)

      Date.iso8601(value)
    end
    raise ArgumentError, 'Workout history dates are reversed' if first_day && last_day && first_day > last_day
    return all unless first_day || last_day

    starts_at, ends_before = [ first_day, last_day&.next_day ].map do |day|
      zone.local(day.year, day.month, day.day) if day
    end
    where(started_at: starts_at...ends_before)
  end

  # Check workout state
  def in_progress?
    finished_at.nil?
  end

  def completed?
    finished_at.present?
  end

  # Check if workout can be continued (finished less than 1 hour ago)
  def can_continue?
    completed? && finished_at > 1.hour.ago
  end

  # Calculate workout duration (in seconds)
  # For in-progress workouts, calculates up to current time
  def duration
    return nil unless started_at
    (finished_at || Time.current) - started_at
  end

  # Workout duration in minutes (rounded)
  def duration_minutes
    return nil unless duration
    (duration / 60).round
  end

  # Calculate total training volume (weight × reps summed across all sets)
  # Returns value in kg
  def total_volume_kg
    exercise_sets.sum { |s| (s.weight_kg || 0) * (s.reps || 0) }
  end

  # Get list of muscle groups worked in this workout
  # Returns array of muscle group strings (e.g., ["chest", "back", "shoulders"])
  def muscle_groups_worked
    if association(:workout_exercises).loaded? && workout_exercises.all? { |entry| entry.association(:exercise).loaded? }
      return workout_exercises.filter_map { |entry| entry.exercise&.primary_muscle_group }.uniq.sort
    end

    workout_exercises
      .joins(:exercise)
      .where.not(exercises: { primary_muscle_group: nil })
      .pluck(Arel.sql('exercises.primary_muscle_group'))
      .uniq
      .sort
  end

  # Mark workout as complete by setting finished_at timestamp
  def finish!
    with_lock do
      return if completed?

      update!(finished_at: Time.current)
      program_session_execution&.complete_from_workout!
    end
  end

  def correct_times(started_at:, finished_at:, attributes: {})
    with_lock do
      next :state_changed if completed? != finished_at.present?

      now = Time.current
      unless started_at && started_at <= now && (!finished_at || finished_at.between?(started_at, now))
        errors.add(:base, 'Workout times must be in the past and the end must be at or after the start.')
        next :invalid_times
      end

      next :invalid_details unless update(attributes.merge(started_at: started_at, finished_at: finished_at))

      if saved_change_to_finished_at? && program_session_execution&.completed?
        program_session_execution.update!(completed_at: finished_at)
      end
      :updated
    end
  end

  def repeat_for_owner!
    user.with_lock do
      Workout.active_for_member(user) || user.workouts.create!(gym: gym, started_at: Time.current).tap do |copy|
        workout_blocks.includes(:workout_exercises).each do |block|
          copy_block = copy.workout_blocks.create!(position: block.position, rest_seconds: block.rest_seconds)
          block.workout_exercises.each do |entry|
            copy_block.workout_exercises.create!(entry.slice(:exercise_id, :machine_id, :position, :persistent_notes))
          end
        end
      end
    end
  end

  def continue_for_owner!
    user.with_lock do
      with_lock do
        next :too_old unless can_continue?
        next :active_workout if user.active_workout

        update!(finished_at: nil)
        program_session_execution&.update!(status: 'in_progress', completed_at: nil)
        :continued
      end
    end
  rescue ActiveRecord::RecordNotUnique
    :active_workout
  end

  def reorder_blocks!(ids)
    with_lock do
      next :workout_finished unless in_progress?

      blocks = workout_blocks.index_by(&:id)
      next :order_changed unless ids.size == blocks.size && ids.to_set == blocks.keys.to_set

      ids.each_with_index { |block_id, index| blocks.fetch(block_id).update!(position: index + 1) }
      :reordered
    end
  end

  private

  def request_workout_coaching
    Ai::RequestWorkoutAnalysis.call(self, automatic: true)
  rescue StandardError => error
    # The workout is already committed. A queue/database failure must not break logging.
    Rails.logger.error("AI coaching scheduling failed workout_id=#{id} error_class=#{error.class.name}")
  end

  def invalidate_dashboard_analytics_cache_after_create_destroy
    DashboardAnalyticsCache.invalidate_for_user!(user_id, keys: ANALYTICS_KEYS)
  end

  def invalidate_dashboard_analytics_cache_after_update
    changed_columns = previous_changes.keys
    return if (changed_columns & ANALYTICS_UPDATE_COLUMNS).empty?

    DashboardAnalyticsCache.invalidate_for_user!(user_id, keys: ANALYTICS_KEYS)
  end
end
