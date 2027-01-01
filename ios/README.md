# Haearn for iOS

Haearn uses native SwiftUI screens and communicates with Rails over the [versioned JSON API](openapi.yml). The app and API in this repository are the same revision. Normal Debug and Release builds use `https://www.haearn.com/api/v1/` and require the API and its database migration to be deployed.

## Review on a simulator

Use a disposable copy of the repository and install its Ruby dependencies and libvips. From that copy, start the loopback-only Rails fixture on port 38471:

```sh
fixture_root="$(mktemp -d)"
export HAEARN_IOS_FIXTURE_ROOT="$fixture_root"
export DATABASE_URL="sqlite3:$fixture_root/haearn.sqlite3"
export RAILS_ENV=test
bin/rails db:prepare db:fixtures:load
bundle exec puma -b tcp://127.0.0.1:38471 ios/TestSupport/rails_fixture.ru
```

Open `ios/Haearn.xcodeproj` and select the shared **Haearn Fixture** scheme. Run on an iPhone simulator and sign in with the seeded account `system@example.com`, fixture password `password`, and fixture code `31415926`. The fixture uses a separate bundle identifier and its own Keychain items. Its deterministic code exists only in the loopback test server.

## Run on a signed iPhone

Create `ios/Signing.local.xcconfig` and set your Apple Developer team ID there:

```xcconfig
DEVELOPMENT_TEAM[sdk=iphoneos*] = YOUR_TEAM_ID
DEVELOPMENT_TEAM[sdk=watchos*] = YOUR_TEAM_ID
```

The shared project reads this ignored file for Debug and Release device builds. Select the **Haearn** scheme and your iPhone in Xcode.

### Verify a signed build locally

With push and HealthKit configured, run these commands from the repository on the signing Mac. Xcode uses the existing local profile. The check requires no connected phone.

```sh
derived="$(mktemp -d)"
xcodebuild -project ios/Haearn.xcodeproj -scheme Haearn -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$derived" build
ruby ios/TestSupport/check_signed_release.rb "$derived/Build/Products/Release-iphoneos/Haearn.app" development
```

For an exported distribution app containing embedded profiles, pass its path and `production`. The checker verifies the iPhone, widget and watch signatures, team and bundle identifiers, profile expiration, the app’s HealthKit and APNs grants and the push setting in Info.plist. It rejects debugger access for distribution. Keep local signing settings and build products out of Git. Verify permission prompts and push delivery separately on an iPhone.

## Sync Apple Health weight

In **Progress**, choose **Sync weight from Apple Health** and allow read access to weight. Haearn imports readings from the last 90 days into the selected Haearn account. **Sync weight now** refreshes the imported readings. Returning to Progress also refreshes them while sync is enabled. **Stop syncing weight** stops future imports. Existing entries can be removed in Haearn without being imported again. HealthKit needs the HealthKit capability in the iPhone provisioning profile.

## Native push alerts

Use an App ID and provisioning profile for `com.haearn.ios` with the Push Notifications capability. In `ios/Signing.local.xcconfig`, select the entitlement file and a value matching that profile:

```xcconfig
HAEARN_DEVICE_ENTITLEMENTS = Haearn/Haearn.Push.entitlements
HAEARN_APNS_ENVIRONMENT = development
```

Use `production` for a distribution profile. Keep the default signing settings for builds that use a profile without Push Notifications. In Rails encrypted credentials, set `apns.development` and/or `apns.production` with `team_id`, `key_id` and the PEM `private_key` scoped to the app's topic and matching environment. Rails also reads the same entries from `storage/apns.yml.enc` using the Rails master key if the environment is absent from the main credentials. Keep this file on the server's persistent storage volume so the provider key stays out of Git, logs and images. Deploy and migrate Rails before opting in under **Account → Enable push on this iPhone**. The existing account alert preferences determine what Rails can send. [Apple's APNs signing and connection guide](https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns)

For a signed-device smoke test, grant notification permission, background Haearn, and complete a test workout review while its website is closed. The lock-screen alert should use generic text. Tap it to open that exact review. Try an eligible browser rest event, then revoke the installation and verify it receives no further alerts. The simulator checks registration boundaries, delivery rules and routing with fixtures and uses local alerts for the native rest timer.

## Run the tests

Use a fresh fixture database for each UI test run. The workout test finishes the seeded active workout.

```sh
bin/rails test test/integration/mobile_api_test.rb
xcodebuild -project ios/Haearn.xcodeproj -scheme Haearn \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -parallel-testing-enabled NO CODE_SIGN_IDENTITY=- test
```

Leave simulator signing enabled so the UI suite can exercise the real Keychain. See the [feature-parity plan](../docs/ios-feature-parity.md) for the remaining native workflows and release criteria.

## Run the CI checks locally

Run the iPhone and Apple Watch simulator suites locally before merging. Before the simulator run, `bin/ci-ios` also builds an unsigned Release product for a generic iPhone. Use `bash ios/TestSupport/run_release_ci.sh` for that step alone. It selects production push settings for that build only and checks the phone, Live Activity and watch executables and bundle metadata. It does not install the app or validate a provisioning profile. Signed-device checks remain separate.

GitHub runs the API contract, Rails and security checks. Record the tested commit and result in the pull request. Keep Xcode results local.

On a Mac with the project’s Ruby bundle, libvips, Node.js and Xcode iPhone and watchOS simulators installed, run `bin/ci-ios` from the repo. It runs the same Rails API, route, workout HTML and browser JavaScript tests as the hosted parity check. It checks compatibility and review against the merge base with `origin/main` and verifies all required simulator tests. Both suites use scratch databases and upload directories. Pass a base ref as the first argument and a new `.xcresult` path as the second to override the defaults.

Use `bin/ci` for the Rails lint, security, and application suite. Run `bash ios/TestSupport/run_api_ci.sh origin/main` for the Rails and browser parity checks alone. For simulator-only work, use `bash ios/TestSupport/run_ci.sh`. Set `HAEARN_FIXTURE_PORT` to a free port if a fixture server is already running, or `HAEARN_SIMULATOR_ID` to select a specific iPhone simulator. By default the script prefers a standard iPhone model on the newest installed iOS runtime, with a preference for a device that is already running. A simulator data migration failure stops the run before Xcode builds. Optionally set `HAEARN_IOS_DERIVED_DATA` to a dedicated directory to reuse builds across sequential runs. The simulator script stops its own Rails process on exit.

The [feature inventory](parity.yml) lists current coverage. For a web change, record its impact in the relevant feature entry. Update the [route snapshot](web_routes.txt) if website routes change. The API compatibility check compares the OpenAPI contract with the pull request base.

When changing mobile routes, run `RAILS_ENV=test bin/rails runner ios/TestSupport/route_inventory.rb` and review the diff in [api_routes.txt](api_routes.txt). Keep the generated order. Rails tries routes in that order, so a dynamic path can take precedence over a literal one. Record the impact on the old and new features in `parity.yml` even when the URL and JSON schema stay the same. Run `bash ios/TestSupport/run_api_ci.sh origin/main` to verify dispatch, authentication and compatibility.

## Apple Watch

Choose the **HaearnWatch** scheme and a watchOS 10 or later simulator. The Debug and Release builds use production. After deploying the watch grant migration and API, open the signed-in iPhone app, tap **Sign in with iPhone** on the paired watch and tap **Approve** on the phone only if you initiated the request. The watch gets an independent session. Sign out on the watch to revoke it. You can also sign in directly on the watch with your Haearn email, password and verification code. Use the same account on both devices. The watch can join an existing session or start a workout at an existing gym. Select an exercise, tap the weight to adjust it with the Crown, choose reps, time or distance, then log the set. A network connection is needed for sign-in, starting workouts and adding exercises. During an outage, keep the app signed in to preserve pending sets and completion.

For isolated testing use `bash ios/TestSupport/run_watch_ci.sh`. It selects an available 42 mm simulator by default. Override with `HAEARN_WATCH_SIMULATOR_ID` or set `HAEARN_WATCH_PORT` for a different loopback port. The fixture uses a separate Keychain and a disposable Rails database. Local CI verifies the required watch tests from `ios/parity.yml`. For device builds the watch requires its own signing profile for `com.haearn.ios.watchkitapp` on the phone app’s team.

Tap a saved set below the watch logging controls to correct weight, reps, time, distance or warm-up status while connected. Advanced details are preserved. The server must support set revisions for editing. If uploads need review, open **Set needs review** on the watch. Retry after resolving the conflict, or discard the affected set. Discarding also cancels a queued finish to keep the workout open for review.
