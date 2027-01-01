require 'test_helper'

class MobileCoachingChannelTest < ActionCable::Channel::TestCase
  tests MobileCoachingChannel

  test 'subscribes only to a completed workout owned by the current installation' do
    workout = workouts(:previous_logging)
    stub_connection current_user: workout.user, mobile_credential_id: credential_for(workout.user).id
    subscribe workout_id: workout.id
    assert subscription.confirmed?
    assert_has_stream_for workout
    assert_broadcast_on(MobileCoachingChannel.broadcasting_for(workout), { changed: true }) do
      WorkoutAnalysis.broadcast_coaching_change_for(workout.id)
    end
  end

  test 'new reviews and committed status changes both send an invalidation' do
    workout = workouts(:previous_logging)
    stream = MobileCoachingChannel.broadcasting_for(workout)
    review = nil
    assert_broadcast_on(stream, { changed: true }) do
      review = workout.workout_analyses.create!(request_key: 'cable-new', model: 'test', prompt_version: 'test',
        workout_finished_at: workout.finished_at)
    end
    assert_broadcast_on(stream, { changed: true }) { review.update!(status: 'processing') }
    assert_no_broadcasts(stream) { review.update!(summary: 'Intermediate write') }
  end

  test 'rejects another account, an active workout, and a revoked installation' do
    workout = workouts(:previous_logging)
    other = users(:two)
    stub_connection current_user: other, mobile_credential_id: credential_for(other).id
    subscribe workout_id: workout.id
    assert subscription.rejected?

    credential = credential_for(workout.user)
    stub_connection current_user: workout.user, mobile_credential_id: credential.id
    subscribe workout_id: workouts(:active_logging).id
    assert subscription.rejected?

    credential.mobile_session.revoke
    subscribe workout_id: workout.id
    assert subscription.rejected?
  end

  test 'rejects review subscriptions for workouts referencing equipment from another account' do
    workout = workouts(:previous_logging)
    workout_exercises(:previous_logging).update_column(:machine_id, machines(:two).id)
    stub_connection current_user: workout.user, mobile_credential_id: credential_for(workout.user).id
    subscribe workout_id: workout.id
    assert subscription.rejected?
    assert_no_streams
  end

  test 'browser-cookie connections cannot subscribe to a mobile stream' do
    workout = workouts(:previous_logging)
    stub_connection current_user: workout.user, mobile_credential_id: nil
    subscribe workout_id: workout.id
    assert subscription.rejected?
  end

  private

  def credential_for(user)
    session = user.mobile_sessions.create!(expires_at: 1.day.from_now)
    session.issue
    session.mobile_credentials.sole
  end
end
