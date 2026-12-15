# == Schema Information
#
# Table name: workout_exercises
#
#  id                   :integer          not null, primary key
#  bar_type             :string
#  grip_width           :string
#  incline_angle        :integer
#  persistent_notes     :text
#  position             :integer
#  session_notes        :text
#  stance               :string
#  created_at           :datetime         not null
#  updated_at           :datetime         not null
#  exercise_id          :integer          not null
#  machine_id           :integer
#  template_exercise_id :integer
#  workout_block_id     :integer          not null
#
# Indexes
#
#  index_workout_exercises_on_exercise_id           (exercise_id)
#  index_workout_exercises_on_machine_id            (machine_id)
#  index_workout_exercises_on_template_exercise_id  (template_exercise_id)
#  index_workout_exercises_on_workout_block_id      (workout_block_id)
#
# Foreign Keys
#
#  exercise_id           (exercise_id => exercises.id)
#  machine_id            (machine_id => machines.id)
#  template_exercise_id  (template_exercise_id => template_exercises.id)
#  workout_block_id      (workout_block_id => workout_blocks.id)
#
# Why separate notes?
# - Session notes are logged once, help with injury tracking
# - Persistent notes automatically copy to next workout for setup reminders
class WorkoutExercise < ApplicationRecord
  GRIP_WIDTHS = %w[close normal wide].freeze
  STANCES = %w[narrow normal wide sumo].freeze
  BAR_TYPE_LABELS = {
    'straight' => 'Straight Bar', 'ez_curl' => 'EZ-Curl', 'ssb' => 'SSB',
    'trap_bar' => 'Trap Bar', 'cambered' => 'Cambered', 'safety_squat' => 'Safety Squat'
  }.freeze
  BAR_TYPES = BAR_TYPE_LABELS.keys.freeze
  INCLINE_ANGLES = (-90..90).freeze
  VARIATION_FIELDS = %i[grip_width stance incline_angle bar_type].freeze
  ANALYTICS_KEYS = %w[
    pr_timeline
    exercise_frequency
    muscle_group_volume
    muscle_balance
    muscle_volume_distribution
    strength_curves
    lift_ratios
    strength_score_trend
  ].freeze
  ANALYTICS_UPDATE_COLUMNS = %w[exercise_id machine_id workout_block_id].freeze

  belongs_to :workout_block
  belongs_to :exercise
  belongs_to :machine, optional: true
  belongs_to :template_exercise, optional: true
  has_many :exercise_sets, -> { order(:position) }, dependent: :destroy

  has_one :workout, through: :workout_block

  validates :position, presence: true, numericality: { greater_than: 0 }
  validates :grip_width, inclusion: { in: GRIP_WIDTHS }, allow_nil: true, allow_blank: true
  validates :stance, inclusion: { in: STANCES }, allow_nil: true, allow_blank: true
  validates :bar_type, inclusion: { in: BAR_TYPES }, allow_nil: true, allow_blank: true
  validates :incline_angle, numericality: { greater_than_or_equal_to: INCLINE_ANGLES.min, less_than_or_equal_to: INCLINE_ANGLES.max, only_integer: true }, allow_nil: true

  scope :ordered, -> { order(:position) }
  scope :with_recorded_sets, -> { joins(:exercise_sets).distinct }

  before_validation :set_position, on: :create
  before_destroy :remember_user_id_for_cache_invalidation
  after_commit :invalidate_dashboard_analytics_cache_after_create_destroy, on: %i[create destroy]
  after_commit :invalidate_dashboard_analytics_cache_after_update, on: :update

  # Delegate methods to related models for convenience
  delegate :name, to: :exercise, prefix: true
  delegate :exercise_type, :has_weight, :reps?, :time?, :distance?, to: :exercise

  def remove_from_workout!
    self.class.transaction do
      block = workout_block
      destroy!
      block.destroy! unless block.workout_exercises.exists?
    end
  end

  def move_to_block!(target_block_id)
    self.class.transaction do
      source = workout_block
      blocks = source.workout.workout_blocks
      target = target_block_id ? blocks.find(target_block_id) : blocks.create!
      unless source.id == target.id
        update!(workout_block: target, position: target.workout_exercises.maximum(:position).to_i + 1)
        source.destroy! unless source.workout_exercises.exists?
      end
    end
  end

  def replace_context!(exercise:, machine:)
    self.exercise = exercise
    self.machine = machine
    self.persistent_notes = previous_workout_exercise&.persistent_notes
    save!
  end

  def change_equipment!(machine_id)
    session = workout
    session.with_lock do
      next unless session.in_progress?

      reload
      machine = session.gym.machines.active.find(machine_id) if machine_id.present?
      next self if self.machine_id == machine&.id

      unless exercise_sets.exists?
        replace_context!(exercise: exercise, machine: machine)
        next self
      end

      # Resume an existing entry for this setup if the athlete switches back or retries.
      session.workout_exercises.where(exercise: exercise, machine: machine, template_exercise_id: template_exercise_id)
        .order(id: :desc).first ||
        WorkoutExerciseAppender.call(workout: session, exercise: exercise, machine: machine,
          template_exercise_id: template_exercise_id)
    end
  end

  # Whether any variation modifiers are set
  def has_variations?
    grip_width.present? || stance.present? || incline_angle.present? || bar_type.present?
  end

  # Human-readable variation summary
  def variation_summary
    parts = []
    parts << grip_width_label if grip_width.present?
    parts << stance_label if stance.present?
    parts << "#{incline_angle}°" if incline_angle.present?
    parts << bar_type_label if bar_type.present?
    parts.join(' · ')
  end

  def grip_width_label
    { 'close' => 'Close Grip', 'normal' => 'Normal Grip', 'wide' => 'Wide Grip' }[grip_width]
  end

  def stance_label
    { 'narrow' => 'Narrow', 'normal' => 'Normal', 'wide' => 'Wide', 'sumo' => 'Sumo' }[stance]
  end

  def bar_type_label
    BAR_TYPE_LABELS[bar_type]
  end

  # Get only working sets (exclude warmups)
  def working_sets
    exercise_sets.where(is_warmup: false)
  end

  # Get only warmup sets
  def warmup_sets
    exercise_sets.where(is_warmup: true)
  end

  # Find the last time this exact exercise+machine combo was performed
  # Used to display previous performance during workout ("Last time: 3×225lbs")
  # Only considers finished workouts from same user
  def previous_workout_exercise
    workout.user.workout_exercises
      .with_recorded_sets
      .where(exercise_id: exercise_id, machine_id: machine_id)
      .joins(workout_block: :workout)
      .where('workouts.id != ?', workout.id)
      .where('workouts.finished_at IS NOT NULL')
      .order(Arel.sql('workouts.finished_at DESC, workouts.started_at DESC, workout_blocks.position DESC, workout_exercises.position DESC'))
      .first
  end

  # Alias for view compatibility
  alias_method :previous_exercise, :previous_workout_exercise

  # Check if this session achieved a volume PR (weight × reps)
  # @return [Boolean]
  def volume_pr?
    PrCalculator.volume_pr?(self)
  end

  # Get the best weight ever lifted for this exercise+machine combo
  # Used for showing PR indicators
  # @return [Numeric, nil]
  def previous_best_weight
    @previous_best_weight ||= PrCalculator.previous_best_weight(self)
  end

  private

  def remember_user_id_for_cache_invalidation
    @cache_invalidation_user_id = workout&.user_id
  end

  def invalidate_dashboard_analytics_cache_after_create_destroy
    user_id_for_cache = workout&.user_id || @cache_invalidation_user_id
    DashboardAnalyticsCache.invalidate_for_user!(user_id_for_cache, keys: ANALYTICS_KEYS)
  end

  def invalidate_dashboard_analytics_cache_after_update
    changed_columns = previous_changes.keys
    return if (changed_columns & ANALYTICS_UPDATE_COLUMNS).empty?

    user_id_for_cache = workout&.user_id || @cache_invalidation_user_id
    DashboardAnalyticsCache.invalidate_for_user!(user_id_for_cache, keys: ANALYTICS_KEYS)
  end

  # Auto-assign position within the block when created
  # For supersets: position determines order (A1, A2, A3)
  def set_position
    return if position.present?
    max_position = workout_block.workout_exercises.maximum(:position) || 0
    self.position = max_position + 1
  end
end
