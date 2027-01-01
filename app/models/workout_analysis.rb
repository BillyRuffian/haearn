# == Schema Information
#
# Table name: workout_analyses
#
#  id                  :integer          not null, primary key
#  analysed_at         :datetime
#  error_message       :string
#  input_data          :json
#  model               :string           not null
#  processing_token    :string
#  prompt_version      :string           not null
#  request_key         :string           not null
#  response_data       :json
#  status              :string           default("pending"), not null
#  summary             :text
#  token_usage         :json
#  workout_finished_at :datetime         not null
#  created_at          :datetime         not null
#  updated_at          :datetime         not null
#  response_id         :string
#  workout_id          :integer          not null
#
# Indexes
#
#  index_workout_analyses_on_active_workout     (workout_id) UNIQUE WHERE status IN ('pending', 'processing')
#  index_workout_analyses_on_created_at         (created_at)
#  index_workout_analyses_on_request_key        (request_key) UNIQUE
#  index_workout_analyses_on_workout_id         (workout_id)
#  index_workout_analyses_on_workout_id_and_id  (workout_id,id)
#
# Foreign Keys
#
#  workout_id  (workout_id => workouts.id)
#
class WorkoutAnalysis < ApplicationRecord
  belongs_to :workout
  has_one :notification, dependent: :destroy

  enum :status, %w[pending processing completed failed].index_with(&:itself), validate: true
  validates :request_key, :model, :prompt_version, :workout_finished_at, presence: true

  after_create_commit { broadcast_coaching_change }
  after_update_commit :broadcast_coaching_change, if: :saved_change_to_status?

  # Job ownership checks use atomic SQL updates, which bypass model callbacks.
  def self.update_and_broadcast(scope, **attributes)
    ids = scope.pluck(:workout_id)
    updated = scope.update_all(**attributes)
    if updated.positive?
      ActiveRecord.after_all_transactions_commit do
        ids.uniq.each { |workout_id| broadcast_coaching_change_for(workout_id) }
      end
    end
    updated
  end

  def self.broadcast_coaching_change_for(workout_id)
    workout = Workout.find_by(id: workout_id)
    return unless workout&.completed?

    MobileCoachingChannel.notify_change(workout)

    # Send only an invalidation marker. The frame fetches fresh, owner-authorized
    # HTML, including correct form tokens, rather than broadcasting private advice.
    Turbo::StreamsChannel.broadcast_replace_to(workout, :coaching,
      target: ActionView::RecordIdentifier.dom_id(workout, :coaching_signal),
      partial: 'workout_analyses/signal', locals: { workout: workout })
  rescue StandardError => error
    Rails.logger.warn("AI coaching broadcast failed workout_id=#{workout_id} error_class=#{error.class.name}")
  end

  scope :newest_first, -> { order(id: :desc) }
  scope :in_flight, -> { where(status: %w[pending processing]) }

  def stale?
    (pending? || processing?) && updated_at < Ai::Config.processing_lease.ago
  end

  def retry_later?
    failed? && %w[credit_balance_exhausted insufficient_quota model_not_found not_configured].include?(error_message)
  end

  def member_status
    stale? ? 'failed' : status
  end

  def fail_safely!(code)
    update!(status: 'failed', error_message: code, processing_token: nil)
  end

  private

  def broadcast_coaching_change
    self.class.broadcast_coaching_change_for(workout_id)
  end
end
