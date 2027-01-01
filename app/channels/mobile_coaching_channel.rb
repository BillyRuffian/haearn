class MobileCoachingChannel < ActionCable::Channel::Base
  periodically :close_if_expired, every: 1.minute

  def self.notify_change(workout)
    broadcast_to(workout, { changed: true })
  rescue StandardError => error
    Rails.logger.warn("Mobile coaching broadcast failed workout_id=#{workout.id} error_class=#{error.class.name}")
  end

  def subscribed
    return reject unless current_access?

    workout = Workout.for_member(current_user).completed.find_by(id: params[:workout_id])
    return reject unless workout

    stream_for workout do
      if current_access? && Workout.for_member(current_user).completed.exists?(id: workout.id)
        transmit({ changed: true })
      else
        close_expired_connection
      end
    end
  end

  private

  def current_access?
    return false unless mobile_credential_id

    credential = MobileCredential.includes(mobile_session: :user).find_by(id: mobile_credential_id)
    credential&.current_access? && credential.mobile_session.user_id == current_user.id
  end

  def close_if_expired
    close_expired_connection unless current_access?
  end

  def close_expired_connection
    connection.close(reason: 'credential_expired')
  end
end
