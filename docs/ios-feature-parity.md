# Haearn iOS feature parity

## Revised architecture for review

Status: revised native architecture approved, 28 November 2026. The earlier simulator review was of a WebView prototype. Its test results apply to that prototype. The native implementation replaces it in `ios/`.

Build the entire app UI in SwiftUI, with native lists, forms, navigation, workout controls, charts, photo selection, sharing and system notifications. Use a typed HTTPS client to communicate with Rails through a versioned JSON API under `/api/v1`. The app does not embed or render website pages. Rails remains authoritative for training data, permissions, calculations and mutations. Extract rules from web controllers into shared domain services when required, and run both clients through those services.

### Authentication and data security

- Use native sign-in, registration and password-reset forms. Require a short-lived, single-use email code when authorizing a new installation, in addition to verifying the existing password. Use the existing registration switch and recovery rules. Add rate limits by account and network, bounded code attempts, generic failure responses, and audit events. Keep the web Turnstile flow intact. Test simulated delivery locally and validate delivery in a controlled environment.
- Issue expiring opaque access tokens and rotating refresh credentials from Rails. Store credential digests server-side. Keep the access token in memory and the refresh credential in the device-only Keychain. Rotate refresh credentials transactionally, detect replay and revoke the affected session. Invalidate relevant sessions and device subscriptions on sign-out, password changes and deactivation. Provide a server-side way to revoke a lost device. [Apple Keychain accessibility](https://developer.apple.com/documentation/security/restricting-keychain-item-accessibility)
- Restrict production requests to Haearn’s HTTPS API, keep system TLS validation and decline cross-origin redirects. Disable cookie and response caching in the API client. Keep loopback transport settings in the simulator fixture only. Keep passwords, codes, tokens, photos and exports out of logs. Verify ownership and role on Rails for every private record, nested resource, export and admin operation. [Apple URLSession ephemeral configuration](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/ephemeral)
- Protect the local workout cache and mutation queue with iOS file protection. Scope them to the verified account, hide private data from app-switcher snapshots, and purge on sign-out or account transition. Preserve the current account’s authorized offline workout across relaunch. Replay via stable mutation IDs and server-side idempotency, and surface conflicts in the native UI. Exercise recovery after interrupted requests and ensure another account cannot read or replay queued data.
- The device-only Keychain stores the rotating refresh token and a stable binding for that sign-in in one item. The binding is derived from the initial token and stays the same through refreshes. Existing plain-token entries use their previous digest on upgrade. A late response cannot replace a cleared or different credential. Rotation alone never extends the 24-hour offline window.
- Rails request logging filters authorization headers, subscription secrets, private notes, gym locations and photo fields. Measurement fields and Apple Health sample digests are filtered individually in Active Record diagnostics. Push failures report an error class without the provider message.
- Use access-controlled media endpoints for photos and exports. Apply file-type, size and authorization checks on Rails, and remove protected temporary copies after sharing. Use local notifications for rest timers and APNs for server alerts. Bind device registrations to active sessions, reuse notification preferences and deduplication, and use generic lock-screen text.
- Cover visible UIKit windows as each scene enters the background so presented sheets are covered along with the main screen. In the simulator, the app-switcher card was blank with the set editor open, and the draft value was still present after returning. Account exports use a dedicated protected temporary directory. Haearn clears abandoned exports on launch and removes staged copies after the share sheet completes.

### Native coverage

| Feature area | Native implementation and acceptance evidence |
| --- | --- |
| Accounts and settings | Sign-in and email verification, registration when enabled, password recovery, preferences, device revocation and export. Verify expired codes, revocation and app relaunch. |
| Dashboard and workouts | Active sessions, gyms and machines, exercise selection and setup notes, supersets, plate/load assistance, set lifecycle, rest timers, calendar/history and workout sharing. Verify mutations from iOS are reflected in the web client and vice versa. |
| Templates and programs | Template editing, reordering, archive/restore and launch. Program building, Today’s Session, skip/restore, adjustments and adherence. Verify common Rails rules and historical integrity. |
| Exercise library, body metrics and progress photos | Native browsing, search, editing, equipment-specific exercise history, comparison and media pickers. Verify authorization for records, uploaded files and downloaded exports. |
| Analytics and AI reviews | Native charts and accessible summaries using Rails-calculated metrics. Support review states, retry/history and notification read status. Verify units, exact equipment, refresh behavior and chart accessibility. |
| Offline, timers, notifications and badges | Verify reconnect and replay exactly once, account switching, timer adjustments, notification tap routing and badge refresh. Verify signed APNs delivery on a real iPhone. |
| Administration | Outside the member-workflow parity requirement. The existing native administration tools require administrator authorization and separate checks for sensitive changes. |

### Controls for future website changes

- List every app and Live Activity Swift source relative to `ios/` in the feature inventory. The Rails suite checks for missing and stale source entries, requires unique operation IDs, and verifies the public API allowlist by HTTP method and path.
- Check workout ownership and linked gyms, exercises and equipment before serving workout detail, changing a set or opening a review stream. Earlier equipment from the same member’s other gyms remains valid after a gym change. A rejected session must leave sets and workout state unchanged.
- Keep an OpenAPI contract and a feature inventory in the repository. Map each web feature to its API operations, native screens and required tests. Check documented operations against Rails routes, validate responses against the contract, check schema compatibility for shipped app versions, and require an explicit parity review for user-facing changes.
- Each member feature lists its Swift sources and required Xcode test identifiers in `ios/parity.yml`. Rails checks the source paths and requires coverage for each feature. The result checker reports missing tests by feature, rejects skips and failures, and flags newly run tests without a feature assignment.
- Compare each pull request with its base and each update to main with its previous tip. When a website route changes, review the features that owned the old action and those that own the new action, even when controller code stays unchanged.
- Verify [mobile route targets](../ios/api_routes.txt) in declaration order. Check that each example HTTP request resolves to the recorded action and that the coaching WebSocket still reaches Action Cable. Record the effect of a route reassignment for both affected features.
- Require a parity review when a mobile API controller changes, including changes that leave the OpenAPI document untouched. The Rails checks verify that every bearer-protected HTTP operation rejects a browser session and disables response caching. The coaching connection tests verify authentication for the separate WebSocket transport.
- Exercise shared Rails business rules through both the HTML and API paths. Run Rails security, request and JavaScript checks alongside Swift unit tests and native XCUITests on macOS against the same Rails revision. Use disposable data and provider fakes. Fail CI if required parity coverage is missing or skipped, and verify that repository rules enforce the required checks.
- Inspect the compiled Release app and embedded Live Activity on macOS with `ios/TestSupport/run_release_ci.sh`. Check for known fixture markers, transport exceptions and incorrect production identifiers before running simulator tests.
- Check the signed Release app and embedded widget using [the local signing check](../ios/README.md#verify-a-signed-build-locally). A development-signed build verifies the development APNs environment only.
- Verify a signed build on a real device for Keychain behavior, offline storage protection, media sharing and APNs. Record signing, environment and deployment requirements separately from simulator evidence.

### Review milestones

1. Review the revised native architecture, authentication and parity coverage.
2. Review native sign-in and core workout flows on the simulator against Rails.
3. Verify the remaining native workflows, security and regression results, CI enforcement and device behavior.

### Native sign-in and workout review

The native SwiftUI client and versioned Rails API are implemented for this milestone. The previous prototype’s browser code and configuration have been removed. The [OpenAPI contract](../ios/openapi.yml) is checked against the live Rails route table in the integration suite.

On an iPhone 18 Pro simulator with iOS 27.2, six Swift and UI tests passed without skips. The native UI tests cover rejection of an incorrect code, successful sign-in, Keychain-backed session restore, sign-out, set logging, and workout completion. Rails tests cover credential rotation and replay, ownership, model revocation, and sets written and seen through both browser and API paths. The full Rails Minitest suite passed 303 tests and 814 assertions. Brakeman reported zero warnings. A Release build compiled unsigned for iPhone hardware.

The simulator uses an isolated Rails database and deterministic email verification. The paired API is deployed. Real email delivery, a smoke test on a signed iPhone and the remaining website workflows are open. The [simulator review instructions](../ios/README.md) explain how to launch the fixture build.

### Parity controls and native workout extensions

The [feature inventory](../ios/parity.yml) records coverage and open work. The Rails integration suite verifies the [tracked website routes](../ios/web_routes.txt) and the API contract. The [iOS parity workflow](../.github/workflows/ios-parity.yml) checks for compatibility regressions and requires an inventory review when web behavior changes. GitHub requires the API contract check on main. Before merging, run [bin/ci-ios](../bin/ci-ios) locally on a Mac. Its simulator result check rejects failed, skipped, missing and unclassified tests. Record the tested revision and results in the pull request. Rerun after changes to app, server, dependencies or tests.

The native app now covers notification read state, a rest timer with opt-in local alerts, offline set logging and queued completion, setup and session notes, and native workout sharing. The offline workout store uses iOS file protection, excludes its files from backup, binds them to the Keychain credential, and limits offline restoration to 24 hours after a successful authenticated API response. A sign-out clears the local state. If offline, it clears the device credentials immediately and leaves the server session subject to expiry or account-level revocation. Rejected changes stay in the account’s queue and can be reviewed from the workout list, including sets whose exercise has been removed. The app preserves the original logging context and waits for explicit retry or discard before sending later changes in that workout.

### Account preferences and training plans

Account preferences cover display name, weight unit, default gym, rest duration, strength scoring and update opt-ins. The Planning tab supports creating and editing templates, changing block order, archiving and restoring template exercises, and launching templates into workouts. It also supports program schedules, cycle activation and completion, and Today’s Session with prescription adjustments, skip and restore. Both clients use the same Rails service to write Today’s Session and preserve its execution history.

The iOS Preferences screen has a device-local option to keep the display awake during a foreground workout. It defaults to off. Haearn restores the system idle timer when there is no active workout, when the workout is marked finished offline, or when the app leaves the foreground.

The Rails suite verifies that account preferences and templates reject other accounts’ gyms and equipment. It also checks that an offline set is rejected if its exercise, machine, weight unit or ratio changed after it was queued, while a duplicate of an already processed set remains idempotent.

On the web, the installed app can reopen the last active workout for up to four hours after Rails serves it to the same browser session. Signing out or changing accounts removes the saved page. Offline launch offers the workout only when the service worker can read the session scope through the browser’s Cookie Store API. Browser sessions created before this change can sign in again to enable reopening. An already open workout can still queue changes while offline.

The feature inventory tracks the workflows and validation that are still open.

Run the same Rails API and simulator suites locally on macOS with `bin/ci-ios`. The API gate also exercises web workout rendering, private image cache handling, and the browser's plate-loading calculations. The local command compares the working tree with the intended base for compatibility and parity review. See the [local check instructions](../ios/README.md#run-the-ci-checks-locally).

The browser shows and replays queued sets and finishes for the signed-in account. Rails confirms the workout before the browser clears an entry. A missing session, rejected edit, or interrupted request leaves it queued. Entries created by older versions are sent only after Rails verifies that the current account owns the target workout.

### Program cycle history

Open Program History in Planning for active, completed and cancelled cycles, including archived programs. The program screen and Today’s Session also link to cycle history. Browse by week and open a session to see its saved targets, working sets, adjustments, skip reason or linked workout. Rails calculates completion from due sessions and adherence from logged working sets and saved volume targets for both clients. Cycles save their schedule when they close. For older cycles with no saved schedule, both clients display recorded sessions and any measurable adherence.

Template target weights use the account’s weight unit on the website and iPhone, including the prescription on Today’s Session. Both clients store targets in kilograms. Existing templates and saved prescriptions retain their recorded values.

### Exercise history

The Training Library filters by measurement, weighted or bodyweight, and global or personal exercises. Name matches update while typing. The app loads results in pages, and both clients use the same account-scoped filters.

Both clients ask before deleting a personal exercise with recorded sets. Rails deletes the exercise and its workout entries in one transaction, retaining other exercises in the same workout. Deletion keeps all history if a template still references the exercise or the transaction fails.

The website and iPhone keep gyms that are used in workout history directly or through their equipment. Removing an unused gym clears it as the account default if it was selected. Both clients explain when a template still uses equipment and preserve the template's reference. Equipment retirement remains available.

Open an exercise from the Training Library for all-equipment history, or open Full Exercise History while viewing a workout exercise to begin on its exact equipment. The iOS view includes paginated sessions, working sets in the equipment's display unit, session notes, personal records, and recent weight, volume and estimated 1RM trends. Both clients use the same recorded-set scope and Rails calculation rules. Equipment-free logs are a separate option, and retired equipment stays in historical results. Rails scopes every history request and pagination cursor to the signed-in account.

### Workout calendar

Open the calendar from Workout History to browse a month at a time. Highlighted dates show how many workouts started that day, with a lightning bolt for an active session. Tap a date to see set count, load volume, and its workouts, including an active session. The month summary shows workouts, training days, and volume. Rails shares the calculation with the website. The native calendar and its day list both use the phone's time zone.

### Equipment photos

The iPhone gym list, recent equipment, searchable equipment list and workout summary preview the first attached photo. Each exercise recap shows the setup for its own equipment, including when an equipment change splits the logged sets. The setup remains visible offline and photos require an online session. The gallery still opens with the newest photo. Rails returns an optional `preview_photo_id` and serves a separate JPEG up to 400 pixels per side. Deploy the updated Rails API to enable previews. Equipment selection still works with older servers or when an image cannot load.

Open Equipment Photos from the training library to browse, add or remove photos for a machine. The workout equipment picker and exercise setup also link to the gallery. Both clients use the machine's Rails attachments, including for retired equipment. Website workout previews, thumbnails, and the native gallery serve metadata-stripped images through authenticated, owner-scoped routes with no-store cache headers. The web service worker fetches these images from the server and removes old image entries from its own caches.

### Apple Watch

The watch uses its own revocable sign-in, the same mobile API and the same active workout as the iPhone. Workout refresh messages carry only a random identifier. For sign-in, WatchConnectivity carries a challenge and, after explicit approval in the foreground on iPhone, a single-use code valid for 60 seconds. The watch sends its matching verifier directly to Rails. Passwords and reusable tokens never cross devices. Signing out on the phone leaves an already established watch session active. Both clients re-read Rails using their own credentials. The active watch refreshes on foreground, when a hint arrives and periodically. Manual refresh is available. With no phone, the watch can start and finish a workout using its own connection. A previously verified workout allows offline set recording for four hours. Replay checks the original workout, exercise, equipment, unit and ratio. The watch sends queued completion after its pending sets. Conflicts remain available for review.

Workout detail supplies an optional revision per set. Phone and watch editors submit the revision they opened. Rails rejects stale edits and changes to completion state under the workout lock. A watch correction preserves advanced details by omitting them from the request. A rejected upload waits for explicit retry or individual discard. Discarding cancels any queued finish and keeps later sets.

Local watch simulator checks use two distinct Rails sessions, verify recovery after a dropped acknowledgement and exercise offline logging, sign-out and changed equipment. A separate instrumented simulator check on the iPhone 17 and Apple Watch Ultra 4 confirmed that a set recorded on the phone appeared on the watch, then a set recorded on the watch appeared on the phone. These checks do not verify physical radio delivery or hardware input.

### Body metrics

Apple Health weight sync reads only body mass from the past 90 days after opt-in. Each batch checks the signed-in account and consent before and after upload. Stopping sync prevents further batches. Previously accepted readings remain until deleted. Simulator tests use synthetic samples without requesting access to the Health store and exercise duplicate suppression and deletion against Rails.

The native Progress tab shows the latest weigh-in, the shared 90-day trend, and recent weight and measurement entries. Rails supplies the change from each weigh-in to the previous reading at an earlier time. All measurement fields count toward the measurement history on both clients. Users can log, edit and delete bodyweight, measurements and notes through the shared Rails records. Rails scopes each request to the signed-in account and converts weights using the unit selected when the edit began. The parity inventory tracks advanced analytics.


### Progress photos

The Progress tab links to the native photo gallery. Users can choose an image from Photos, record the date and category, add notes, browse older entries, compare two images and delete a photo. Rails checks ownership on each image request. Both the website and iOS deliver private images with a no-store cache policy. The app and server downsample uploads and strip embedded metadata before storage. Camera capture is available when iOS supplies a camera. Testing that path requires a signed build on a physical device. Old Active Storage links stop resolving after the Rails update deploys. Stored photos remain available through the owner-scoped routes.


### Workout motion and rest timer

The native workout keeps the timer above the bottom safe area while the list scrolls. Start a rest manually or log a set to start it automatically. The timer shows remaining time, transitions into a final-four-second cue, and shows completion until dismissed. The animated progress track and countdown use the same absolute deadline as local notifications. Reduce Motion removes the sweep, spring transitions and rolling digits. The system controls availability of haptics.

Both timer sizes pulse the digits during the final four seconds and play a short chord on each tick, followed by a distinct completion chime. Reduce Motion keeps the final-seconds colour and label. Foreground sounds mix with other audio and respect Silent mode. Background completion uses the same chime when local alerts are enabled.

### Workout Live Activity

Opening or starting an active workout can start a Live Activity when iOS allows it. The Lock Screen and expanded Dynamic Island show elapsed workout time and working sets, including a separate count for working sets queued offline. During rest, the activity shows the same deadline as the in-app timer. Tapping the activity opens the signed-in account’s active workout and restores its running rest countdown while its deadline is current. Gym names, exercise names, weights and notes stay inside Haearn. Completing the workout, queuing its completion, or signing out ends the activity. The countdown runs locally on iOS and uses ActivityKit’s stale date to return to the workout display when rest expires.

### Native push alerts

Rails encrypts APNs tokens at rest and binds each registration to the authenticated mobile session. Moving the token to a new session removes the previous binding. Online sign-out, remote revocation and account security changes remove registrations. Offline sign-out clears the device binding immediately. The sender uses fixed Apple endpoints and generic alert text. Tapping a review alert loads that notification and its exact review through the authenticated API. The iOS app refreshes its feed while visible, and browser presence still suppresses delivery on Rails. The rest timer still schedules locally on iOS, and eligible server rest events can reach a registered device. The Rails and simulator tests use simulated delivery. [Signed-device setup](../ios/README.md#native-push-alerts)


### Training dashboard

The Workouts tab links to a native dashboard for week-to-date comparison, workout frequency, load volume, rep ranges, streaks, recent personal records and completed workout history. Its program preview opens Today’s Session, and the personal-record section shows the same monthly count as the website. The preview uses the saved session name and exercise count after a prescription is recorded. The web and iOS clients use the same Rails analytics calculator and cache. The comparison uses the same elapsed portion of the preceding week, and load volume is expressed as weight × reps in the selected unit. Unit changes invalidate converted values. The Live Activity uses the Haearn workout symbol in both workout and rest states.

Training history and muscle balance shows 12 weeks of training cadence, weekday counts and exercise frequency over 90 days, start-to-finish durations for up to 20 sessions, and primary-muscle recency and 30-day load share. The API uses the website's account-scoped calculations. Older Rails responses still show the existing native dashboard.

The personal-record timeline uses the same bounded set of up to 100 records from the last 12 months as the website. Each exercise and equipment combination has its own row, including equipment-free work. Equal-sized markers use separate colors and symbols for heavier sets and higher single-set load. The native detail list and filters preserve each event's workout date, load, reps, and display units.


### Workout summary and exercise logging

For a scheduled workout, the iPhone exercise page shows the prescribed sets, reps and equipment display load alongside the count of saved working sets. The session summary shows the same count, and the Log set sheet keeps the target visible while entering a working set. The website uses the same equipment unit and load ratio for the target. Open Form cues on the exercise page to see the exercise library’s technique notes.

The native workout summary lists its exercises and supersets with a compact recap of every set. It also supports adding and removing whole exercises. Open Edit exercises and use the exercise’s menu to replace its exercise and equipment or move it into another block. Moving and separating an exercise preserves its logged sets. Replacing it also preserves session notes and loads setup notes from the latest recorded session for the replacement exercise and equipment. Both clients apply the same Rails rules. Each exercise opens a focused logging screen with equipment setup, current and previous sets, progression and load assistance. The focused screen can edit grip, stance, incline angle, and bar type using the website’s choices. Saved variations appear in the workout summary. Swipe right to duplicate a set or left to delete it. Done returns to the session summary. Set recording supports reps, time, distance, effort, technique, equipment and outcomes. Rails supplies history for the exact exercise and equipment and uses the same set and warm-up rules as the website. New sets preserve advanced fields when queued offline. Focused logging uses the workout’s pinned, tinted glass rest timer, and set animations respect Reduce Motion.

The start-workout picker puts the saved default gym first and lets users save a new gym and immediately choose it for the session. Exercise results update as you type in workouts and templates. In the workout picker, create a personal exercise or equipment in the current gym and select it immediately. Rails verifies equipment belongs to the workout gym before adding it to an exercise. The workout picker shows up to three recent machines for the chosen exercise and gym, using the same ranking as the website, and provides a searchable equipment list. The focused exercise screen distinguishes current and previous sets with labelled orange and cyan sections. Both clients show a visual plate stack and the count per side when adding or editing a plate-loaded set. They share the bar and plate catalogue and show the closest load without going over when the exact weight is unavailable.

### Workout history, training library and coaching

Completed workouts appear in a dedicated history screen with gym, single-day and date-range filters. Either range bound can be omitted. Date bounds use local calendar days, and older-workout pagination stays within the selected filters. History totals cover the full filter selection. Both clients count working sets and show total load volume using the account unit. Each workout row shows its duration, exercise and set counts, load volume and muscle groups. A completed session can be saved as a template or repeated with fresh sets, or resumed within one hour when there is no other active workout. The summary shows program adherence where the workout has a prescription. Both clients can correct the start time and a completed workout’s end time. Rails rejects future or reversed times and keeps the workout’s active or completed state. It also supports changing the gym and moving exercise blocks without separating supersets. The native training library supports editing owned gyms, equipment and exercises. A gym in workout history is retained. The advanced dashboard shows muscle load volume, training density, best loads by rep range, lift-to-bodyweight ratios, and Wilks and DOTS scores from the shared Rails calculator.

The completed workout shows the latest review status using a bearer-protected request with no review content. While the summary is visible and a review is pending, the app checks again after 8 seconds, then 16, then every 30 seconds. Only viewing a completed review marks its notification read. Older servers retain the plain coaching link. When a service failure needs intervention, both clients confirm that the workout was saved and suggest trying later without displaying provider diagnostics.

The coaching screen shows completed reviews and previous versions. Users can request a review or refresh its status. While the screen is in the foreground, it subscribes to an authorized workout stream. A change signal reloads coaching through the mobile API and preserves any selected historical review. Returning to the app or reconnecting reloads missed changes. Notification links open the exact version and mark it read after it appears. The mobile payload excludes internal prompts, input snapshots and token usage. The app reconciles the unread badge on foreground, read and sign-out.

### Account security and administration

Native account creation and recovery verify an email code before changing data. Changing the account email or password requires the current password, and an email change also verifies the new address. Accounts can revoke other iOS sessions and share exports from a locally protected temporary file. Rails independently enforces role and password checks for native administrator changes and records committed changes in the audit log.

From an active exercise, use Change equipment on the website or iPhone to choose equipment at that gym or continue without equipment. If sets have already been logged, they keep their original equipment and the next set uses the selected equipment. Sets logged across equipment count toward the same scheduled prescription. The iPhone exercise screen also opens the equipment photo library and lets you add a photo from the camera or Photos.

See the [parity inventory](../ios/parity.yml) for outstanding workflows. Signed iPhone validation requires an Apple signing identity and a device. APNs also needs Push Notifications provisioning and server credentials. Verify changes against the required API contract and simulator checks before deploying the paired Rails API.
