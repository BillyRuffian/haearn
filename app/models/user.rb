# == Schema Information
#
# Table name: users
#
#  id                       :integer          not null, primary key
#  admin                    :boolean          default(FALSE), not null
#  deactivated_at           :datetime
#  default_rest_seconds     :integer          default(90)
#  email_address            :string           not null
#  name                     :string
#  notify_ai_analysis_push  :boolean          default(TRUE), not null
#  notify_plateau           :boolean          default(TRUE), not null
#  notify_readiness         :boolean          default(TRUE), not null
#  notify_rest_timer_in_app :boolean          default(TRUE), not null
#  notify_rest_timer_push   :boolean          default(TRUE), not null
#  notify_streak_risk       :boolean          default(TRUE), not null
#  notify_volume_drop       :boolean          default(TRUE), not null
#  password_digest          :string           not null
#  preferred_unit           :string
#  progression_rep_target   :integer          default(10), not null
#  strength_scoring_sex     :string
#  weekly_summary_email     :boolean          default(FALSE), not null
#  created_at               :datetime         not null
#  updated_at               :datetime         not null
#  default_gym_id           :integer
#
# Indexes
#
#  index_users_on_admin           (admin)
#  index_users_on_created_at      (created_at)
#  index_users_on_default_gym_id  (default_gym_id)
#  index_users_on_email_address   (email_address) UNIQUE
#  index_users_on_updated_at      (updated_at)
#
# Foreign Keys
#
#  default_gym_id  (default_gym_id => gyms.id)
#
# Weight Handling:
# - All weights stored in kg in database (normalized)
# - display_weight() converts to user's preferred unit for display
# - normalize_weight() converts user input back to kg for storage
class User < ApplicationRecord
  has_secure_password
  has_many :sessions, dependent: :destroy
  has_many :mobile_sessions, dependent: :destroy
  has_many :mobile_sign_in_challenges, dependent: :delete_all
  has_many :gyms, dependent: :destroy
  has_many :exercises, dependent: :destroy  # custom exercises only
  has_many :workouts, dependent: :destroy
  has_many :workout_blocks, through: :workouts
  has_many :workout_exercises, through: :workout_blocks
  has_many :exercise_sets, through: :workout_exercises
  has_many :workout_templates, dependent: :destroy
  has_many :training_programs, dependent: :destroy
  has_many :program_cycles, through: :training_programs
  has_many :body_metrics, dependent: :destroy
  has_many :apple_health_weight_imports, dependent: :destroy
  has_many :notifications, dependent: :destroy
  has_many :push_subscriptions, dependent: :destroy
  has_many :progress_photos, dependent: :destroy
  has_many :admin_audit_logs, foreign_key: :admin_user_id, dependent: :nullify, inverse_of: :admin_user
  belongs_to :default_gym, class_name: 'Gym', optional: true
  has_many :weekly_training_reviews, dependent: :destroy

  normalizes :email_address, with: ->(e) { e.strip.downcase }

  after_update_commit :invalidate_analytics_preferences, if: -> { saved_change_to_preferred_unit? || saved_change_to_strength_scoring_sex? }
  after_update :revoke_mobile_authentication, if: -> { saved_change_to_password_digest? || saved_change_to_deactivated_at? || saved_change_to_email_address? }

  # Validations
  validates :email_address, presence: true, uniqueness: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :name, presence: true
  validates :preferred_unit, inclusion: { in: %w[kg lbs], allow_nil: true }
  validates :default_rest_seconds, numericality: {
    only_integer: true,
    greater_than_or_equal_to: 30,
    less_than_or_equal_to: 300,
    allow_nil: true
  }

  # Scopes
  scope :active, -> { where(deactivated_at: nil) }
  scope :deactivated, -> { where.not(deactivated_at: nil) }
  scope :admins, -> { where(admin: true) }

  # Supported weight units
  UNITS = %w[kg lbs].freeze
  STRENGTH_SCORING_SEXES = %w[male female].freeze

  validates :strength_scoring_sex, inclusion: { in: STRENGTH_SCORING_SEXES }, allow_nil: true

  # Rest timer configuration (prevents too short or absurdly long rest periods)
  MIN_REST_SECONDS = 30   # 30 seconds minimum
  MAX_REST_SECONDS = 300  # 5 minutes maximum
  DEFAULT_REST_SECONDS = 90  # 90 seconds default (good for most exercises)

  # Always return a unit, default to kg if not set
  def preferred_unit
    super || 'kg'
  end

  # Always return a rest time, default to 90 seconds if not set
  def default_rest_seconds
    super || DEFAULT_REST_SECONDS
  end

  # Convert weight from kg (database storage) to user's preferred unit for display
  # @param kg_value [Numeric] weight in kilograms
  # @return [Float] weight in user's preferred unit (rounded to 2 d.p.)
  def display_weight(kg_value)
    return nil if kg_value.nil?

    WeightConverter.from_kg(kg_value, preferred_unit)
  end

  # Format weight for display, showing decimals only when not a whole number
  # @param kg_value [Numeric] weight in kilograms
  # @return [String] formatted weight (e.g., "100" or "100.5" or "100.25")
  def format_weight(kg_value)
    WeightConverter.display(kg_value, user: self)
  end

  # Convert weight from user's input unit to kg for database storage
  # @param value [Numeric] weight in user's preferred unit
  # @return [Float] weight in kilograms
  def normalize_weight(value)
    return nil if value.nil?

    WeightConverter.to_kg(value, preferred_unit)
  end

  # Alias for normalize_weight (more intuitive name for conversion)
  alias_method :to_kg, :normalize_weight

  def admin?
    admin
  end

  def deactivated?
    deactivated_at.present?
  end

  def active?
    !deactivated?
  end

  private def invalidate_analytics_preferences
    keys = saved_change_to_preferred_unit? ? DashboardAnalyticsCache::ANALYTICS_KEYS : BodyMetric::ANALYTICS_KEYS
    DashboardAnalyticsCache.invalidate_for_user!(id, keys: keys)
  end

  private def revoke_mobile_authentication
    now = Time.current
    MobileAccountChallenge.where(user_id: id, consumed_at: nil).update_all(consumed_at: now)
    mobile_sessions.where(revoked_at: nil).update_all(revoked_at: now)
    MobilePushRegistration.where(mobile_session_id: mobile_sessions.select(:id)).delete_all
    mobile_sign_in_challenges.where(consumed_at: nil).update_all(consumed_at: now)
  end

  # Get all available exercises for this user (global seeded + user's custom)
  # @return [ActiveRecord::Relation<Exercise>]
  def available_exercises
    Exercise.for_user(self).ordered
  end

  # Get the user's currently in-progress workout (if any)
  # @return [Workout, nil]
  def active_workout
    workouts.in_progress.order(started_at: :desc, created_at: :desc).first
  end

  def active_program_cycle
    program_cycles.active.includes(:training_program).order(starts_on: :desc).first
  end

  # Check if user has enabled in-app notifications for a given kind
  # @param kind [String] notification kind
  # @return [Boolean]
  def notification_enabled_for?(kind)
    return false unless Notification::KINDS.include?(kind)

    column = "notify_#{kind}"
    respond_to?(column) ? public_send(column) : true
  end

  def push_enabled_for?(kind)
    return notify_rest_timer_push? if kind == 'rest_timer'
    return notify_ai_analysis_push? if kind == 'workout_analysis'

    notification_enabled_for?(kind)
  end

  alias_method :web_push_enabled_for?, :push_enabled_for?
end
