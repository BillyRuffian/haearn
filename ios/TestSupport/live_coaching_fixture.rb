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
    if env['PATH_INFO'] == '/__haearn_fixture__/publish_coaching' && env['REQUEST_METHOD'] == 'POST'
      return publish(env['HTTP_AUTHORIZATION'])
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

  def publish(authorization)
    unless ActiveSupport::SecurityUtils.secure_compare(authorization.to_s, "Bearer #{@metadata.fetch('secret')}")
      return [ 404, {}, [] ]
    end

    @lock.synchronize do
      # Wait through one Action Cable heartbeat before the first live update.
      return [ 409, {}, [] ] unless @caught_up_at && monotonic_time - @caught_up_at >= 4
      return [ 422, {}, [] ] if @publications.zero? && @confirmed_subscriptions != 1

      workout = Workout.find(@workout_id)
      @publications += 1
      latest = workout.workout_analyses.newest_first.first!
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
