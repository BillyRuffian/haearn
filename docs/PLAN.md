# Haearn Implementation Plan

> Last Updated: January 1, 2027

## Overview

This document outlines the phased implementation of Haearn, a hardcore weightlifting tracking application.

---

## Priority backlog

- [x] Update msgpack to 1.8.8 after the Ruby security audit flagged 1.8.7.

- [x] Add administrator-only AI credit estimates and deduplicated email warnings for low credit, missing pricing and billing failures.

- [ ] **High priority — secure read-only workout integration for external coaching assistants.** Allow an account owner to opt in to automatic, on-demand or scheduled retrieval of their completed workout history, so a coaching client can combine actual training with separately authorized nutrition data without copying individual workouts or relying on Haearn's OpenAI Responses API logs.
  - [ ] Design a minimal, versioned, documented read API or adapter reusing the existing `/api/v1/workout-history` and `/api/v1/workouts/:id` data contracts where appropriate. Support bounded inclusive date ranges, stable IDs/order, pagination, corrections, completed vs active status, exercise and exact equipment/variant context, working/warmup sets, kg, reps, duration/distance where applicable, and recorded RPE/RIR (including genuine RIR 0 vs missing). Preserve account-local dates and canonical units.
  - [ ] Provide explicit user-consented, account-scoped read-only authorization with least privilege, expiration/rotation and revocation. Keep separate from normal mobile sessions and the OpenAI API key; reject writes, cross-account access and all broader account/admin/photo data. Never log or expose secrets or private workout payloads in diagnostics; use TLS and no-store responses.
  - [ ] Verify the chosen client integration and its actual availability (including personal ChatGPT/Codex or a supported secure server-to-server alternative) before relying on it. Document connection, permission scope, disconnection and failure behavior; never require users to paste secrets into chats or public repositories.
  - [ ] Acceptance: an authorized external coach can retrieve complete sessions for an arbitrary supported week, distinguish missing values and corrected sessions, and compare matching exercises/equipment while revoked/expired or other-user credentials fail closed. Add focused request/security/contract tests, rate/size bounds and an end-to-end read-only smoke test; leave existing native API clients and coaching jobs unchanged.

---

## Dependency maintenance

- [x] Pin Ruby 4.1.0 for local development, CI and the production image.

- [x] Raise the Nokogiri security minimum to 1.19.8 and lock the patched release for all supported platforms, addressing GHSA-6hw9-9f4r-6qjx, GHSA-gqcm-cgjr-rj43 and GHSA-m2m9-x8hc-cr69; confirm the frozen bundle, Ruby audit and existing CI checks before merge.

- [x] Raise the secure minimums and lock versions for Bootsnap (1.27.1), Kamal (2.13.0) and RDoc (8.2.0) following the dependency security scan.

- [x] Update crass, rubyzip and JWT. Replace the legacy webpush OpenSSL workaround with the maintained web-push gem.

## Workout coaching

- [x] Show review status on the completed iPhone workout and distinguish failures that need a later retry on both clients.

- [x] Distinguish exhausted API credit from temporary throttling and stop automatic retries when quota is exhausted.

- [x] Use GPT-6.3 Astra Fast with low reasoning effort for new workout reviews and identify model access failures without storing provider messages.

## Apple Watch companion

- [x] Approve watch sign-in on the paired iPhone using a single-use code and a separate watch session.
- [x] Protect watch and phone set edits from concurrent changes. Preserve advanced details on watch corrections, and let members discard a single rejected set or cancel a queued finish.

- [x] Add independent watchOS sign-in, shared active workout retrieval and recording, equipment selection, Digital Crown weight adjustment, warm-up, RIR, rest countdown and workout completion.
- [x] Protect offline watch sets and queued completion by credential binding and exact exercise context. Require watch simulator tests and inspect the embedded watch app in local Release checks.
- [x] Verify the development-signed watchOS Release app and its profile alongside the iPhone and widget.
- [x] Verify bidirectional refresh with separate Rails sessions on paired Apple Watch Ultra and iPhone 17 simulators.
- [ ] Verify physical Crown interaction and signed installation on a watch.

## iOS Client

- [x] Verify app and widget signatures, profile expiry, HealthKit and APNs on the development-signed Release build before device testing.

- [x] Build the unsigned production iPhone app locally and verify release endpoints, privacy settings, bundled resources and the embedded Live Activity.

- [x] Track mobile routes in dispatch order and require feature review when a URL changes controllers or actions.

- [x] Reject mismatched gym, exercise and machine references before reading or changing a workout on the web and mobile API.

- [x] Show each machine’s private preview and saved setup alongside the exercise in native workout summaries.

- [x] Check all app and widget Swift files against the feature inventory and restrict public mobile operations by HTTP method and path.

- [x] Show private equipment thumbnails in the native gym list and workout equipment picker.
- [x] Show saved seat, pin and handle settings on native gym equipment rows and keep labels visible while editing.

- [x] Verify natural rest timer expiry after reducing the default from 90 to 30 seconds in the simulator.
- [x] Verify native retry after a failed coaching review and subsequent live updates.

- [x] Record the revised native architecture and coverage for review. See [iOS feature parity](ios-feature-parity.md).
- [x] Establish the authenticated Rails API and verify native SwiftUI sign-in and workout flows on the simulator.
- [x] Obtain review of the working native client and authorization to continue.
- [x] Add the native rest timer and notification read state, protected offline workout replay, notes, and native share preview.
- [x] Add native account preferences, workout templates, program schedules and cycles, and Today’s Session with adjustments and skip or restore.
- [x] Record the template name in the notes of workouts started from a template or a scheduled program session.
- [x] Add the native Progress tab with body metrics and a bodyweight chart.
- [x] Share the 90-day bodyweight trend and weigh-in changes with the website, and include every measured field in the measurement history.
- [x] Let users opt in to importing Apple Health weight readings into their Haearn account.
- [x] Test synthetic HealthKit weight imports, interrupted batches, account changes and deletion-safe replay with the simulator fixture.
- [x] Add native progress photo selection, upload, browsing, comparison and deletion.
- [x] Pin the iOS rest timer to active workouts with manual start, animated countdown and progress, final-second cues and completion feedback.
- [x] Use and save the account rest default from the native timer, allow independent Live Activity dismissal, and keep native set field labels visible while editing.
- [x] Show the active workout, working sets and rest countdown on the Lock Screen and Dynamic Island.
- [x] Add the native training dashboard using the website’s analytics calculations and unit preferences.
- [x] Add native training cadence, weekday counts, session duration, exercise frequency, muscle recency and load share using shared Rails analytics.
- [x] Add the full native personal-record timeline with exercise, equipment and record-type filters.
- [x] Separate the iOS workout summary from focused exercise screens and support the full set recording fields.
- [x] Show RPE and RIR in the main native set form and keep the last entered measure.
- [x] Give the native workout summary, set editor, and rest timer clearer visual hierarchy and add Reduce Motion-aware feedback when sets change.
- [x] Let the native rest timer expand into a large countdown with larger controls.
- [x] Add a device preference that keeps the iPhone display awake during an active workout in the foreground.
- [x] Add paginated workout history and calendar filtering, repeat and resume, workout notes and deletion, gym changes, exercise block reordering, session adherence, and save as template.
- [x] Add native coach reviews with version history and notification links, account security and data exports, and the gym, equipment and exercise library.
- [x] Add native training density, muscle load and strength analytics, camera capture, app icon badge reconciliation, and an audited administrator dashboard with account search and key administration actions.
- [x] Verify the device-only, unlocked Keychain policy and offline workout backup exclusion in the simulator.
- [x] Retain access to the offline queue through refresh token rotation, migrate existing Keychain entries and prevent a late refresh from restoring signed-out credentials.
- [x] Surface rejected offline workout changes with their original logging context and explicit recovery, including when an exercise is removed remotely.
- [x] Add the native exercise history screen with session sets, notes, equipment filters, records, and progression charts using shared Rails rules.
- [x] Give the native exercise library live search, measurement, load and source filters, and paginate the results.
- [x] Share exercise deletion rules across the website and iPhone. Preserve workout history when a template still references the exercise or a deletion fails.
- [x] Protect gym and equipment links in workouts and templates during library deletion. Clear the account default when an unused default gym is deleted.
- [x] Add private native equipment photo viewing, camera and Photos selection, upload and removal, with previews in workout setup.
- [x] Serve web workout thumbnails and previews through the same account-scoped equipment photo routes, retire legacy storage routes, and clear cached private images from the web app.
- [x] Add shared program cycle history with weekly sessions, archived cycles, completion and adherence, and saved prescriptions linked to workouts.
- [x] Add encrypted, session-bound APNs registrations and native delivery for review and eligible server rest alerts, with exact review routing.
- [x] Add native exercise replacement and moving existing exercises between workout blocks while preserving logged sets.
- [x] Change equipment from an active exercise on the website and iPhone. Keep logged sets on their original equipment and retain progress toward the saved prescription.
- [x] Select the saved set by its effort label before swipe actions and run the full simulator suite locally with bin/ci-ios. Keep API compatibility and feature review required on GitHub.
- [x] Compare pushes to main with the previous tip and require feature-specific review for added and removed website routes.
- [x] Link member features to native source files and required simulator tests. Fail parity checks for missing sources, missing results or unmapped tests.
- [x] Require a simulator round trip for equipment photo preparation, upload, retry, retrieval and removal against isolated Rails storage.
- [x] Add equipment photos from the iPhone workout exercise using the camera or Photos.
- [x] Add live workout coaching refresh and preserve the selected historical review.
- [x] Edit grip, stance, incline angle, and bar type in the native focused exercise screen.
- [x] Surface recently used equipment, add live exercise search, distinguish current sets from past sets, and give the rest timer audible and visual cues.
- [x] Create and select a gym from the native start-workout picker.
- [x] Put the account default first in the native start-workout picker and refresh it after changes to the gym library.
- [x] Create and select a personal exercise or gym equipment without leaving the native workout picker.
- [x] Correct workout times in the native app and website while preserving workout state.
- [x] Filter native workout history by gym, one day or an inclusive date range with either bound optional.
- [x] Add a native workout calendar with shared Rails month totals, local training days, and access to active or completed sessions from a selected day.
- [ ] Verify APNs delivery with the provisioned app and server credentials on a physical iPhone.
- [ ] Complete the remaining member workflows in the parity inventory and verify signed-device behavior.
- [x] Add the route inventory, OpenAPI compatibility check, required simulator test check, and iOS parity workflow.
- [x] Redact member notes, gym locations, body measurements, upload metadata, authorization headers and push credentials from Rails diagnostics. Keep provider error messages out of push logs.
- [x] Require a feature review for mobile API controller changes. Check that every private mobile HTTP operation rejects browser session credentials and returns a no-store response.
- [x] Cover private modal views before app-switcher snapshots. Remove protected export copies after sharing and clear interrupted exports on relaunch.
- [x] Verify hosted CI and required branch checks, then deploy the Rails revision from native review PR #95.
- [x] Run the same iOS parity checks locally and on GitHub, with disposable databases and upload storage.
- [x] Run the web workout rendering, private photo cache, and plate-loading regressions in the shared Rails API parity gate.
- [x] Scope the browser workout queue to the signed-in account and keep entries until Rails acknowledges that exact workout change. Verify ownership before replaying older queue entries.
- [x] Serve the browser replay and plate-loading modules with the JavaScript content type and invalidate stale service-worker assets.
- [x] Scope the cached active workout page to the verified browser session and clear it on sign-out or account change.

---

## Engineering Improvements

### Current Refactor Track
- [x] Refresh the compatible Ruby gem bundle with Bundler 4.1.2, OpenAI 1.8.1, Puma 8.2.0, and JSON 3.2.0. Verify the frozen lockfile, Rails tests, and dependency security audits.
- [x] Update Rack and websocket-driver to patched versions after the GitHub dependency scan flagged new advisories.
- [x] Commit, push and deploy the exercise-classification fix and dependency refresh as `683e2ae0ceebb4f4f9bcd6c4ef2860f34a4ad5b2` via Kamal on October 15, 2026; live `/up` and sign-in return 200, HTTP redirects to HTTPS, and anonymous home redirects to sign-in
- [x] Verify the live Rails 8.1.4 / JSON 3.1.0 / SQLite 2.10.0 runtime, JSON keyword decoding, blank/valid/invalid lift classifications and clearing a classification without saving test records; Solid Queue supervisor, dispatcher, worker and scheduler have current heartbeats
- Deployment handoff: live release is `683e2ae0ceebb4f4f9bcd6c4ef2860f34a4ad5b2`; previous healthy release is `94536a1782afc0826f000930f5ef002e8d36fb05` (`bin/kamal rollback 94536a1782afc0826f000930f5ef002e8d36fb05` if required). No schema changes. The documentation-only follow-up commit does not need deployment. Hosted CI status could not be checked because `gh` returned HTTP 401 (invalid credentials); local verification below passed.
- [x] Refresh Ruby dependencies to current compatible releases, including Rails 8.1.4, Brakeman 8.1.0, JSON 3.1.0, RDoc 8.1.0, SQLite 2.10.0 and OpenAI 0.103.0; retire the JSON < 3 workaround after verifying Rails' keyword-parser fix and JSON/signed-payload regressions
- [x] Verify the updated bundle: RSpec 266 examples, zero failures (40 guarded browser skips); Minitest 296 tests/735 assertions, zero failures/errors; RuboCop 302 files clean; Brakeman 8.1.0 zero warnings/errors; gem/importmap audits clean; production-mode boot and JSON keyword decoding pass; RDoc/IRB load together
- [x] Confirm every direct Gemfile dependency is current and `bundle outdated --strict` is clean; newer indirect majors remain incompatible with parent constraints (`diff-lcs` via RSpec, `hkdf`/`jwt` via webpush, `marcel` via Active Storage)
- [x] Verify the updated Selenium driver with focused desktop/mobile notification browser checks (2 examples, zero failures); verification logs are in `tmp/dependency-*.log`.
- [x] Fix exercise creation and classification clearing when “Not a major lift” submits a blank value by normalizing it to nil at the model boundary
- [x] Verify HTML, Turbo and admin exercise creation, classification clearing, valid lift selection and invalid lift rejection (new regressions reproduced four failures before the fix; targeted request/core/strength-analytics suite: 20 examples, zero failures; RuboCop: 302 files clean)
- [x] Diagnose September 20 weekly email failure: AI exhausted its 6,000-token output budget, then statistics-only delivery timed out on SMTP and remained uncertain
- [x] Give weekly AI reviews GPT-5.4 mini, explicit medium reasoning, and independent 25,000-token/180-second budgets while preserving saved request settings across retries; verify production account model access
- [x] Increase SMTP connection/read timeouts and retain safe handling of ambiguous sends; verify weekly generation, fallback, and delivery regressions (258 RSpec examples, 0 failures, 40 guarded browser skips; 296 Minitest tests, 0 failures; RuboCop: 301 files clean; production-mode SMTP settings verified)
- [x] Persist AI review completion notifications exactly once, with foreground-aware push delivery and recovery
- [x] Synchronize PWA unread badges through service-worker status checks, review/read actions, resume, and sign-out
- [x] Verify AI notification delivery, presence, read authorization, service-worker badge lifecycle, and browser integration (RSpec: 253 examples, 0 failures, 40 guarded browser skips; focused browser suite: 9 passed; worker lifecycle: 12 passed; Minitest: 296 tests, 0 failures; RuboCop: 300 files clean; Brakeman: 0 warnings)
- [x] Retire legacy progression/readiness, plateau, fatigue, volume-drop, and streak-risk advice across workout logging, history, dashboard, analytics, settings, and notification delivery; keep AI reviews, factual charts, PRs, and rest timers
- [x] Verify retired-hint rendering, persisted alert suppression, AI reviews, and rest-timer delivery regressions (full RSpec: 231 examples, 0 failures, 38 guarded browser skips; full Minitest: 296 tests, 0 failures; focused notification browser checks: 2 passed; RuboCop clean)
- [x] Handle blank/zero RPE/RIR combinations as unrecorded in clipboard summaries, with regressions for every nil/zero pair on working and warmup sets
- [x] Omit RPE/RIR from plaintext workout copies when both values are zero, preserving session notes, warmup labels, and RIR 0 paired with a recorded RPE
- [x] Include per-exercise session notes and recorded set RPE/RIR (including RIR 0) in the workout plaintext clipboard summary
- [x] Remove whole template blocks without breaking historical exercise links; exclude removed blocks from future workouts and restore their container when restoring an archived exercise
- [x] Fix coaching lifecycle event bindings so background-tab completion and updates during an in-flight frame request refresh automatically
- [x] Push completed/failed AI coaching changes through private Turbo Streams, preserving historical views and reconnect recovery; replace browser polling with a rust-orange pending spinner
- [x] Show admin AI usage and estimated USD costs for workout and weekly reviews, using verified model rates and explicit missing-usage/pricing states
- [x] Generate persisted weekly AI reviews before weekly email delivery, with immutable report snapshots, duplicate-job protection, bounded retries, and HTML/plain-text coaching
- [x] Include per-exercise session/setup notes from current and historical sessions in workout and weekly AI reviews, with explicit form/tempo/setup comparison guidance
- [x] Add asynchronous, versioned AI workout coaching through the official OpenAI Responses API
  - [x] Persist analysis lifecycle/history and enqueue safely after workout completion
  - [x] Build bounded exact-equipment history and independently tested progression/weekly metrics
  - [x] Validate structured coaching output, handle retries/failures, and record token usage
  - [x] Display completed-workout coaching states with refresh, retry, and reanalysis
  - [x] Document configuration/manual use and verify request, job, service, and browser regressions
- [x] Fix stored template exercise deletion by separating update/delete forms on exercise and template edit pages; cover browser removal/restore, independent submission, and historical links
- [x] Restore production boot after the dependency update by pinning `json` below 3.0 until the Rails JSON-decoding call path is keyword-compatible
- [x] Redesign analytics for explicit time/unit semantics, same-elapsed week comparisons, exact equipment context, ranked comparison bars, accessible chart alternatives, reduced motion, responsive phone/desktop sizing, and guarded multi-viewport regressions
- [x] Add template archive/restore UX and analytics for muscle volume distribution, strength curves, lift ratios, and Wilks/DOTS trends
- [x] Allow template exercises with instantiated workout history to be removed from active template behavior without deleting historical links
- [x] Enforce one active workout per user, redirect duplicate start attempts to it, and append launched templates to the active session
- [x] Exclude setless skipped exercises from exercise history while preserving the latest recorded session in active-workout Last summaries and prefills
- [x] Keep the active-fill swoosh bounded to remaining progress while final 4/3/2/1 cues pulse only the opaque-backed timer background
- [x] Show live current and all-time maximum session volume for each exact exercise+machine during workouts, refreshing after every set mutation
- [x] Make set-row swipe-right duplication reliable on iOS Safari with symmetric partial-reveal/full-action behavior, compatibility-click suppression, threshold-aware cancellation handling, forced PWA cache refresh, and idempotency-safe server cloning
- [x] Refine rest-timer motion with frame-synchronized transform progress, compositor-only cue/completion overlays, stable phone geometry, and explicit reduced-motion behavior
- [x] Restore swipe-right set duplication and align the current workout block to the visible viewport top after a set is added
- [x] Add a history-safe Program Builder and Today’s Session workflow with weekly mesocycles, template-based prescriptions, dated cycles, adjustments/skips, workout linkage, and adherence tracking
- [x] Restore green security scans by installing libvips for Rails-booting importmap audits, replacing interpolated duration SQL with static trusted expressions, and upgrading sqlite3 past GHSA-mwm8-39rw-8826
- [x] Align workout exercises with optional equipment across persistence, add/swap logging, copy/templates, offline replay, exports, history tabs, and exact-context analysis
- [x] Restore the explicit `ruby-vips` dependency required at boot after upgrading to `image_processing` 2.x
- [x] Delegate dashboard analytics aggregation to bounded grouped SQL queries, removing per-week, per-workout, per-exercise, and per-combination query loops while retaining Ruby for stateful chronology rules
- [x] Make active workout logging resilient offline with durable queued sets, optimistic pending rows, idempotent replay, queued workout completion, reconnect/app-resume sync, and automatic service-worker registration
- [x] Align CI with the libvips runtime requirement and validate its version before enabling untrusted-operation blocking
- [x] Unify add-set and edit-set forms around one mobile-first field hierarchy with consistent labels, advanced disclosures, and clear actions
- [x] Add analytics-page training load cards for this week, recent windows, and all time with total tonnage, training time, and explicit analyzed start/end dates
- [x] Harden the Docker runtime package check so libvips is verified from `vips --version` and jemalloc is linked from the system loader cache
- [x] Enforce libvips >= 8.13 for Active Storage image variants at Rails boot and during container builds
- [x] Align active-workout "Last" set summaries with exercise history's visible workout-date ordering and harden history tab sorting
- [x] Keep the bold forge-orange rest-timer visual pulse active on every final countdown pip while preserving the zero-second gradient sweep
- [x] Add alternating forge-orange visual pulses to the final rest-timer countdown pips while preserving the zero-second gradient sweep
- [x] Rebalance rest-timer tones with more midrange presence so cues cut through music while keeping a stern, heavy character
- [x] Restore the Body Metrics mobile settings quick link so the body metrics pages remain discoverable on phone layouts
- [x] Stabilize week-based performance notification tests with fixed dates so volume-drop coverage does not fail on calendar boundaries
- [x] Revoice the rest-timer countdown/completion cues with lower, heavier tones and harden iPhone audio-context warm-up/resume behavior
- [x] Refresh the gym equipment panel in place when retiring or reactivating equipment instead of leaving stale machine lists on screen
- [x] Add versioned public icon URLs so iPhone home-screen installs refresh swapped favicon/PWA assets instead of reusing stale caches
- [x] Swap in the new favicon/PWA icon set and realign the app manifest plus cached shell icon paths
- [x] Make add/swap exercise setup flows iPhone-safe so top Back/Cancel controls clear status-bar/browser chrome and bottom action rows clear the home-indicator area
- [x] Add machine retirement so equipment can be hidden from future workout selection without removing historical workout references
- [x] Clarify active-workout superset presentation so grouped exercises read as one alternating block rather than unrelated standalone entries
- [x] Add final-seconds countdown pips ahead of the rest-timer completion tune, with browser-level regression coverage for the cue order
- [x] Preserve higher internal kg precision so lb-entered exercise weights round-trip cleanly in forms and set displays
- [x] Centralize dashboard page assembly in a dedicated service object to reduce `DashboardController` duplication while preserving existing analytics behavior
- [x] Extract chart/query calculations from `DashboardController` into dedicated analytics services or query objects
- [x] Consolidate add-set and edit-set UIs around shared form partials/components to reduce drift
- [x] Add focused frontend behavior coverage for critical Stimulus controllers (set logging, add/edit visibility, notifications, offline sync)
  - [x] Add an initial Capybara system regression for add-set/edit-set visibility behavior
  - [x] Add a browser-level regression for the set-form `Last` button copying extended previous-session fields
  - [x] Add a browser-level regression for the notifications dropdown feed loading and mark-all-read flow
  - [x] Keep the mobile notifications dropdown within the viewport on phone-sized screens
  - [x] Add a browser-level regression for the offline confidence widget queued/error/retry state
  - [x] Add a browser-level regression for set duplicate plus inline edit save/cancel flows
  - [x] Add a browser-level regression for the rest timer panel swap/default display/sweep animation contract
- [x] Realign workout logging request/view contracts so completed workouts hide add-exercise entry points, rest-timer stage panels stay present, and completed workouts show AI coaching (legacy grouped progression updates retired)
- [x] Repair shared fixture integrity for `users(:system)` / session-backed browser specs and restore a full green test baseline
- [x] Make the Minitest harness honor `PARALLEL_WORKERS=1` and default SQLite test runs to single-process mode to avoid `database is locked` failures
- [x] Gate JS system specs behind explicit CI opt-in (`RUN_JS_SYSTEM_SPECS=1`) so the default GitHub Actions test job stays deterministic while a dedicated browser job can still run them
- [x] Re-stabilize the layout-mounted rest timer so workout-page panels swap cleanly, the active animation keeps the sweeping gradient treatment, and stale local duration overrides cannot beat a changed user default
- [x] Keep the workout rest-timer footer hidden while add/edit set forms are active, and re-sync layout-mounted timer panels after Turbo navigation so only the active countdown or collapsed start state is visible
- [x] Harden browser regressions against fixed-bottom install-prompt overlays and hidden Bootstrap dropdown timing by using direct Turbo/form actions in system specs
- [x] Rework the active workout block header so the block number leads on the left while `+ S.Set` stays grouped on the right
- [x] Normalize controller-driven exercise and equipment collections to alphabetical ordering via shared `ordered` scopes, including workout pickers and admin review flows
- [x] Add a concise contributor-oriented `README.md` covering architecture, core flows, and local development conventions

---

## Phase 1: Foundation & Authentication

### 1.1 Authentication Setup
- [x] Run `rails generate authentication`
- [x] Add user profile fields:
  - `preferred_unit` (string, default: 'kg')
  - `name` (string)
- [x] Create registration flow
- [x] Integrate the approved existing Cloudflare Turnstile widget into sign-up with Stimulus, strict server verification, explicit hostnames, expiry/retry handling and closed-registration precedence
- [x] Configure `turnstile.secret` through Rails credentials and confirm Cloudflare accepts the secret using an invalid-token probe without exposing the secret
- [x] Complete sign-up human-verification acceptance _(User confirmed the integration working on October 23, 2026 after taking over deployment. Automated regressions cover token replay rejection; the user's confirmation closes the outstanding human-browser acceptance check.)_
- [x] Extend the existing Turnstile widget to login, reset-email requests and password changes with separate server-checked actions, shared UI, and failure/retry handling
- [x] Style login/register pages (dark theme)
- [x] Add current user helper methods

### 1.2 Database Schema - Core Models
- [x] Gym model with user association
- [x] Exercise model with types (reps/time/distance)
- [x] Machine model with equipment types and weight ratio
- [x] Workout model with blocks
- [x] WorkoutBlock model for supersets
- [x] WorkoutExercise with session/persistent notes
- [x] ExerciseSet with warmup flag

### 1.3 Exercise Seeds
- [x] Create `db/seeds/exercises.rb` with common exercises:
  - Compound lifts (Bench, Squat, Deadlift, OHP, Row)
  - Isolation exercises (Curls, Tricep extensions, etc.)
  - Cable exercises
  - Machine exercises
  - Bodyweight exercises
  - Time-based (Planks, Dead hangs)
  - Distance-based (Farmer's walks)
- [x] 103 exercises seeded
- [x] Refine the global exercise seed catalog to prefer movement-based names over equipment-prefixed duplicates, with deprecated equipment aliases merged into canonical exercises on reseed

### 1.4 Dark Theme Styling
- [x] Create custom Bootstrap variables in `application.bootstrap.scss`:
  - Dark background colors
  - Iron/rust accent colors
  - Custom component styling
- [x] Create base layout with:
  - Dark navbar
  - Mobile-optimized navigation
  - Footer with app info

---

## Phase 2: Gyms & Machines CRUD

### 2.1 Gyms
- [x] `GymsController` with full CRUD
- [x] Turbo Frame for inline editing
- [x] Mobile-friendly list/card views
- [x] Quick-add form

### 2.2 Machines
- [x] `MachinesController` (nested under gyms)
- [x] Equipment type selector
- [x] Weight ratio input for cables
- [x] Display unit selector
- [x] Persistent notes field

### 2.3 Machine Photos
- [x] Active Storage setup (local disk storage, not cloud)
- [x] Multiple photos per machine (gallery)
- [x] Camera capture directly from mobile (not just file picker)
- [x] Photo use cases:
  - Machine identification (which leg press is this?)
  - Seat/pad position settings
  - Pin placement for adjustments
  - Cable attachment setup
  - Weight stack/plate configuration
- [x] Photo thumbnails on machine list
- [x] Full-screen photo viewer with swipe
- [x] Delete/reorder photos
- [ ] Optional: annotate photos (draw circles/arrows on settings)

### 2.4 Exercise Library
- [x] `ExercisesController` for viewing/creating
- [x] Filter by type (reps/time/distance)
- [x] Search functionality
- [x] Mark user-created vs global exercises
- [x] Search-as-you-type with instant results

---

## Phase 3: Workout Logging (Core Feature)

### 3.1 Start/End Workout
- [x] "Start Workout" button on dashboard
- [x] Select gym
- [x] Create Workout record with `started_at`
- [x] Active workout indicator in navbar
- [x] "Finish Workout" sets `finished_at`
- [x] Workout timer showing elapsed time

### 3.2 Adding Exercises to Workout
- [x] Exercise picker (search + modal)
- [x] Create WorkoutBlock + WorkoutExercise
- [x] Optional machine selection (filtered by gym)
- [x] Show persistent notes from last time

### 3.3 Superset/Circuit Support
- [x] "Add to Block" vs "New Block" options
- [x] Visual grouping of block exercises
- [x] Block ordering (drag & drop)

### 3.4 Set Logging
- [x] Quick-add set form
- [x] Weight input with unit conversion
- [x] Reps/Time/Distance based on exercise type
- [x] Warmup checkbox
- [x] Show previous workout's sets for reference
- [x] Turbo Stream for instant feedback
- [x] "+1 Rep" quick button from previous set
- [x] Show AI coaching after workout completion; legacy grouped progression updates retired in September 2026
- [x] Apply deterministic add-set prefill order (blank with no history; first set from prior session set 1; subsequent sets from immediate prior current set, including warmup/modifier fields)
- [x] Make the set-form "Last" button copy the full previous-session payload, including warmup/AMRAP and extended tracking flags
- [x] Hide the per-exercise add-set trigger while any inline set edit form is active in that exercise card
- [x] Keep "Last" workout references pinned to the most recent completed matching exercise+machine session, using session/set completion order rather than `created_at`
- [x] Expand regression coverage around "Last" history behavior to include session-order vs `created_at` drift and exact machine scoping across helper, request, and model layers
- [x] Order previous matching exercise+machine session selection by workout completion chronology (`finished_at`) rather than workout start time
- [x] Keep exercise history views ordered by the visible workout date (`started_at`) and per-session set completion chronology, not raw `created_at`
- [x] Treat `machine_id` on exercise history as the initially active tab, while still rendering tabs and session details for other machines used on that exercise
- [x] Prefer an earlier matching exercise+machine already logged in the current workout over an older finished session when rendering `Last` data and seeding new-set defaults

### 3.5 Rest Timer (Stimulus)
- [x] `rest_timer_controller.js`
- [x] Default countdown timer (configurable, saved to localStorage)
- [x] Skip button to dismiss immediately
- [x] +15s / -15s adjustment buttons
- [x] Audio/vibration alert when complete
- [x] Auto-start after logging a set
- [x] Visible countdown in UI
- [x] Remember last-used duration per exercise
- [x] Floating action button to manually start
- [x] Keep the active-workout rest-timer runtime mounted across navigation so expired timers still complete and alert after reconnect
- [x] Persist client-originated rest-timer completions without immediate push fanout to avoid duplicate same-device background alerts
- [x] Bootstrap the rest-timer runtime from the user's configured `default_rest_seconds`
- [x] Keep workout logging timers driven by the user's default rest setting rather than per-block overrides
- [x] Ensure new workout blocks created from add/move logging flows inherit the user's default rest instead of a hardcoded 90 seconds

### 3.6 Notes
- [x] Overall workout notes field

### 3.7 Barbell Plate Calculator
- [x] `plate_calculator_controller.js` Stimulus controller
- [x] Show plate breakdown for barbell exercises
- [x] Visual bar/plate graphic representation:
  - Bar assumed to be 20kg (kg) or 45lbs (lbs)
  - Standard Olympic plate colors (Red=25kg, Blue=20kg, Yellow=15kg, Green=10kg, White=5kg, etc.)
  - Plates sized proportionally to weight
  - Show one side of the bar (plates are symmetric)
- [x] Calculate the closest symmetric load using the fewest plates and share the plate catalogue with the native set editor
- [x] Display below weight input on set form for barbell machines
- [x] Per-exercise session notes display
- [x] Per-exercise persistent notes (copied from previous workout)

---

## Phase 4: History & Progress

### 4.1 Workout History
- [x] List all past workouts
- [x] Filter by gym, date range
- [x] Workout detail view
- [x] Copy workout (duplicate to new session)
- [x] Edit historical workouts (metadata, exercises, sets)
- [x] Continue recently finished workouts (within 1 hour)
- [x] Muscle group badges on workout cards

### 4.2 Exercise History
- [x] View all sessions for an exercise
- [x] Filter by machine (tabs)
- [x] Show sets, weights, volume

### 4.3 Personal Records
- [x] Calculated PRs (no separate model needed)
- [x] Track PRs per exercise (displayed on history page)
- [x] PR types:
  - Heaviest set (weight)
  - Best single set volume (weight × reps)
  - Best session volume
- [x] PR badges/highlights in history

### 4.4 Progress Charts
- [x] Integrate Chart.js via importmap
- [x] Weight progression over time
- [x] Volume over time
- [x] Workout frequency (8-week bar chart on dashboard)

### 4.5 Advanced Visualizations (Future)
- [x] **Workout Consistency Visualization** - Last 12 weeks bar chart + day-of-week pattern (replaced GitHub-style heatmap)
- [x] **PR Timeline** - Scatter plot showing when PRs were hit across all lifts
- [x] **Estimated 1RM Trend** - Track e1RM over time (more meaningful than raw weight)
- [x] **Volume Distribution Pie Chart** - Breakdown by muscle group (weekly/monthly)
- [x] **Lift Ratio Spider Chart** - Balance between major lifts (squat/bench/deadlift/OHP)
- [x] **Rep Range Distribution** - Bar chart showing % of sets in each rep range (1-5, 6-10, 10+)
- [x] **Training Density** - Volume per minute/hour over time (workout efficiency)
- [x] **Tonnage Tracker** - Total weight lifted per session/week/month (area chart)
- [x] **Strength Curve** - Performance at different rep ranges per exercise (are you better at 3s or 10s?)
- [x] **Session Duration Trends** - Are workouts getting longer/shorter?
- [x] **Body Map Heatmap** - Visual showing which muscles trained recently (recovery indicator)
- [x] **Exercise Frequency Ranking** - Bar chart of most-performed exercises
- [x] **Consistency Streaks** - Current/longest streak visualizations
- [x] **Week-over-Week Comparison** - Side-by-side volume bars for this week vs last
- [x] **Wilks/DOTS Score Over Time** - Opt-in training estimate from free-weight SBD e1RMs and recent bodyweight
- [x] **Plateau Detector retired** — replaced by contextual AI review feedback
- [ ] **Training Split Adherence** - Planned vs actual sessions (donut chart)

---

## Phase 5: Unit Conversion System

### 5.1 Weight Conversion Module
- [x] `WeightConverter` service object (`app/services/weight_converter.rb`)
- [x] `to_kg(value, from_unit)` - convert any unit to kg
- [x] `from_kg(value, to_unit)` - convert kg to any unit
- [x] `machine_to_kg()` / `kg_to_machine()` - handle machine display units and weight ratios
- [x] Handle machine display units vs user preference
- [x] Full test coverage (`test/services/weight_converter_test.rb`)

### 5.2 Display Helpers
- [x] `weight_display(kg_value, precision:)` helper - formatted with unit
- [x] `weight_value(kg_value)` helper - numeric value only
- [x] `weight_unit` helper - current user's unit preference
- [x] Input fields convert on submit via controller

---

## Phase 6: PWA & Offline Support

### 6.1 PWA Manifest
- [x] Update `manifest.json.erb`:
  - App name, icons (PNG + SVG)
  - Theme colors (dark)
  - Display: standalone
  - Start URL
  - App shortcuts (Start Workout, History, Exercises)

### 6.2 Service Worker
- [x] Cache app shell (HTML, CSS, JS)
- [x] Cache-first for static assets
- [x] Network-first for dynamic content
- [x] Skip Turbo Stream requests
- [x] Background sync event listener

### 6.3 Offline Workout Logging
- [x] IndexedDB for offline storage (haearn-offline)
- [x] `offline_controller.js` - network status detection
- [x] `offline_form_controller.js` - queue forms when offline
- [x] Offline indicator banner in layout
- [x] Auto-sync when back online
- [x] Service worker message passing for sync

### 6.4 Install Prompt
- [x] `install_prompt_controller.js` Stimulus controller
- [x] "Add to Home Screen" banner
- [x] Track installation with dismissal memory
- [x] Detect standalone mode

---

## Phase 7: Polish & UX

### 7.1 Dashboard
- [x] Current workout status (active workout indicator)
- [x] Recent workouts (last 5 completed)
- [x] Quick stats (workouts this week, volume, PRs)
- [x] Quick-start buttons (Start Workout, View History)
- [x] Workout frequency chart
- [x] Split dashboard into Overview + Analytics tabs (graphs moved to dedicated `dashboard#analytics` page)

### 7.2 Mobile Optimization
- [x] Touch-friendly tap targets (44px minimum)
- [x] `swipeable_controller.js` for swipe gestures
- [x] Bottom navigation bar (`_bottom_nav.html.erb`)
- [x] Safe area padding for notched devices
- [x] iOS font-size fix to prevent zoom
- [x] Settings button in navbar (replaces hamburger menu on mobile)
- [x] Analytics access in bottom navigation for mobile users

### 7.3 User Settings
- [x] Settings page (`SettingsController`)
- [x] Profile settings (name, email)
- [x] Password change with current password verification
- [x] Preferences:
  - [x] Preferred weight unit (kg/lbs)
  - [x] Default rest timer duration (30-300 seconds, slider)
- [x] Sign out
- [x] New workout blocks default to user's preferred rest duration
- [x] `rest_slider_controller.js` for live slider display

### 7.4 Turbo Enhancements
- [x] Turbo Frames for all CRUD (already implemented)
- [x] Turbo Streams for real-time set updates (already implemented)
- [x] `loading_controller.js` for loading states
- [x] Skeleton loading CSS classes
- [x] Custom turbo-progress-bar styling

---

## Phase 7.5: Granular Tracking (Future)

### 7.5.1 Equipment Modifiers
- [x] Belt used (boolean per set) - PRs with/without are different
- [x] Wraps/sleeves (knee, wrist, elbow)
- [x] Straps used (for grip-limited exercises)
- [x] Track "raw" vs "equipped" PRs separately _(PR calculator now supports equipped/raw filtering; history shows heaviest raw and equipped sets separately, and live set rows show `RAW PR`/`EQ PR` badges)_

### 7.5.2 Exercise Variations
- [x] Grip width (close/normal/wide)
- [x] Stance (narrow/normal/wide/sumo)
- [x] Incline/decline angle for benches
- [x] Bar type (straight, EZ-curl, SSB, trap bar, cambered)
- [x] Store as modifiers on WorkoutExercise, not separate exercises

### 7.5.3 Set Outcomes
- [x] Failed rep tracking (attempted but didn't complete)
- [x] Partial reps (half reps, cheat reps)
- [x] Spotter assisted (and how much help)
- [x] Pain/discomfort flag on set (something tweaked)

### 7.5.4 Advanced Loading
- [x] Band tension (accommodating resistance)
- [x] Chain weight
- [x] Blood flow restriction (BFR) sets
- [x] Tempo prescription (3-1-2-0 format: eccentric-pause-concentric-pause)

### 7.5.5 Form Video
- [ ] Record video of a set (Active Storage, local)
- [ ] Attach video to specific ExerciseSet
- [ ] Quick playback for form review
- [ ] Optional: side-by-side comparison of same lift over time

### 7.5.6 Exercise Cues
- [x] Personal form reminders per exercise ("squeeze at top", "elbows tucked")
- [x] Display cues when exercise is selected
- [x] Quick-add cues during workout

---

## Database Schema Diagram

```
┌─────────────────────┐
│        User         │
├─────────────────────┤
│ id                  │
│ email               │
│ password_digest     │
│ name                │
│ preferred_unit      │
│ default_rest_seconds│
└──────────┬──────────┘
         │
    ┌────┴────┬──────────────────┐
    │         │                  │
    ▼         ▼                  ▼
┌───────┐ ┌─────────┐    ┌──────────┐
│  Gym  │ │Exercise │    │ Workout  │
├───────┤ ├─────────┤    ├──────────┤
│ name  │ │ name    │    │ gym_id   │
│ notes │ │ type    │    │ notes    │
└───┬───┘ │has_weight│   │started_at│
    │     └─────────┘    └────┬─────┘
    │                         │
    ▼                         ▼
┌─────────┐           ┌──────────────┐
│ Machine │           │ WorkoutBlock │
├─────────┤           ├──────────────┤
│ name    │           │ position     │
│equip_type│          │ rest_seconds │
│weight_ratio│        └──────┬───────┘
│display_unit│               │
└─────────┘                  ▼
                     ┌─────────────────┐
                     │ WorkoutExercise │
                     ├─────────────────┤
                     │ exercise_id     │
                     │ machine_id      │
                     │ position        │
                     │ session_notes   │
                     │ persistent_notes│
                     └────────┬────────┘
                              │
                              ▼
                      ┌─────────────┐
                      │ ExerciseSet │
                      ├─────────────┤
                      │ is_warmup   │
                      │ weight_kg   │
                      │ reps        │
                      │ duration_sec│
                      │ distance_m  │
                      │ completed_at│
                      └─────────────┘
```

---

## API Endpoints (for future reference)

All endpoints return HTML with Turbo or Turbo Stream responses.

```
# Authentication
GET    /sign_in
POST   /sessions
DELETE /sessions
GET    /sign_up
POST   /users

# Gyms
GET    /gyms
POST   /gyms
GET    /gyms/:id
PATCH  /gyms/:id
DELETE /gyms/:id

# Machines (nested)
GET    /gyms/:gym_id/machines
POST   /gyms/:gym_id/machines
GET    /gyms/:gym_id/machines/:id
PATCH  /gyms/:gym_id/machines/:id
DELETE /gyms/:gym_id/machines/:id

# Exercises
GET    /exercises
POST   /exercises
GET    /exercises/:id
PATCH  /exercises/:id
DELETE /exercises/:id

# Workouts
GET    /workouts
POST   /workouts
GET    /workouts/:id
PATCH  /workouts/:id
DELETE /workouts/:id
POST   /workouts/:id/finish

# Workout Blocks
POST   /workouts/:workout_id/blocks
PATCH  /workouts/:workout_id/blocks/:id
DELETE /workouts/:workout_id/blocks/:id

# Workout Exercises
POST   /blocks/:block_id/exercises
PATCH  /workout_exercises/:id
DELETE /workout_exercises/:id

# Sets
POST   /workout_exercises/:workout_exercise_id/sets
PATCH  /sets/:id
DELETE /sets/:id
```

---

## Style Guide

### Colors
```scss
// Primary palette
$background-dark: #121212;
$background-card: #1a1a1a;
$background-elevated: #242424;

// Accent colors
$iron-primary: #71797E;      // Gunmetal gray
$iron-light: #A9A9A9;        // Dark gray
$rust-accent: #B7410E;       // Rust orange
$rust-light: #CD5C5C;        // Indian red

// Functional
$success: #28a745;
$warning: $rust-accent;
$danger: #dc3545;
$info: #17a2b8;

// Text
$text-primary: #e0e0e0;
$text-secondary: #9e9e9e;
$text-muted: #6c757d;
```

### Typography
- Headers: Bold, industrial feel
- Body: Clean, readable
- Numbers: Monospace for alignment

---

## Testing Strategy

### Unit Tests
- Model validations
- Weight conversion logic
- PR calculations

### Integration Tests
- Authentication flow
- Workout creation flow
- Set logging

### System Tests
- Full workout session
- Superset creation
- Timer functionality

---

## Milestones

| Milestone | Target | Description |
|-----------|--------|-------------|
| M1 | Week 1 | Auth + Dark theme + Basic models |
| M2 | Week 2 | Gyms, Machines, Exercises CRUD |
| M3 | Week 3-4 | Core workout logging |
| M4 | Week 5 | History & basic progress |
| M5 | Week 6 | Charts & PRs |
| M6 | Week 7-8 | PWA & Offline |
| M7 | Ongoing | Polish & refinement |

---

## Phase 8: Advanced Training Features

### 8.1 Workout Templates & Programs
- [x] Create reusable workout templates from past workouts
- [x] Program builder (weekly schedules, mesocycles)
- [ ] Popular split templates (PPL, Upper/Lower, Full Body)
- [ ] Deload week automation (reduce volume/intensity by %)
- [ ] Program progression rules (linear, double progression, wave loading)

### 8.2 Auto-Regulation & Suggestions
- [x] RPE (Rate of Perceived Exertion) logging per set
- [x] RIR (Reps in Reserve) tracking
- [x] Retire heuristic weight-increase suggestions; AI reviews now provide next-session guidance
- [x] Retire heuristic fatigue indicators from dashboard and active workouts
- [x] Retire "Ready to progress" notifications and their rep-target setting

### 8.3 1RM Calculator & Projections
- [x] Calculate estimated 1RM from any set (Epley, Brzycki formulas) _(OneRmCalculator service, shown on exercise history)_
- [x] Track e1RM trends over time _(e1RM trend chart on exercise history page)_
- [ ] Percentage-based programming (work at 80% of 1RM, etc.)
- [ ] Strength standards comparison (beginner → elite)

### 8.4 Advanced Set Types
- [x] Drop sets (weight decrements tracked) _(set_type field on ExerciseSet, badge display)_
- [x] Rest-pause sets (micro-rest within set) _(set_type: rest_pause)_
- [x] Cluster sets (inter-rep rest) _(set_type: cluster)_
- [x] Myo-reps / Back-off sets _(set_type: myo_rep, backoff)_
- [x] AMRAP sets (as many reps as possible, flag for PR tracking) _(is_amrap boolean, already existed)_
- [x] Tempo tracking (eccentric/pause/concentric, e.g., 3-1-2) _(4-field tempo: ecc/pause_bottom/con/pause_top, displayed as 3-1-2-0)_

### 8.5 Warm-up Generator
- [x] Auto-generate warmup sets for working weight
- [x] Configurable progression (e.g., bar → 50% → 70% → 85% → work sets)
- [x] One-tap "add warmups" to exercise

### 8.6 Body Metrics Tracking
- [x] Bodyweight log (morning weigh-ins) _(BodyMetric model with datetime, weight_kg, measurements in cm, trend charts)_
- [x] Body measurements (arms, chest, waist, legs) _(Optional measurements: chest, waist, hips, left/right arms, left/right legs in cm)_
- [x] Progress photos with date overlay _(ProgressPhoto model with Active Storage, category poses, date/weight overlay, comparison view)_
- [x] Wilks/DOTS training-score calculation for powerlifters _(requires an explicit scoring category; scores use free-weight SBD e1RM estimates and recent bodyweight, without meet-style classifications)_
- [x] Bodyweight-relative strength tracking (e.g., 2x BW squat) _(Displays on exercise history PRs, shows ratio like "2.1x BW" with best lift @ bodyweight)_
- [x] Mobile/PWA quick access for body metrics via Settings quick links _(Added a `Body Metrics` link to mobile Settings quick links; logging remains accessible from the Body Metrics page.)_

### 8.7 Recovery & Readiness
- [ ] Sleep quality logging (hours, rating)
- [ ] Muscle soreness tracker (body map)
- [ ] Recovery score based on recent volume + rest
- [ ] Suggest rest days when volume is excessive

---

## Phase 9: Data & Analysis

### 9.1 Data Export/Import
- [ ] Export workouts to CSV/JSON (routes defined but not implemented)
- [ ] Export PR history
- [ ] Import from other apps (Strong, Hevy, etc.)
- [ ] Backup/restore functionality

### 9.2 Advanced Analytics
- [x] Volume per muscle group (7-day recovery map on dashboard)
- [ ] Training frequency heatmap
- [ ] Exercise balance analysis (push/pull ratio, anterior/posterior)
- [x] Retire heuristic plateau alerts in favor of AI reviews
- [x] Workout consistency streaks

### 9.3 Comparison Tools
- [ ] Compare any two workouts side-by-side
- [ ] Week-over-week volume comparison
- [ ] "This time last year" view

### 9.4 Weekly Email Summary
- [x] Add `weekly_summary_email` boolean to users (opt-in, default false)
- [x] Create `WeeklySummaryCalculator` service:
  - Calculates weekly stats (workouts, volume, sets, reps, duration)
  - Compares to 12-week historical average with percentages
  - Generates highlights (volume spikes, consistency, PR achievements)
  - Returns top 5 exercises by volume
  - Detects new PRs from the week
  - Tracks consistency and training streaks (max 52 weeks)
- [x] Create `WeeklySummaryMailer` with dark theme templates:
  - HTML email matching website aesthetic (iron/rust colors)
  - Plain text fallback
  - Comprehensive weekly insights and comparisons
- [x] Modernize the weekly summary for wide and narrow email clients, disclose the available-history baseline, and calculate percentage changes from unrounded calendar-week averages
- [x] Create `SendWeeklySummariesJob` for batch email sends
- [x] Configure recurring job (every Sunday at 6am via `recurring.yml`)
- [x] Add settings UI toggle for email preference
- [x] Add mailer preview for testing (`/rails/mailers`)

---

## Phase 10: Quality of Life

### 10.1 Exercise Management
- [ ] Exercise substitution suggestions (similar movement patterns)
- [ ] Mark machines as broken/unavailable at gym
- [ ] Equipment "favorites" for quick selection
- [ ] Exercise notes/cues library (form reminders)

### 10.2 Injury Management
- [ ] Log injuries with affected body parts
- [ ] Auto-flag exercises that stress injured areas
- [ ] "Safe alternatives" suggestions during injury

### 10.3 Competition Mode (Powerlifting)
- [ ] Meet day tracker (3 attempts per lift)
- [ ] Attempt selection helper
- [ ] Meet history and totals
- [ ] Weigh-in countdown

---

## Phase 11: Workflow & Convenience

### 11.1 Quick-Swap Exercise Mid-Workout
- [x] "Swap" action on WorkoutExercise opens exercise/machine picker
- [x] Replaces exercise_id/machine_id in-place, preserving block position and logged sets
- [x] Common scenario: equipment is occupied, swap to an alternative fast

### 11.2 Auto-Fill Weight From Last Session
- [x] Pre-fill weight (and reps) inputs from the corresponding set of the previous session
- [x] "Copy last" button on set form for one-tap population
- [x] Preserve history-based set prefills without heuristic progression overrides

### 11.3 Workout Pinning / Favorites on Dashboard
- [x] Pin/favorite workouts or templates for quick access
- [x] Dashboard shows pinned workouts with one-tap "Start this again"
- [x] Faster than scrolling history to find and copy a routine

### 11.4 Calendar View for Workout History
- [x] Monthly calendar grid with colored dots on training days
- [x] Clickable days to filter/view that day's workout(s)
- [x] Complements existing streak and frequency charts for spotting consistency gaps
- [x] Mobile calendar simplified to activity-colored cells + workout-count indicator (hide per-day volume/set details on small screens)
- [x] Added stronger activity heat tiers (1/2/3/4+ workouts) with higher-contrast count badges for faster mobile scanning

### 11.5 Per-Block Rest Timer Configuration
- [x] Expose rest time adjuster on each block header during active workout
- [x] Compound lifts need 3-5 min, accessories need 60-90s
- [x] Block already has `rest_seconds` in schema — surface it in the UI

### 11.6 Prioritized Existing Items
- [x] **Data export (CSV/JSON)** — Fully implemented in SettingsController (export_data, export_csv, export_prs).
- [x] **AMRAP sets** — Boolean flag on ExerciseSet + badge. Many popular programs (5/3/1, nSuns, GZCLP) rely on AMRAP final sets.
- [x] **Percentage-based programming** — With e1RM tracking already built, let users input "5x5 @ 80%" and auto-calculate working weight.

---

## Phase 11.7 Regression Safety Net

- [x] Add RSpec regression suite for high-risk UI flows (workout show actions, timer markup transitions, machine-unit set display, settings quick links)
- [x] Configure RSpec to use existing Rails fixtures (`test/fixtures`) for fast, deterministic request/helper specs
- [x] Expand RSpec safety net to cover core gym-user workflows (auth guardrails, workout lifecycle start/add/log/finish, settings preference updates)
- [x] Add RSpec coverage for push notification persistence endpoints (subscription create/remove, rest-timer notification dedupe)
- [x] Add RSpec coverage for admin audit log access/filter behavior (admin-only access + action filtering)

---

## Phase 12: Admin Panel & Authorization (Pundit)

### 12.1 Pundit Setup & Admin Role
- [x] Add `pundit` gem to Gemfile
- [x] Run `bundle install`
- [x] Add `admin` boolean column to `users` table (default: `false`)
- [x] Run `rails generate pundit:install` to create `ApplicationPolicy`
- [x] Include `Pundit::Authorization` in `ApplicationController`
- [x] Add `after_action :verify_authorized` (with appropriate skips)
- [x] Create admin seed user in `db/seeds.rb`

### 12.2 Authorization Policies
- [x] `UserPolicy` — admin can list/edit/destroy any user; users can edit own profile
- [x] `ExercisePolicy` — admin can CRUD global exercises (user_id: nil); users can only CRUD their own
- [x] `GymPolicy` — users manage own gyms; admin can view all
- [x] `MachinePolicy` — users manage own machines; admin can view all
- [x] `WorkoutPolicy` — users manage own workouts; admin can view all
- [x] `WorkoutTemplatePolicy` — admin can create "official" templates; users manage own
- [x] `BodyMetricPolicy` — users manage own; admin can view all (aggregate stats)

### 12.3 Admin Namespace & Layout
- [x] Create `Admin::` namespace with `admin/` route prefix
- [x] Admin-specific layout with distinct styling (iron-red accent header/sidebar)
- [x] Admin dashboard (`Admin::DashboardController`) with:
  - Total users / active users (last 7/30 days)
  - Total workouts logged (this week/month/all time)
  - New registrations chart
  - Most popular exercises
  - System health (DB size, storage usage)
- [x] Navigation: Dashboard, Users, Exercises, Analytics

### 12.4 User Management
- [x] `Admin::UsersController` — list, show, edit, deactivate users
- [x] Search/filter users by name, email, signup date, activity
- [x] View user stats (workouts, volume, last active)
- [x] Grant/revoke admin role
- [x] Deactivate/reactivate accounts (soft delete, not hard delete)
- [x] Impersonate user for debugging (with audit log)

### 12.5 Global Exercise Management
- [x] `Admin::ExercisesController` — full CRUD for global exercises (user_id: nil)
- [ ] Bulk import/edit exercises
- [x] Manage exercise categories and muscle group mappings
- [x] Review user-created exercises for promotion to global library
- [x] Merge duplicate exercises

### 12.6 Content & Data Administration
- [x] View aggregate analytics (most used exercises, popular gyms, avg workout duration)
- [ ] Manage workout templates flagged as "official"
- [ ] Data export tools (all users, all workouts — CSV/JSON)
- [x] Audit log for admin actions (who did what, when)

### 12.7 Admin Access Control
- [x] Add a persistent, audited registration switch on the admin dashboard; enforce closed registrations on sign-up submissions and show a clear closed message with a sign-in link
- [x] `before_action` guard in `Admin::BaseController` requiring admin role
- [x] Redirect non-admins with flash message
- [ ] Rate-limit admin actions (optional)
- [x] Admin activity log (track logins, user edits, exercise changes)

---

## Phase 13: Data Model Alignment

### 13.1 Machine Optionality Consistency
- [x] Align `workout_exercises.machine_id` nullability with product intent (optional machine support)
- [x] Update model validations/associations and controller flows for true optional machine selection
- [x] Add migration + backfill strategy for existing records _(The old constraint guaranteed every existing row already had a valid machine, so no data rewrite is needed; the migration preserves those IDs and permits new nil values. Rollback refuses once equipment-free history exists.)_
- [x] Add regression tests for workout logging, history, PRs, and filters when machine is nil

---

## Phase 14: Offline Sync Reliability

### 14.1 Conflict Detection & Resolution
- [ ] Define conflict policy for offline queued actions (last-write-wins vs timestamp/version checks)
- [ ] Detect stale updates/deletes during sync replay
- [ ] Surface conflict UI with user choices (keep local, keep server, merge where possible)
- [x] Add idempotency keys/replay safeguards for queued set submissions _(Each set form carries a stable client request UUID; IndexedDB deduplicates queued requests and the server enforces a unique replay key.)_
- [ ] Add end-to-end tests for offline create/edit/delete conflict scenarios

---

## Phase 15: Performance & Scalability

### 15.1 Analytics Query Hardening
- [ ] Add profiling pass for dashboard/history queries on large datasets
- [x] Add/adjust DB indexes for heavy filters/grouping paths (dates, user_id, exercise_id, machine_id) _(Added composite index `workouts(user_id, finished_at)` to accelerate per-user time range analytics queries.)_
- [x] Reduce N+1 and high-memory loops in analytics aggregations _(Removed exercise/machine lookup N+1 in dashboard readiness alerts and `PerformanceNotificationService#readiness_candidates`; consolidated weekly workout/tonnage/consistency loops into grouped weekly SQL buckets.)_
- [x] Introduce caching strategy for expensive aggregates/charts _(Added user-scoped short-TTL caching (`Rails.cache`) for expensive dashboard analytics datasets while keeping active-workout/readiness paths uncached. Added invalidation hooks on workout/workout_exercise/exercise_set commits, scoped key invalidation (only affected analytics keys), and per-request invalidation dedupe to avoid repeated cache deletes during multi-record updates.)_
- [x] Add performance regression checks (baseline timings for key pages) _(Added `performance:benchmark_dashboard` rake task with warmup/measured runs and avg/min/max timings for dashboard and notification hot paths.)_

---

## Phase 16: Notification System

### 16.1 In-App + Push Notifications
- [x] Honor rest-timer notification preferences; legacy advice preferences are no longer exposed or honored
- [x] Implement in-app notification center (recent alerts, read/unread state) _(Dynamic bell dropdown + dashboard panel powered by `notifications_center_controller`, polling JSON feed with mark-read/mark-all-read actions; rest timer expiry now enters the same in-app feed for consistency)_
- [x] Add Web Push subscription + delivery pipeline for PWA users _(Added `PushSubscription` persistence, subscription/unsubscribe endpoints, VAPID-backed `WebPushNotificationService`, and Settings-driven browser subscription flow via `notification_permission_controller`.)_
  - [x] Added `bin/rails web_push:generate_keys` task for OpenSSL 3-compatible VAPID key generation.
- [x] Retire progression/readiness/plateau/streak-risk/volume-drop notifications, including saved alerts and push delivery; retain rest-timer delivery
- [x] Calibrate notification sensitivity (week-to-date volume drop guardrails; machine-scoped fatigue baseline comparisons)
- [ ] Add delivery audit + retry logic for failed notification sends

---

## Phase 17: Program Execution Workflow

### 17.1 Daily Prescription UX
- [x] Build "Today’s Session" view from active program/template
- [x] Show prescribed sets/reps/percentages with quick logging actions
- [x] Track completion status per prescribed set/exercise/session
- [x] Add adherence scoring (planned vs completed volume/sets)
- [x] Add skip/modify flows with reason tracking (equipment busy, fatigue, pain, time)

---

## Phase 18: Backup & Recovery Operations

### 18.1 Operational Data Safety
- [ ] Define scheduled backup policy for DB + Active Storage files
- [ ] Implement backup integrity verification (checksum/restore validation)
- [ ] Add documented restore drill process with recovery time targets
- [ ] Add attachment consistency checks (orphan blobs/records)
- [ ] Add admin-facing backup/restore status dashboard

---

## Phase 19: Database Access Optimization

### 19.1 Query Shape Improvements
- [x] Replace query-per-week dashboard loops with grouped weekly aggregation helpers
- [x] Remove `Exercise` / `Machine` lookup N+1 patterns in readiness pipelines
- [x] Remove unnecessary readiness joins _(Switched readiness combo queries to join only `workout_exercises` and pluck `exercise_id/machine_id` directly.)_
- [x] Batch historical PR/plateau calculations to avoid per-exercise history queries _(Refactored dashboard PR timeline + plateau detector and notification plateau candidates to prefetch/group sets once, eliminating per-exercise history queries.)_
- [x] Review and optimize template-building aggregate queries _(Refactored `WorkoutTemplatesController#create_from_workout` to preload nested associations and compute set targets in memory, removing per-exercise `average/count` queries.)_
- [x] Consolidate week-over-week comparison queries _(Reduced repeated count/sum queries by grouping workouts, sets, and volume once across both weeks and reusing bucketed results.)_
- [x] Batch muscle analytics aggregation _(Replaced per-exercise `exercise_sets.where(...)` loops with single-pass set plucks for 7-day recovery and 30-day balance analytics.)_
- [x] Optimize training density calculation _(Precomputed per-workout volume via grouped query and preloaded gyms, removing per-workout volume query pattern.)_
- [x] Optimize admin registration chart aggregation _(Replaced one query per week with grouped weekly user-registration counts.)_
- [x] Optimize exercise frequency aggregation _(Grouped by `exercise_id` first and resolved names in one lookup instead of grouping directly on joined exercise names.)_
- [x] Optimize notification refresh query shape _(Replaced dual week-volume queries with one grouped lookup and preloaded existing notifications by `dedupe_key` to avoid per-candidate find-or-initialize queries.)_

### 19.2 Indexing & Verification
- [x] Add composite index for user scoped workout date queries (`workouts(user_id, finished_at)`)
- [x] Add supporting admin-metrics indexes (`users.created_at`, `users.updated_at`, `workouts.created_at`) to speed registration/activity/workout trend counters
- [x] Run `EXPLAIN QUERY PLAN` on dashboard and notification hot paths _(Verified weekly counts/volume and readiness/plateau paths use indexed lookups, especially `index_workouts_on_user_id_and_finished_at`; remaining temp B-tree usage is expected for grouped/distinct aggregations.)_
- [x] Add performance notes + benchmark snapshots to docs _(Captured query plans and added repeatable timing baseline task: `bin/rails performance:benchmark_dashboard RUNS=10 WARMUP=2`.)_

### 19.3 Further Optimizations (Next)
- [x] Add instrumentation for dashboard analytics cache hit/miss rates and invalidation counts (user-scoped metrics) _(Dashboard analytics now fetch through `DashboardAnalyticsCache.fetch` with per-user daily counters for `cache_hit`, `cache_miss`, and `invalidation`, plus `ActiveSupport::Notifications` instrumentation for fetch/invalidation events.)_
- [x] Add chart-level cache key versioning so invalidation can target smaller subsets without clearing full analytics bundles _(Dashboard analytics cache keys now include per-user per-chart version tokens; invalidation bumps only affected chart versions instead of broad cache-key deletes.)_
- [ ] Add optional async pre-warm job for expensive analytics datasets after workout completion _(Deferred to later)_
- [ ] Add seeded large-data benchmark profile and track timing trends in CI artifacts _(Deferred to later)_
- [ ] Evaluate pre-aggregated daily/weekly rollups for very large histories (opt-in path once dataset thresholds are exceeded) _(Deferred to later)_

---

## Phase 20: Push Reliability & Operations

### 20.1 Delivery Reliability
- [x] Add push delivery observability (attempt/success/failure counters by error class and endpoint host) _(Added `WebPushNotificationService` metrics counters with host/error-class bucketing and query/reset helpers, covered by service tests.)_
- [x] Add retry pipeline with backoff for transient push delivery failures _(Added transient-only retries in `WebPushNotificationService` with exponential backoff for timeout/network and 429/5xx push service responses; permanent subscription errors still fail fast and prune invalid subscriptions.)_
- [x] Add subscription health indicators (subscribed device count + last successful push timestamp) _(Added `last_successful_push_at` tracking on `PushSubscription`, surfaced via `WebPushNotificationService.subscription_health_for`, and displayed in Settings push section.)_

### 20.2 Runtime Safety
- [ ] Add service worker versioning + cache invalidation rollout checklist
- [ ] Add environment parity smoke check for push (config present, subscribe/unsubscribe, test delivery)
- [ ] Add structured Web Push error logging (user_id, subscription_id, endpoint host, sanitized backtrace)

---

## Phase 21: Gym User Experience

### 21.1 In-Gym Flow Optimization
- [x] **NEXT: Default new equipment unit to the user's preferred unit** _(Implemented defaulting in machine creation flows: new forms preselect `Current.user.preferred_unit`, create action persists that default when `display_unit` is blank, and regression tests cover both default and explicit override.)_
- [x] **Unit consistency audit fix** _(Machine-linked set-entry UI now uses machine input unit for labels/placeholder/calculator params and converts stored kg values back to machine display units in add/edit forms; non-machine entries continue to use user preferred unit.)_
- [ ] Add backup exercise autosuggest with available-equipment filtering when stations are occupied
- [x] Add offline confidence mode showing queued action count and sync status at a glance _(Added global offline confidence widget with online/offline/syncing/error state, queued action count, last synced timestamp, and manual retry action wired to `offline_controller` queue sync.)_
- [x] Add locker-room quick log flow (voice/one-thumb fast entry between stations) _(Added Quick Log mode toggle on active workouts and simplified one-thumb set form layout with larger inputs and single-tap “Log Set” submission.)_
- [x] Add personal equipment setup memory surfaced by gym + machine (seat/pin/handle defaults) _(Added `seat_setting`/`pin_setting`/`handle_setting` on machines, with summary display on machine cards and active workout exercise cards.)_
- [x] Add plate-load sanity checks for impossible combinations by selected bar/machine _(Plate calculator now surfaces warnings for below-bar targets, impractical plate counts per side, and targets the standard symmetric plate combinations cannot match.)_

---

## Notes for Future Development

- Barcode scanning for gym machines?
- Integration with fitness trackers / Apple Health?
- Heart rate zone tracking for conditioning work?
- Video form check with rep counter (ML)?
- Push notification foundation is now in place (subscription storage + VAPID delivery). Remaining work is delivery auditing/retry policy and expanding trigger coverage.
