module OfflineWorkoutReplay
  private

  def verify_offline_workout_owner
    response.headers['Cache-Control'] = 'no-store'
    return if request.headers['X-Haearn-Workout-Owner'] == Current.user.id.to_s

    head :conflict
  end

  def acknowledge_offline_workout(workout)
    render json: { workout_id: workout.id.to_s }
  end
end
