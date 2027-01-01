# Run explicitly on a locally signed iPhone Release product before installing it.
require_relative 'check_release'
require 'time'

class IOSSignedReleaseCheck
  class InvalidGrant < StandardError; end

  def self.verify(app, environment)
    abort 'Specify development or production' unless %w[development production].include?(environment)

    widget = app.join('PlugIns/HaearnLiveActivity.appex')
    team = verify_signature(app, environment, widget: false)
    abort 'Widget team differs from app team' unless team == verify_signature(widget, environment, widget: true)

    watch = app.join('Watch/HaearnWatch.app')
    abort 'Watch team differs from app team' unless team == verify_signature(watch, environment, widget: true)
    IOSReleaseCheck.verify(app, push_environment: environment)
  end

  def self.verify_signature(bundle, environment, widget:)
    # Do not print profile contents, device identifiers or signing identities.
    run('codesign', '--verify', '--strict', bundle.to_s)
    signed = run('codesign', '--display', '--entitlements', '-', '--xml', bundle.to_s)
    entitlements = JSON.parse(run('plutil', '-convert', 'json', '-o', '-', '-', input: signed))
    profile = run('security', 'cms', '-D', '-i', bundle.join('embedded.mobileprovision').to_s)
    expiry = run('plutil', '-extract', 'ExpirationDate', 'raw', '-', input: profile)
    allowed = JSON.parse(run('plutil', '-extract', 'Entitlements', 'json', '-o', '-', '-', input: profile))
    bundle_id = IOSReleaseCheck.plist(bundle.join('Info.plist')).fetch('CFBundleIdentifier')
    check_grants(bundle_id, entitlements, allowed, Time.iso8601(expiry.strip), environment, widget: widget)
  end

  def self.check_grants(bundle_id, signed, allowed, expiry, environment, widget:)
    raise InvalidGrant, 'Provisioning profile expired' unless expiry > Time.now
    team = signed.fetch('com.apple.developer.team-identifier')
    raise InvalidGrant, 'Profile team differs from signing team' unless team == allowed.fetch('com.apple.developer.team-identifier')
    identifier = signed.fetch('application-identifier')
    unless identifier == "#{team}.#{bundle_id}" && File.fnmatch?(allowed.fetch('application-identifier'), identifier)
      raise InvalidGrant, 'Profile or signature does not cover the bundle identifier'
    end

    if environment == 'production' && (signed['get-task-allow'] || allowed['get-task-allow'])
      raise InvalidGrant, 'Distribution builds must disable debugger access'
    end
    unless widget
      [ signed, allowed ].each do |grants|
        raise InvalidGrant, 'HealthKit is missing' unless grants['com.apple.developer.healthkit'] == true
        raise InvalidGrant, 'Push environment mismatch' unless grants['aps-environment'] == environment
      end
    end
    team
  end

  def self.run(*args, input: '')
    output, _, status = Open3.capture3(*args, stdin_data: input)
    abort "#{args.first} could not verify the signed product" unless status.success? && !output.start_with?('Error:')
    output
  end
end

if $PROGRAM_NAME == __FILE__
  abort 'Usage: ruby ios/TestSupport/check_signed_release.rb path/to/Haearn.app development|production' unless ARGV.size == 2
  begin
    IOSSignedReleaseCheck.verify(Pathname(ARGV.first).expand_path, ARGV.last)
  rescue IOSSignedReleaseCheck::InvalidGrant => error
    abort error.message
  rescue KeyError, JSON::ParserError, ArgumentError
    abort 'Invalid signing metadata'
  end
  puts "Verified iPhone, watch and widget signatures, profile expiry, HealthKit and #{ARGV.last} push configuration."
end
