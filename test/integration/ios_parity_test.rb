require 'test_helper'
require 'tmpdir'
require_relative '../../ios/TestSupport/route_inventory'
require_relative '../../ios/TestSupport/check_signed_release'
load Rails.root.join('bin/check_ios_parity')

class IOSParityTest < ActionDispatch::IntegrationTest
  PUBLIC_MOBILE_OPERATIONS = [
    'POST /session/challenge', 'POST /session/verify', 'POST /session/refresh', 'POST /session/watch/redeem',
    'GET /account/capabilities', 'POST /account/registration/challenge', 'POST /account/registration/verify',
    'POST /account/recovery/challenge', 'POST /account/recovery/verify'
  ].sort.freeze

  test 'signed release checks require valid profiles and matching private capabilities' do
    grants = {
      'com.apple.developer.team-identifier' => 'TESTTEAM',
      'application-identifier' => 'TESTTEAM.com.haearn.ios',
      'com.apple.developer.healthkit' => true,
      'aps-environment' => 'production'
    }
    validate = lambda do |signed: grants, profile: grants, expiry: 1.day.from_now|
      IOSSignedReleaseCheck.check_grants('com.haearn.ios', signed, profile, expiry, 'production', widget: false)
    end
    assert_equal 'TESTTEAM', validate.call
    assert_raises(IOSSignedReleaseCheck::InvalidGrant) { validate.call(expiry: 1.minute.ago) }
    [
      { 'aps-environment' => 'development' },
      { 'com.apple.developer.healthkit' => false },
      { 'get-task-allow' => true },
      { 'com.apple.developer.team-identifier' => 'OTHERTEAM' },
      { 'application-identifier' => 'TESTTEAM.com.haearn.ios.fixture' }
    ].each do |change|
      assert_raises(IOSSignedReleaseCheck::InvalidGrant) { validate.call(profile: grants.merge(change)) }
      assert_raises(IOSSignedReleaseCheck::InvalidGrant) { validate.call(signed: grants.merge(change)) }
    end
  end

  test 'every web route is tracked and has a parity inventory owner' do
    root = Rails.root.join('ios')
    features = YAML.safe_load_file(root.join('parity.yml')).fetch('features')
    controllers = features.values.flat_map { |feature| feature.fetch('web_controllers') }
    routes = Rails.application.routes.routes.filter_map do |route|
      controller = route.defaults[:controller]
      next if controller.nil? || controller.start_with?('api/v1/')

      assert controllers.any? { |pattern| File.fnmatch?(pattern, controller) },
        "Add #{controller} to the iOS parity inventory."
      [ route.verb, route.path.spec.to_s, "#{controller}##{route.defaults[:action]}" ].join(' ')
    end
    assert_equal root.join('web_routes.txt').read.lines(chomp: true), routes.uniq.sort,
      'Review changed website routes and update ios/web_routes.txt and ios/parity.yml.'
  end

  test 'all native sources belong to the inventory and member features require simulator coverage' do
    root = Rails.root.join('ios')
    features = YAML.safe_load_file(root.join('parity.yml')).fetch('features')
    mapped = features.flat_map do |name, feature|
      sources = feature.fetch('native_sources')
      assert_not_empty sources, "Identify the native implementation of #{name}."
      unless name == 'administration'
        assert_not_empty feature.fetch('required_ios_tests'), "Assign simulator coverage to #{name}."
      end
      sources
    end
    %w[accounts workouts].each { |feature| assert_not_empty features.fetch(feature).fetch('required_watch_tests') }
    sources = Dir.glob('{Haearn,HaearnLiveActivity,HaearnWatch}/**/*.swift', base: root)
    assert_equal sources.sort, mapped.uniq.sort, 'Map each app and widget source to its feature in ios/parity.yml.'
  end

  test 'native results must cover the inventory and report new tests for classification' do
    root = Rails.root.join('ios')
    features = YAML.safe_load_file(root.join('parity.yml')).fetch('features').except('administration')
    names = features.values.flat_map { |feature| feature.fetch('required_ios_tests') }.uniq
    nodes = names.map { |name| { nodeType: 'Test Case', nodeIdentifier: name, name: name, result: 'Passed' } }
    check = lambda do |cases, *args|
      Open3.capture2e(RbConfig.ruby, root.join('TestSupport/check_results.rb').to_s, *args,
        stdin_data: JSON.generate(testNodes: [ { nodeType: 'Test Suite', children: cases } ]))
    end

    output, status = check.call(nodes)
    assert status.success?, output
    removed = nodes.delete_at(names.index(features.fetch('accounts').fetch('required_ios_tests').first))
    output, status = check.call(nodes)
    assert_not status.success?
    assert_includes output, "accounts (#{removed.fetch(:name)})"

    output, status = check.call(nodes + [ removed.merge(result: 'Skipped') ])
    assert_not status.success?
    assert_includes output, 'Missing required iOS coverage'

    output, status = check.call(nodes + [ removed, removed.merge(nodeIdentifier: 'NewTests/testNewFlow()') ])
    assert_not status.success?
    assert_includes output, 'Assign new iOS tests to a feature'

    watch = features.values.flat_map { |feature| feature.fetch('required_watch_tests', []) }.uniq.map do |name|
      { nodeType: 'Test Case', nodeIdentifier: name, name: name, result: 'Passed' }
    end
    output, status = check.call(watch, 'watch')
    assert status.success?, output
    watch.first[:result] = 'Skipped'
    output, status = check.call(watch, 'watch')
    assert_not status.success?
    assert_includes output, 'Missing required watchOS coverage'
    assert_includes output, watch.first.fetch(:name)
  end

  test 'mobile route targets and precedence match the reviewed API inventory' do
    snapshot = Rails.root.join('ios/api_routes.txt').read.lines(chomp: true)
    assert_equal snapshot, IOSRouteInventory.mobile, 'Review mobile routing changes and update ios/api_routes.txt and ios/parity.yml.'

    # Check actual dispatch as well as the route declarations. For example, a
    # coaching/:id route before coaching/status could capture the literal status.
    snapshot.each do |route|
      verb, pattern, target = route.split
      next if target == 'ActionCable.server'

      path = pattern.delete_suffix('(.:format)').gsub(/:\w+/, '2147483647')
      resolved = Rails.application.routes.recognize_path(path, method: verb.downcase.to_sym)
      assert_equal target, "#{resolved.fetch(:controller)}##{resolved.fetch(:action)}", "Shadowed mobile route: #{route}"
    end
  end

  test 'every mobile controller route has a parity inventory owner' do
    features = YAML.safe_load_file(Rails.root.join('ios/parity.yml')).fetch('features')
    controllers = features.values.flat_map { |feature| feature.fetch('mobile_controllers') }
    exposed = Rails.application.routes.routes.filter_map do |route|
      controller = route.defaults[:controller]
      controller.delete_prefix('api/v1/') if controller&.start_with?('api/v1/')
    end
    assert_empty exposed.uniq - controllers, 'Add each mobile controller to its feature in ios/parity.yml.'
  end

  test 'bearer-protected mobile HTTP operations reject a browser session and disable caching' do
    contract = YAML.safe_load_file(Rails.root.join('ios/openapi.yml'))
    operations = contract.fetch('paths').flat_map do |path, item|
      item.slice(*IOSParityCheck::HTTP_METHODS).map { |method, operation| [ path, method, operation ] }
    end
    identifiers = operations.map { |_, _, operation| operation.fetch('operationId') }
    assert_equal identifiers.uniq, identifiers, 'Each API operation must have a unique operationId.'
    assert_equal [ { 'bearer' => [] } ], contract.fetch('security')
    public_operations = operations.filter_map do |path, method, operation|
      "#{method.upcase} #{path}" if operation['security'] == []
    end
    assert_equal PUBLIC_MOBILE_OPERATIONS, public_operations.sort

    sign_in_as(users(:system))
    get settings_path
    assert_response :ok

    operations.each do |path, method, operation|
      operation_id = operation.fetch('operationId')
      next if PUBLIC_MOBILE_OPERATIONS.include?("#{method.upcase} #{path}")

      assert_equal contract.fetch('security'), operation.fetch('security', contract.fetch('security')), operation_id
      # Action Cable authenticates the upgraded connection in mobile_coaching_connection_test.rb.
      next if path == '/coaching-events' && method == 'get'

      url = "/api/v1#{path.gsub(/\{[^}]+\}/, '2147483647')}"
      body = %w[post patch put].include?(method) ? {} : nil
      process method, url, params: body, as: :json
      assert_response :unauthorized, "Expected bearer authentication for #{method.upcase} #{path}."
      assert_equal({ 'error' => 'unauthorized' }, response.parsed_body, operation_id)
      assert_equal 'no-store', response.headers['Cache-Control'], operation_id
    end
  end

  test 'route-only changes require feature review for both removed and added website actions' do
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, 'ios'))
      manifest = File.join(root, 'ios/parity.yml')
      FileUtils.cp(Rails.root.join('ios/parity.yml'), manifest)
      routes = File.join(root, 'ios/web_routes.txt')
      File.write(routes, "GET /history(.:format) workouts#index\nGET /gyms(.:format) gyms#index\n")
      git(root, 'init', '--quiet')
      git(root, 'add', '.')
      git(root, '-c', 'user.name=Parity test', '-c', 'user.email=parity@example.test', 'commit', '--quiet', '-m', 'Baseline')
      check = IOSParityCheck.new(root, 'HEAD')
      assert_empty check.review_errors

      File.write(routes, "GET /history(.:format) body_metrics#index\nGET /gyms(.:format) gyms#index\n")
      inventory = YAML.safe_load_file(manifest)
      features = inventory.fetch('features')
      features.fetch('shared')['review'] = 'Reviewed routing changes.'
      File.write(manifest, YAML.dump(inventory))
      errors = check.review_errors
      assert_equal 2, errors.size
      assert_includes errors.join, 'for workouts'
      assert_includes errors.join, 'for progress'

      features.fetch('workouts')['review'] = 'Workout history remains available in the calendar.'
      features.fetch('progress')['review'] = 'Body metric history uses the existing progress endpoint.'
      File.write(manifest, YAML.dump(inventory))
      assert_empty check.review_errors
    end
  end

  test 'remapping an unchanged mobile path needs a review of both controllers' do
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, 'ios'))
      manifest = File.join(root, 'ios/parity.yml')
      FileUtils.cp(Rails.root.join('ios/parity.yml'), manifest)
      routes = File.join(root, 'ios/api_routes.txt')
      File.write(routes, "GET /api/v1/report(.:format) api/v1/workouts#history\n")
      git(root, 'init', '--quiet')
      git(root, 'add', '.')
      git(root, '-c', 'user.name=Parity test', '-c', 'user.email=parity@example.test', 'commit', '--quiet', '-m', 'Baseline')
      check = IOSParityCheck.new(root, 'HEAD')
      assert_empty check.review_errors

      File.write(routes, "GET /api/v1/report(.:format) api/v1/dashboard#show\n")
      errors = check.review_errors
      assert_equal 2, errors.size
      assert_includes errors.join, 'for workouts'
      assert_includes errors.join, 'for progress'
      File.write(routes, "GET /api/v1/report(.:format) api/v1/workouts#calendar\n")
      assert_equal 1, check.review_errors.size
      assert_includes check.review_errors.join, 'for workouts'
      File.write(routes, "GET /api/v1/report(.:format) ActionCable.server\n")
      assert_includes check.review_errors.join, 'for coaching'
    end
  end

  test 'website and mobile API changes require review and established API responses cannot be removed' do
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, 'ios'))
      FileUtils.mkdir_p(File.join(root, 'app/controllers'))
      FileUtils.cp(Rails.root.join('ios/parity.yml'), File.join(root, 'ios/parity.yml'))
      FileUtils.cp(Rails.root.join('ios/openapi.yml'), File.join(root, 'ios/openapi.yml'))
      workout_controller = File.join(root, 'app/controllers/workouts_controller.rb')
      File.write(workout_controller, "# baseline\n")
      git(root, 'init', '--quiet')
      git(root, 'add', '.')
      git(root, '-c', 'user.name=Parity test', '-c', 'user.email=parity@example.test', 'commit', '--quiet', '-m', 'Baseline')
      base = git(root, 'rev-parse', 'HEAD').strip

      File.write(File.join(root, 'ios/Haearn.swift'), "// Native client change\n")
      git(root, 'add', '.')
      git(root, '-c', 'user.name=Parity test', '-c', 'user.email=parity@example.test', 'commit', '--quiet', '-m', 'Native change')
      check = IOSParityCheck.new(root, base)
      assert_empty check.review_errors

      new_controller = File.join(root, 'app/controllers/exercise_sets_controller.rb')
      File.write(new_controller, "# untracked web change\n")
      assert_includes check.review_errors.join, 'for workouts'
      File.delete(new_controller)

      File.write(workout_controller, "# unstaged web change\n")
      assert_includes check.review_errors.join, 'for workouts'
      git(root, 'add', '.')
      git(root, '-c', 'user.name=Parity test', '-c', 'user.email=parity@example.test', 'commit', '--quiet', '-m', 'Web change')
      assert_includes check.review_errors.join, 'for workouts'
      assert_empty check.compatibility_errors

      manifest_path = File.join(root, 'ios/parity.yml')
      manifest = YAML.safe_load_file(manifest_path)
      features = manifest.fetch('features')
      workouts = features.delete('workouts')
      File.write(manifest_path, YAML.dump(manifest))
      assert_includes check.review_errors.join, 'Keep workouts in ios/parity.yml'

      features['workouts'] = workouts
      workouts.fetch('web_controllers').delete('workouts')
      features.fetch('shared')['review'] = 'Reviewed the shared files.'
      File.write(manifest_path, YAML.dump(manifest))
      assert_includes check.review_errors.join, 'for workouts'

      workouts['review'] = 'Confirmed both clients share the same behavior.'
      File.write(manifest_path, YAML.dump(manifest))
      assert_empty check.review_errors

      api_directory = File.join(root, 'app/controllers/api/v1')
      FileUtils.mkdir_p(api_directory)
      api_controller = File.join(api_directory, 'dashboard_controller.rb')
      File.write(api_controller, "# Rails API response change\n")
      assert_includes check.review_errors.join, 'for progress'

      features['progress']['mobile_controllers'].delete('dashboard')
      File.write(manifest_path, YAML.dump({ 'features' => features }))
      assert_includes check.review_errors.join, 'for progress'

      features['progress']['mobile_controllers'] << 'dashboard'
      features['progress']['review'] = 'Reviewed the native dashboard response.'
      File.write(manifest_path, YAML.dump({ 'features' => features }))
      assert_empty check.review_errors
      File.delete(api_controller)

      contract_path = File.join(root, 'ios/openapi.yml')
      contract = YAML.safe_load_file(contract_path)
      contract.fetch('components').fetch('schemas').fetch('WorkoutSummary').fetch('properties')['new_label'] = { 'type' => 'string' }
      File.write(contract_path, YAML.dump(contract))
      assert_empty check.compatibility_errors

      workout_detail = contract.dig('components', 'schemas', 'WorkoutDetail', 'allOf').fetch(1)
      workout_detail.fetch('properties')['additional_detail'] = { 'type' => 'integer' }
      File.write(contract_path, YAML.dump(contract))
      assert_empty check.compatibility_errors

      workout_detail.fetch('required') << 'additional_detail'
      File.write(contract_path, YAML.dump(contract))
      assert_includes check.compatibility_errors.join, 'WorkoutDetail → allOf → 1 → required'
      workout_detail.fetch('required').pop

      parameters = contract.dig('paths', '/workout-history', 'get', 'parameters')
      timestamp_filter = { 'in' => 'query', 'name' => 'last_changed_at', 'schema' => { 'type' => 'string' } }
      parameters << timestamp_filter
      File.write(contract_path, YAML.dump(contract))
      assert_empty check.compatibility_errors

      timestamp_filter['required'] = true
      File.write(contract_path, YAML.dump(contract))
      assert_includes check.compatibility_errors.join, 'workout-history → get → parameters'
      timestamp_filter.delete('required')

      parameters << timestamp_filter.dup
      File.write(contract_path, YAML.dump(contract))
      assert_includes check.compatibility_errors.join, 'workout-history → get → parameters'
      parameters.pop
      parameters.shift
      File.write(contract_path, YAML.dump(contract))
      assert_includes check.compatibility_errors.join, 'workout-history → get → parameters'

      contract.fetch('paths').fetch('/workouts').fetch('get').fetch('responses').delete('200')
      File.write(contract_path, YAML.dump(contract))
      assert_includes check.compatibility_errors.join, 'Removed API contract entry'
    end
  end

  private

  def git(root, *arguments)
    output, status = Open3.capture2e('git', *arguments, chdir: root)
    assert status.success?, output
    output
  end
end
