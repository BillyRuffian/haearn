class IOSLiveCoachingFixture
  def initialize(app, root)
    @app = app
    @metadata = JSON.parse(File.read(File.join(root, 'coaching.json')))
    @workout_id = @metadata.fetch('workout_id')
    @feed_path = "/api/v1/workouts/#{@workout_id}/coaching"
    @confirmation = JSON.generate(channel: 'MobileCoachingChannel', workout_id: @workout_id)
    @lock = Mutex.new
    @publications = 0
    @confirmed_subscriptions = 0
    @caught_up_at = nil

    ActiveSupport::Notifications.subscribe('transmit_subscription_confirmation.action_cable') do |*args|
      if args.last[:identifier] == @confirmation
        @lock.synchronize { @confirmed_subscriptions += 1 }
      end
    end
  end

  def call(env)
    if env['REQUEST_METHOD'] == 'POST'
      case env['PATH_INFO']
      when '/__haearn_fixture__/prepare_coaching'
        return prepare(env['HTTP_AUTHORIZATION'])
      when '/__haearn_fixture__/fail_coaching'
        return publish(env['HTTP_AUTHORIZATION'], fail_pending: true)
      when '/__haearn_fixture__/publish_coaching'
        return publish(env['HTTP_AUTHORIZATION'])
      end
    end

    response = @app.call(env)
    if env['PATH_INFO'] == @feed_path && env['REQUEST_METHOD'] == 'GET' && response.first == 200
      @lock.synchronize { @caught_up_at ||= monotonic_time if @confirmed_subscriptions.positive? }
    end
    response
  end

  private

  def monotonic_time
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  def authorized?(authorization)
    ActiveSupport::SecurityUtils.secure_compare(authorization.to_s, "Bearer #{@metadata.fetch('secret')}")
  end

  def prepare(authorization)
    return [ 404, {}, [] ] unless authorized?(authorization)

    @lock.synchronize do
      # Xcode can spend more than an analysis lease compiling and starting the simulator.
      Workout.find(@workout_id).workout_analyses.in_flight.find_by!(request_key: 'fixture-coaching-pending').touch
    end
    [ 204, {}, [] ]
  end

  def publish(authorization, fail_pending: false)
    return [ 404, {}, [] ] unless authorized?(authorization)

    @lock.synchronize do
      # Wait through one Action Cable heartbeat before the first live update.
      return [ 409, {}, [] ] unless @caught_up_at && monotonic_time - @caught_up_at >= 4
      return [ 422, {}, [] ] if @publications.zero? && @confirmed_subscriptions != 1

      workout = Workout.find(@workout_id)
      latest = workout.workout_analyses.newest_first.first!
      if fail_pending
        return [ 422, {}, [] ] unless latest.pending? && latest.request_key == 'fixture-coaching-pending'

        latest.fail_safely!('credit_balance_exhausted')
        return [ 200, { 'content-type' => 'application/json' }, [ { id: latest.id }.to_json ] ]
      end
      # The first success must complete the retry submitted by the native client.
      return [ 422, {}, [] ] if @publications.zero? && !(latest.pending? && latest.model == Ai::Config.model)

      @publications += 1
      attributes = { status: 'completed', response_data: {}, summary: "Live coaching review #{@publications}" }
      if latest.pending?
        latest.update!(attributes)
      else
        latest = workout.workout_analyses.create!(**attributes, model: 'fixture', prompt_version: 'fixture',
          workout_finished_at: workout.finished_at, request_key: "fixture-coaching-#{@publications}")
      end
      [ 200, { 'content-type' => 'application/json' }, [ { id: latest.id }.to_json ] ]
    end
  end
end
