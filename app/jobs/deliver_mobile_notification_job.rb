class DeliverMobileNotificationJob < ApplicationJob
  queue_as :default

  def perform(notification_id)
    notification = Notification.active.find_by(id: notification_id)
    return unless notification
    return unless Notification.where(id: notification.id, mobile_push_processed_at: nil)
      .update_all(mobile_push_processed_at: Time.current) == 1
    return if notification.read? || AppPresence.visible_for?(notification.user)
    return unless notification.user.push_enabled_for?(notification.kind)

    if notification.kind == 'workout_analysis'
      analysis = notification.workout_analysis
      return unless analysis&.completed? && analysis.workout.completed?
      return unless analysis.workout.finished_at == analysis.workout_finished_at
    end

    MobileNotificationDelivery.new(notification).call
  end
end
