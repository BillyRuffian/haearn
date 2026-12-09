# frozen_string_literal: true

abort 'Set RAILS_ENV=test for the iOS fixture' unless ENV['RAILS_ENV'] == 'test'
require File.join(Dir.pwd, 'config/environment')
abort 'Expected Rails test mode' unless Rails.env.test?

database = ActiveRecord::Base.connection_db_config.database
fixture_root = ENV.fetch('HAEARN_IOS_FIXTURE_ROOT')
abort 'The fixture must use its own database' unless File.realpath(database).start_with?(File.realpath(fixture_root) + '/')

module IOSFixtureSignInCode
  def code_for(_public_id)
    '31415926'
  end
end

MobileSignInChallenge.singleton_class.prepend(IOSFixtureSignInCode)
MobileAccountChallenge.singleton_class.prepend(IOSFixtureSignInCode)
if File.file?(File.join(fixture_root, 'coaching.json'))
  require File.join(Dir.pwd, 'ios/TestSupport/live_coaching_fixture')
  run IOSLiveCoachingFixture.new(Rails.application, fixture_root)
else
  run Rails.application
end
