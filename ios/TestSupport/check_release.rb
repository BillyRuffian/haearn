# Inspect the built iPhone product, including the embedded widget, before simulator tests.
require 'json'
require 'open3'
require 'pathname'

class IOSReleaseCheck
  FIXTURE_MARKERS = %w[HAEARN_FIXTURE_PORT reset-fixture-session 127.0.0.1 localhost haearn-fixture com.haearn.ios.fixture].freeze

  def self.plist(path)
    json, status = Open3.capture2('plutil', '-convert', 'json', '-o', '-', path.to_s)
    abort "Cannot read #{path.basename}" unless status.success?
    JSON.parse(json)
  end

  def self.inspect_bundle(bundle, expected_id, platform: 'iPhoneOS')
    info = plist(bundle.join('Info.plist'))
    abort "Unexpected bundle identifier for #{bundle.basename}" unless info['CFBundleIdentifier'] == expected_id
    abort "Expected a #{platform} build for #{expected_id}" unless info['CFBundleSupportedPlatforms'] == [ platform ]
    abort "Unexpected transport exceptions in #{expected_id}" if info.key?('NSAppTransportSecurity')

    executable = bundle.join(info.fetch('CFBundleExecutable'))
    bytes = executable.binread
    abort "Fixture settings found in #{expected_id}" if FIXTURE_MARKERS.any? { |marker| bytes.include?(marker) }
    if platform == 'iPhoneOS'
      abort "Missing workout deep link in #{expected_id}" unless bytes.include?('haearn://current-workout')
    end
    if expected_id == 'com.haearn.ios' || platform == 'WatchOS'
      abort 'Missing production API endpoint' unless bytes.include?('https://www.haearn.com/api/v1/')
    end
    info
  end

  def self.verify(app, push_environment: 'production')
    info = inspect_bundle(app, 'com.haearn.ios')
    schemes = info.fetch('CFBundleURLTypes').flat_map { |entry| entry.fetch('CFBundleURLSchemes') }
    abort 'Unexpected app URL schemes' unless schemes == [ 'haearn' ]
    abort 'Live Activities disabled' unless info['NSSupportsLiveActivities'] == true
    abort "Expected #{push_environment} push configuration" unless info['HaearnAPNSEnvironment'] == push_environment
    %w[NSCameraUsageDescription NSHealthShareUsageDescription].each do |key|
      abort "Missing permission description for #{key}" if info[key].to_s.strip.empty?
    end

    watch = inspect_bundle(app.join('Watch/HaearnWatch.app'), 'com.haearn.ios.watchkitapp', platform: 'WatchOS')
    abort 'Watch companion mismatch' unless watch['WKCompanionAppBundleIdentifier'] == info['CFBundleIdentifier']
    abort 'Independent watch app missing' unless watch['WKApplication'] && watch['WKRunsIndependentlyOfCompanionApp']

    widget = inspect_bundle(app.join('PlugIns/HaearnLiveActivity.appex'), 'com.haearn.ios.LiveActivity')
    abort 'Missing WidgetKit extension' unless widget.dig('NSExtension', 'NSExtensionPointIdentifier') == 'com.apple.widgetkit-extension'
    abort 'Unexpected test bundle in release' unless app.glob('**/*.xctest').empty?
    %w[RestTick.wav RestComplete.wav plate_loading.json].each do |resource|
      abort "Missing release resource #{resource}" unless app.join(resource).file? && app.join(resource).size.positive?
    end
  end
end

if $PROGRAM_NAME == __FILE__
  IOSReleaseCheck.verify(Pathname(ARGV.fetch(0)))
  puts 'Verified unsigned iPhone Release app, production configuration and embedded watch app and Live Activity.'
end
