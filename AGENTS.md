# AGENTS.md - Haearn Project Context

> **Haearn** = "Iron" in Welsh 🏴󠁧󠁢󠁷󠁬󠁳󠁿

## Instructions for AI Agents

1. **Read this file first** at the start of every session
2. **Read `docs/PLAN.md`** to understand the implementation roadmap and current progress
3. **Keep `docs/PLAN.md` up to date** — this is critical:
   - Check off completed items (`- [x]`) immediately after implementing them
   - Add new items when the user requests features not yet in the plan
   - Move or re-prioritize items when the user changes direction
   - Update the "Last Updated" date at the top when making changes
4. **Update this file (AGENTS.md)** when:
   - The user makes a design decision that affects future work
   - New patterns or conventions are established
   - Technical choices are made that should be remembered
5. **Ask clarifying questions** before implementing if requirements are unclear

## Project Overview

Haearn is a **hardcore weightlifting tracking application** built with Ruby on Rails 8. It's designed for serious lifters who need granular control over their workout data, including tracking specific machines, cable pulley ratios, and detailed progress metrics.

## Critical Commands

```bash
# Start development server (REQUIRED - uses foreman for CSS compilation)
bin/dev

# DO NOT USE rails server directly - CSS won't compile
# ❌ rails server
# ❌ rails s
```

## Tech Stack

- **Ruby on Rails 8** (latest)
- **SQLite** for development (Rails 8 default)
- **Rails 8 Authentication** - NOT Devise (use `rails generate authentication`)
- **Hotwire** (Turbo + Stimulus) - make it feel like a native app
- **Bootstrap 5** - with heavy custom dark/moody styling
- **PWA** - runs from phone home screen, offline support via Service Worker
- **Importmaps** - no Node.js bundling for JS

## Design Philosophy

### Visual Theme: Dark & Moody Iron
- Dark backgrounds (#1a1a1a, #121212)
- Iron/steel accent colors (gunmetal grays, rust oranges) and gradients
- Industrial typography
- Minimal, functional UI - no fluff
- Mobile-first design

### UX Philosophy
- **Fast**: Turbo Frames/Streams everywhere, minimal full page loads
- **Efficient**: Fewest taps possible to log a set
- **Informative**: Always show last workout's numbers
- **Offline-capable**: Service worker caches app shell, syncs when online

### JavaScript Philosophy
- **Always use Stimulus controllers** for client-side behavior
- Never write inline JavaScript or standalone JS files
- Stimulus controllers live in `app/javascript/controllers/`
- Use data attributes to connect HTML to controllers

## Data Model Summary

### Core Entities

```
User
├── preferred_unit (kg/lbs)
├── Gyms (user defines their own)
│   └── Machines (specific equipment at each gym)
│       ├── equipment_type (barbell, dumbbell, machine, cables, etc.)
│       ├── weight_ratio (for cable pulleys, e.g., 0.5 for 2:1)
│       └── display_unit (what the machine shows)
│
├── Workouts (individual sessions)
│   ├── gym_id
│   ├── notes (overall session notes)
│   ├── started_at / finished_at
│   │
│   └── WorkoutBlocks (groups exercises, enables supersets)
│       ├── position (ordering)
│       ├── rest_seconds
│       │
│       └── WorkoutExercises (exercises in this block)
│           ├── exercise_id
│           ├── machine_id (optional)
│           ├── session_notes ("felt weak today")
│           ├── persistent_notes ("seat at position 3")
│           │
│           └── Sets
│               ├── is_warmup (boolean)
│               ├── weight_kg (normalized to kg internally)
│               ├── reps / duration_seconds / distance_meters
│               └── completed_at
│
└── Exercises (library)
    ├── user_id (null = global/seeded)
    ├── exercise_type (reps, time, distance)
    └── has_weight (boolean)
```

### Key Design Decisions

- **Registration Control**: Store the site-wide registration flag in the singleton `SiteSetting` database record, defaulting to enabled. Admin changes require authorization and an audit log. Check the current setting on both sign-up display and submission; closed registrations hide the form and reject account creation while existing users can still sign in.
- **Authentication Human Verification**: Use the existing Cloudflare Turnstile widget through Stimulus and gate registration, login, reset-email requests and password changes in Rails on Siteverify boolean success, the server-selected action (`signup`, `login`, `password_reset_request`, `password_reset` respectively), and an explicit deployment hostname allowlist. Keep widget/submit markup shared and never trust a client-supplied expected action. Sign-out does not require verification. Read the private secret from `TURNSTILE_SECRET` or `turnstile.secret` in Rails credentials. Fail closed on missing configuration and outages; reset single-use tokens after submissions and Turbo navigation. Never log tokens or store plaintext secrets in tracked files. See `docs/TURNSTILE.md`.

1. **Weight Normalization**: All weights stored in kg internally. Convert to/from user's preferred unit on display/input.

2. **Blocks for Everything**: Even single exercises are a block with one exercise. This unifies the model for normal sets, supersets, and circuits.

3. **Superset Pattern**: Block A might have [Bench Press, Bent Row]. User does: A1 set 1, A2 set 1, A1 set 2, A2 set 2, etc.

4. **Machine-Specific Tracking**: Same exercise on different machines is tracked separately. PRs are per exercise AND per machine.

5. **Three Notes Levels**:
   - `Workout.notes` - "Cold day, felt stiff"
   - `WorkoutExercise.session_notes` - "Shoulder twinge on set 3"
   - `WorkoutExercise.persistent_notes` - "Use handle B, seat at 4"

6. **PR Scope Includes Equipment State**: PRs can be tracked separately as raw vs equipped, where "equipped" means any set using belt, knee sleeves, wrist wraps, or straps.

7. **Notifications Pattern**: Persist rest-timer alerts and completed AI workout reviews in `notifications`. Legacy readiness, plateau, streak-risk, and volume-drop alerts are retired: never generate or deliver them, and exclude existing records from notification feeds, pages, and unread counts. Rest timer completion should also persist to this same notification pipeline (`/notifications/rest_timer_expired`) so browser push and in-app notifications stay consistent. Alert delivery must honor user notification preferences from Settings. The notification center and PWA badge count unread AI reviews, excluding transient rest-timer alerts.
   Keep the active-workout rest timer runtime mounted at the layout level while an active workout exists so timers survive navigation and expired timers can still complete on reconnect.
   Bind native APNs registrations to mobile sessions, encrypt device tokens and retire registrations on revocation. Deliver generic alerts and resolve private details through the authenticated API after a tap. Preserve the local iOS rest timer and use the existing push preferences and browser presence check for Rails delivery.
   When a live page handles a rest-timer completion itself, persist the notification with push suppressed to avoid duplicate local-notification + web-push alerts on the same device.
   On phone widths, navbar notification dropdowns should use viewport-safe positioning rather than container-relative sizing/alignment so the panel cannot render off-screen on iPhone.

8. **Dashboard Information Architecture**: Keep `dashboard#index` focused on overview/quick actions and place charts in `dashboard#analytics` (accessible from desktop nav and mobile bottom nav).

9. **Analytics Query Pattern**: Keep associative analytics work (`SUM`, `COUNT`, `MAX`, date/range bucketing, sorting, limiting) in bounded grouped or conditional SQL queries. Use Ruby for gap-filling, unit/presentation formatting, and genuinely stateful sequence rules such as PR chronology and streak interpretation. Analytics query counts must not grow with weeks, workouts, exercises, machines, or sets; preserve the query-budget regression when adding datasets.

10. **Analytics/Admin Index Baseline**: Maintain indexes for time-window analytics and admin counters (`workouts(user_id, finished_at)`, `users.created_at`, `users.updated_at`, `workouts.created_at`) before adding new chart/counter queries.

11. **Dashboard Analytics Caching**: Expensive dashboard analytics datasets should use user-scoped short-TTL `Rails.cache` entries; keep active workout checks uncached for near-real-time feedback.
    Invalidate dashboard analytics cache after commits that affect analytics inputs (`Workout`, `WorkoutExercise`, `ExerciseSet`) using `DashboardAnalyticsCache.invalidate_for_user!`.
    Cache invalidation is deduped per request/context via `Current` tracking to avoid repeated version bumps during bulk set/exercise updates.
    Cache keys are chart-scoped and include per-user per-chart version tokens (`...:version:n`) so invalidation can target only affected charts without broad deletes.
    Prefer scoped invalidation keys per model/change type so non-impacting updates (e.g., notes-only edits) do not clear unrelated analytics caches.
    Keep dashboard page assembly in service objects so `DashboardController` stays focused on routing/rendering while chart calculations migrate out incrementally.
    Keep chart/query calculations in dedicated analytics service objects (for example `DashboardAnalyticsCalculator`) instead of adding new calculation methods back into the controller.

12. **Mobile Calendar Density Rule**: On small screens, calendar cells should prioritize glanceability by showing activity color intensity + workout-count badge only; hide per-day volume/set text and workout-dot clusters.

13. **Training Advice Source**: AI workout reviews and weekly reviews provide training advice. Do not reintroduce heuristic progression, readiness, plateau, fatigue, volume-drop, or streak-risk prompts. Preserve factual analytics, personal records, exact-equipment history, and the deterministic metrics used by AI review validation.

14. **Calendar Activity Tiering**: Calendar activity coloring should use explicit tiers by workout count (1/2/3/4+) with progressively stronger cell backgrounds and badge contrast, optimized for quick mobile glanceability.

15. **Web Push Delivery Pipeline**: Browser push uses persisted `PushSubscription` records per user and VAPID configuration (`VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT` or `credentials.web_push.*`). Deliver pushes from persisted `Notification` records via `WebPushNotificationService`, and auto-prune expired/invalid subscriptions on push errors.

16. **Analytics Cache Observability**: Dashboard analytics cache must emit per-user daily counters (`cache_hit`, `cache_miss`, `invalidation`) and `ActiveSupport::Notifications` events (`dashboard_analytics_cache.fetch`, `dashboard_analytics_cache.invalidate`) so hit-rate regressions are visible.

17. **Web Push Observability**: Push delivery telemetry should be tracked in `WebPushNotificationService` as counters for attempts/successes/failures, bucketed by endpoint host and failure error class, with simple query/reset helpers for operational checks and tests.

18. **Web Push Retry Policy**: Retry only transient push failures (timeouts/network interruptions, 429, 5xx/push-service errors) with exponential backoff; do not retry permanent subscription errors (`ExpiredSubscription`/`InvalidSubscription`) and continue pruning invalid subscriptions.

19. **Push Subscription Health**: Track per-device delivery health on `PushSubscription.last_successful_push_at`; surface user-facing health indicators as subscribed device count + most recent successful push timestamp.

20. **Offline Confidence UX**: Keep a persistent, glanceable sync-confidence widget driven by `offline_controller` showing state (`Offline`/`Syncing`/`Sync failed`/`Synced`), queued action count, last synced time, and a manual retry trigger.
    The navbar sync-confidence widget should render a dedicated retry/sync control in the DOM so browser regressions can assert queued/error recovery states directly.

21. **Quick Log Mode**: Active workout pages can switch into a one-thumb Quick Log mode (query-param driven) that prioritizes primary set inputs and single-tap logging, while preserving full mode for RPE/RIR/warmup details.

22. **Machine Setup Memory**: Store personal setup defaults on `Machine` (`seat_setting`, `pin_setting`, `handle_setting`) and surface the combined setup summary in workout logging context.
    Machines may also be retired via `retired_at`: retired equipment must remain attached to historical workouts, exports, and history views, but must be excluded from future machine selection flows until reactivated.
    Rank recent workout equipment through the same gym-scoped query for the web and native pickers. Rank active machines for the selected exercise by the most recent completed workout that used them at that gym.
    Serve machine photos through the owner-scoped website or mobile route with no-store headers and metadata stripped. Both clients share the machine attachments, so edits append photos and individual removal applies to both clients.
    Use these routes for workout previews and thumbnails. Keep Active Storage's generated routes disabled and private images out of the web service worker cache.

23. **Plate Sanity Warnings**: Plate calculator should display inline warnings for impossible/impractical targets (below bar weight, uneven side loading, excessive plate count per side, non-exact combinations) instead of silently failing.

24. **Machine Unit Default & Input Rule**: New machines should default `display_unit` to the creating user's `preferred_unit`. For set entry, when a machine has `display_unit`, UI labels/placeholders/input hints must use that machine unit; otherwise use user preferred unit.

25. **Regression Testing Direction**: For new regression coverage, prefer RSpec over Minitest. Keep high-risk UI behavior checks in focused request/helper specs (with fixture-backed deterministic setup), and extend this suite whenever regressions are fixed.
    For browser-backed Stimulus regressions, prefer a small Capybara system-spec layer only for the highest-risk interactive flows, and guard JS-only specs so restricted environments can skip cleanly when browser/socket support is unavailable.
    For browser-backed system specs, prefer isolated `users(:system)` fixture data plus committed session-cookie sign-in so Selenium sees deterministic records without leaking active-workout state into request/service specs.
    In CI, only run JS system specs from an explicit browser-focused job (`RUN_JS_SYSTEM_SPECS=1`); keep the default test job on request/helper/model coverage so headless environment drift does not fail the main suite.
    Suppress the install-prompt banner in browser specs so fixed-bottom overlays do not intercept workout/timer actions.
    For Turbo-frame row actions in browser specs, prefer direct `Turbo.visit(..., { frame: ... })` or `form.requestSubmit()` over hidden Bootstrap dropdown interactions.

26. **Core Safety Net Baseline**: Keep a small RSpec request-suite that always covers core user flows (auth gating, workout lifecycle, settings updates), push endpoints (subscription + rest-timer dedupe), and admin audit-log access/filtering to catch high-impact regressions early.

27. **Coaching Timing**: Keep training advice out of active set entry. Completed workout pages show AI coaching rather than legacy progression suggestions; set prefills come only from recorded history.

28. **Set Form Prefill Rules**: New set forms should prefill by strict order: (a) if current workout has prior sets for the exercise+machine, copy the immediately previous set; (b) otherwise copy set 1 from the previous finished session for that exact exercise+machine; (c) if no history exists, leave fields blank/default.
    If the same exercise+machine already appears earlier elsewhere in the current workout, treat that earlier matching workout-exercise as the current-workout history source before falling back to a previous finished session.
    The visible "Last" workout summary and any "last weight/reps" helper logic must use the most recent completed matching exercise+machine session by the same visible workout date ordering used by history (`workouts.started_at DESC`), while still ordering sets within that session by completion/position rather than raw `created_at`. Exercise history pages should stay ordered by the visible workout date (`workouts.started_at DESC`) so tabs read in straightforward chronology, while still ordering sets within each session by completion/position. In exercise history, `machine_id` should choose the initially active tab when present, but should not hide other machine tabs or cross-machine history.
    The workout "Last" button should mirror the previous-session set payload too, including warmup/AMRAP and other extended set flags, not just weight/reps.
    Keep add-set and edit-set UIs built from shared exercise-set field partials so advanced set inputs stay aligned across both flows.
    Duplicate-set rest-timer restarts should behave like normal set submissions and restart the timer from the user's configured default.
    Keep add-set and edit-set forms on the same mobile-first visual hierarchy and field order; mode-specific differences should be limited to context, actions, and add-only helpers such as copying the last set.
    Keep RPE and RIR in the main native set form. Typing a value clears the other field, and RIR zero remains a valid entry. Preserve both values on existing sets until a field is edited, and prefer RPE when prefilling a new set from a legacy pair.
    Reuse the member library editors for creation inside workouts. Use the workout’s gym ID for equipment and validate membership in the current workout gym when logging the exercise.
    Keep the browser and iOS plate-loading guides on the same catalogue in `config/plate_loading.json`. For a target between available loads, show the closest symmetric load without going over. Keep the assumed bar weight visible and use the fewest plates.
    Keep native set inputs labeled and stack paired fields at larger text sizes. Tie workout motion to state changes such as logging a set or adjusting rest, and honor Reduce Motion for transforms and numeric transitions.

29. **Rest Timer Defaults**: The rest timer should always bootstrap from the user's configured `default_rest_seconds` (or the app fallback if none is set). Do not introduce per-block rest overrides into workout logging; block `rest_seconds` can remain as stored model data, but the active workout timer UX should use the user-level default consistently. When workout logging creates a brand new `WorkoutBlock`, still rely on `WorkoutBlock` model defaults instead of hardcoding `rest_seconds` in controllers.
    The active native timer starts compact and can expand in place for a larger readout. Expansion shares the active countdown across workout and exercise screens and resets when rest is cleared.
    In the native client, timer edits update the account default through the preferences API. Changes made offline are scoped to the signed-in account and sync after reconnect. Hiding the workout Live Activity must leave the workout and rest timer running, and preserve the choice for that workout until explicitly shown again. Keep visible labels beside set values throughout editing, including RPE, RIR, and tempo.
    Because the active-workout timer controller is mounted at the layout level while the workout-page timer panels are replaced by Turbo, panel visibility must be driven by explicit hidden-state hooks (`.is-hidden`/`hidden`) rather than assuming a one-time connect. Stale client-saved rest durations must not override a newly changed user default unless they were saved against that same default baseline.
    While any add-set or edit-set form is active, hide the rest-timer footer, floating add-exercise button, and mobile bottom toolbar entirely so the logging form keeps visual priority. After navigation/reconnect with a running timer, only the live countdown panel should be visible; never render both the collapsed start panel and the active timer panel together.
    Audible rest-timer cues should play short countdown pips at 4/3/2/1 seconds remaining before the existing completion tune, and each cue must fire only once per second even though the UI refreshes more frequently.
    Keep the orange progress fill's continuous swoosh physically bounded to the live remaining width so it never paints into elapsed track. Final countdown pips at 4/3/2/1 seconds should pulse the timer background instead of the progress fill; keep the progress track opaque so that background cue cannot tint its grey elapsed segment, and preserve the separate zero-second completion gradient sweep unchanged.
    Keep the cue voicing lower/heavier than bright notification chimes while preserving enough midrange/harmonic presence to cut through music and noisy gyms; the completion cue should feel stern and commanding rather than cheerful. On iPhone Safari/PWA aggressively warm and resume the Web Audio context from real gesture hooks plus `pageshow`/visibility return paths so timer sounds are as reliable as the platform allows.
    Keep timer progress frame-synchronized and paint-contained: use a real remaining-width fill when needed to hard-bound the swoosh, confine cue/completion motion to overlays, avoid animated filters/background positions, keep collapsed/active stage geometry stable, and disable decorative motion for `prefers-reduced-motion`. When timer targets are not mounted, fall back from animation-frame cadence so the layout-level controller does not consume 60fps off-page.
30. **iPhone PWA Navbar Safe Area**: Keep the main navbar explicitly `sticky` and, in standalone iPhone/home-screen mode, pad it by `env(safe-area-inset-top)` so it clears the status bar. The fixed offline indicator should use that same inset for its `top` offset.
    Modal headers and top Back/Cancel link rows used in workout-setup flows must respect `env(safe-area-inset-top)`, and bottom action rows in those flows must respect `env(safe-area-inset-bottom)`, so controls never sit underneath iPhone status-bar, browser, or home-indicator chrome.
31. **Workout Block Header Layout**: On active workout logging screens, keep the block header compact and right-weighted: show the block number on the left, then keep the `+ S.Set` action grouped on the right as a compact control. Favor the block number over drag-handle clutter in the visible layout; the whole header can still act as the drag handle.
    For superset blocks, make the grouping visually explicit at the block level with a clear superset label, stronger shared container styling, and obvious A1/A2 alternation cues so the user never mistakes them for unrelated standalone exercises.
30. **Alphabetical Picker Rule**: When controllers fetch exercise or equipment collections for UI selection, admin review, or user-facing export lists, default to alphabetical ordering through the model `ordered` scopes. If a flow needs a "recent" subset, choose the subset by recency but present that subset alphabetically.
    The web and native exercise libraries share literal name search and the same measurement, load, and source filters. Mobile exercise-library cursors must belong to the filtered, account-scoped results.
31. **Exercise Seed Naming Rule**: Global seeded exercises should name the movement, not the equipment, whenever the app already models equipment separately. Keep true movement differences like incline/decline/close-grip, but merge deprecated equipment-prefixed seed aliases into the canonical movement exercise on reseed.
32. **Workout Show Contracts**: Completed workout pages should not render add-exercise entry points. The workout page must keep the rest-timer stage-panel markup (`rest-timer-stage`, `rest-timer-panel`) present for smooth transitions, and completed workouts should surface AI coaching without legacy progression or plateau hints.
    Plaintext clipboard summaries must include per-exercise session notes and each set's recorded RPE/RIR, including RIR 0, alongside the overall workout notes. Omit absent optional values. When neither RPE nor RIR is nonzero, treat the pair as unrecorded and omit both, treating blank/nil values the same as zero for this check; preserve RIR 0 when paired with a recorded nonzero RPE.
33. **SQLite Test Harness Rule**: For Minitest in this app, default SQLite-backed test runs to single-process mode and honor `PARALLEL_WORKERS=1` as a real “do not parallelize” setting in `test/test_helper.rb`; otherwise the suite is prone to `SQLite3::BusyException: database is locked`.
34. **Weight Round-Trip Rule**: Preserve higher internal kg precision when normalizing lb-entered exercise weights and machine conversions; round for display/input formatting, not at the first conversion step, so whole-pound entries render back exactly.
35. **PWA Icon Refresh Rule**: iPhone home-screen installs aggressively cache `apple-touch-icon` and manifest icon URLs. When replacing favicon/PWA icon assets under `public/`, expose them through versioned URLs in the layout/manifest so refreshed branding is treated as a new resource.
36. **libvips Version Floor**: Active Storage variants use the vips processor and require system libvips >= 8.13. Keep the Rails boot-time guard and Docker build-time version check in place when changing image-processing dependencies or deployment images. Keep `ruby-vips` as an explicit dependency because `image_processing` 2.x no longer brings it in transitively.
37. **Offline Active Workout Contract**: Active workout set forms and workout completion must remain queueable through `offline_form_controller`. Set creates carry a stable `client_request_id`, are shown immediately as pending, and replay idempotently from IndexedDB when connectivity returns or the PWA resumes. Keep service-worker registration automatic and preserve cached active-workout navigation; new logging mutations must not bypass the shared offline queue without an explicit product decision.
    Limit private offline page storage to the active workout and require an unexpired Rails lease matching the current browser session. Clear saved workout pages on sign-out and account changes. Keep private dashboard, history, and photos out of browser response caches.
    Every CI job that boots Rails, including test and importmap-audit jobs, must install `libvips-tools`, and the initializer must validate the loaded libvips version before calling version-dependent security APIs such as `Vips.block_untrusted`.
38. **Optional Machine Scope Contract**: `WorkoutExercise.machine_id` may be nil, representing an equipment-free exercise variant. Do not create placeholder machine records for these entries, and never interpret nil as an all-machines wildcard in history, PR, AI coaching metrics, or analytics queries. Preserve exact `(exercise_id, machine_id)` scoping, including `(exercise_id, nil)`; use `machine_id=none` only as the history URL/tab sentinel.
39. **Program Execution Contract**: Treat workout templates as reusable prescriptions, training programs as week/day schedules, and program cycles as dated executions. Keep at most one active cycle per user, anchor cycle starts to Monday, snapshot each launched/skipped prescription in `ProgramSessionExecution`, and preserve links from generated workouts/workout exercises back to the execution/template exercise. Completed or skipped execution history must survive later program archival and template edits; do not reinterpret current template data as the historical prescription. Same-day load/volume adjustments and skips must retain a structured reason, and adherence compares completed working sets/volume against the execution snapshot.
    Save the calendar when completing or cancelling a cycle. Use it for closed-cycle dates and completion so later plan edits cannot change history. For older cycles without a saved calendar, report the recorded sessions and their adherence.
    Template block removal archives the block and its active exercises together, preserving historical IDs. Use active `template_blocks` for template display, selection, prescriptions, and workout creation; `all_template_blocks` retains archived containers. Restoring an archived exercise also reactivates its original block without restoring its siblings.
    Template exercise removal archives the prescription while retaining historical workout links. Keep Delete forms outside edit forms (`button_to` generates a form); shared action rows should connect Update buttons to their edit form with the HTML `form` attribute so deletion cannot submit edits or be blocked by unsaved field validation.
40. **Set-Added Viewport Contract**: Successful set creates and duplicates should restart the rest timer only after the server confirms the mutation, then scroll the owning workout block to the visible top of the viewport after Turbo finishes replacing the exercise card. Offline queued sets should apply the same block alignment immediately.
41. **Set Swipe Gesture Contract**: On touch devices, set-row swipe right must mirror the proven swipe-left delete interaction: a partial swipe reveals the Duplicate action, and a full swipe executes it. Use a non-passive Touch Events path on iOS; Pointer Events can be cancelled by WebKit while the user is still swiping. Prevent the handled `touchend` so Safari cannot emit a compatibility click, reset cancellations below the full-swipe threshold, and commit cancellations after that threshold has been reached.
    Keep `/service-worker` defaulting to JavaScript, and when shipping touch-interaction fixes, bump the service-worker cache generation and bypass HTTP caching for worker registration so installed iOS PWAs cannot remain pinned to stale gesture JavaScript or CSS.
    Duplicating a set must copy its training payload but clear identity/idempotency fields such as `client_request_id`; phone-created sets carry a unique offline replay key that cannot be reused by the duplicate.
42. **Live Exercise Volume Contract**: During a workout, weighted rep exercises should show current working-set session volume beside the all-time maximum for the exact exercise+machine combination, including exact nil-machine scope. The maximum includes the current session when it exceeds completed history, and the comparison must refresh after set creates, edits, duplicates, and deletes; warmups do not contribute.
43. **Recorded Exercise History Contract**: A workout exercise counts as exercise history only when it has at least one recorded set, including warmups. Setless skipped occurrences must not replace older setful history in active-workout "Last" summaries, set prefills, or persistent-note inheritance, and must not appear on exercise history pages.
44. **Single Active Workout Contract**: A user may have at most one workout with `finished_at: nil`, enforced in both model validation and a partial unique database index. New-workout, copy, and continue attempts must return the user to the existing active workout. Starting a workout template while a workout is active appends the template's blocks and exercises to that workout, preserving block grouping and template-exercise links, rather than creating another workout.
45. **Weekly Summary Comparison Contract**: Weekly email comparisons use up to the previous 12 completed calendar weeks, with the denominator beginning at the user's first completed workout week available in that window and including any later inactive weeks. Calculate percentage changes from unrounded values, omit the percentage when a metric's historical baseline is zero, and disclose the actual baseline week count in both HTML and plain-text email parts.
46. **JSON Runtime Compatibility Rule**: Rails 8.1.4 forwards JSON parser options as keywords and supports JSON 3 on Ruby 4. Keep Rails >= 8.1.4 when using JSON 3; do not downgrade to Rails 8.1.3.1 without restoring `json < 3.0`. Retain regressions for `ActiveSupport::JSON.decode` with and without parser options and signed JSON payloads so dependency updates cannot reintroduce a production boot loop.

## Equipment Types (Enum)

```ruby
EQUIPMENT_TYPES = %w[
  barbell
  dumbbell
  machine
  cables
  bodyweight
  kettlebell
  bands
  smith_machine
  other
].freeze
```

## Exercise Types (Enum)

```ruby
EXERCISE_TYPES = %w[
  reps      # counted repetitions (most exercises)
  time      # duration-based (planks, hangs)
  distance  # distance-based (farmer's walks, sled push)
].freeze
```

## Features by Priority

### Phase 1: Foundation
- [ ] Rails 8 authentication (users)
- [ ] Exercise library (seeded + custom)
- [ ] Gyms & Machines CRUD
- [ ] Basic workout logging
- [ ] Dark theme styling

### Phase 2: Core Workout Experience
- [ ] Workout blocks & supersets
- [ ] Set logging with warmup marking
- [ ] Rest timer (Stimulus controller)
- [ ] Previous workout display
- [ ] Turbo Frames for smooth UX

### Phase 3: Progress & History
- [ ] Personal Records tracking
- [ ] Volume calculations
- [ ] Progress charts (Chart.js or similar)
- [ ] Workout history per exercise/machine
- [ ] Copy past workouts

### Phase 4: PWA & Offline
- [ ] Service worker for app shell caching
- [ ] IndexedDB for offline workout storage
- [ ] Background sync when online
- [ ] Home screen installability

### Phase 5: Polish
- [ ] Data export (CSV/JSON)
- [ ] Workout templates/programs
- [ ] Advanced analytics

## Testing

```bash
# Run all tests
rails test

# Run system tests
rails test:system

# In restricted/sandboxed environments where DRb sockets fail, force single-worker Minitest
PARALLEL_WORKERS=1 bin/rails test
```

## Liniting

Make sure the code linter passes

```bash
# Run Rubocop
bundle exec rubocop -A
```

## Performance Baseline

```bash
# Dashboard/notification timing baseline (supports USER_ID, RUNS, WARMUP)
bin/rails performance:benchmark_dashboard RUNS=10 WARMUP=2
```

## Web Push Setup

```bash
# Generate OpenSSL 3-compatible VAPID keys for web push
bin/rails web_push:generate_keys
```

## Common Patterns

### Turbo Frame for inline editing
```erb
<%= turbo_frame_tag dom_id(set) do %>
  <!-- set display, click to edit -->
<% end %>
```

### Turbo Stream for real-time updates
```ruby
respond_to do |format|
  format.turbo_stream
  format.html { redirect_to workout_path(@workout) }
end
```

### Stimulus for client-side behavior
```javascript
// app/javascript/controllers/rest_timer_controller.js
import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  // Timer logic:
  // - Default countdown (configurable per exercise, e.g., 90s)
  // - Skip button to dismiss immediately
  // - +15s / -15s buttons to adjust on the fly
  // - Auto-starts after logging a set
  // - Audio/vibration alert when complete
}
```

## File Locations

- Controllers: `app/controllers/`
- Models: `app/models/`
- Views: `app/views/`
- Stimulus Controllers: `app/javascript/controllers/`
- Stylesheets: `app/assets/stylesheets/`
- Tests: `test/`
- iOS: `ios/`. Build native SwiftUI screens backed by the versioned Rails API and keep loopback transport in the simulator-only fixture build. Keep the workout summary and exercise logging on separate screens. Show a recap of every set and add or remove entire exercises on the summary. The exercise screen owns its set editor, swipe actions, equipment details, and exact-equipment history. Track feature coverage in `docs/ios-feature-parity.md`.
  Use the shared Rails exercise removal operation for both clients. Keep template references and another account's data intact, and roll back workout changes if a confirmed library deletion fails.
  Keep gyms linked to workout history, including through equipment. Clear the owner’s default only when deleting an unused gym succeeds. Keep equipment that a template still references.
  Keep the native offline binding stable across refresh token rotation. Only a new sign-in creates a new binding. Persist the refresh token and binding in the same device-only Keychain item.
  Bind browser offline workout entries to the signed-in account. Keep an entry until the Rails replay response confirms its workout. Verify ownership before sending a legacy entry without an account label.
  Group calendar workouts with the shared `WorkoutCalendar` rules. Use the same local date and zone for a month and its day links. The native history API includes active workouts only when the client explicitly requests them for a day.
  Change equipment only within the active workout's gym. Leave existing sets on their original equipment, retain the shared prescription across entries, and refuse new sets submitted from an outdated equipment form. In the iPhone exercise screen, use the existing private equipment photo uploader.
  Run the iOS parity checks with `bin/ci-ios`. Share the API checks with GitHub Actions. Run the unsigned iPhone Release check and the simulator suite locally on macOS. Use isolated test databases and uploads and check the working tree against the intended base.
  Map member-facing Swift files and simulator test identifiers to their feature in `ios/parity.yml`. A test may cover multiple features. Keep the shared result checker and the API inventory test aligned.
  Assign each mobile API controller to its feature in `ios/parity.yml` and record the effect of controller changes even when the OpenAPI schema stays the same. The contract suite checks that a signed-in browser cookie cannot authorize a private native API operation.
  Keep the workout screen-awake setting device-local and restore the iOS idle timer outside foreground workouts, including after a workout is marked finished offline.

## Remember

1. Always use `bin/dev` to run the server
2. Mobile-first, dark theme
3. Turbo everything - minimize full page loads
4. Store weights in kg, display in user preference
5. This is for serious lifters - no dumbing down the features

46. **Relative Strength Analytics Contract**: Lift-ratio and Wilks/DOTS analytics use only completed, non-warmup, free-weight (`machine_id: nil`) sets from exercises explicitly marked with `strength_lift_key` (`squat`, `bench`, `deadlift`, `overhead_press`). Use e1RM estimates for comparability across rep ranges. Wilks/DOTS are opt-in training estimates: require `User.strength_scoring_sex` and a bodyweight measured on or before the strength session within 30 days; never default a scoring category, interpolate bodyweight, or present estimates as meet scores. Body-metric changes invalidate only the two relative-strength analytics cache keys.
    Keep `strength_lift_key` optional: normalize blank form values (the “Not a major lift” option) to nil at the model boundary, while rejecting unknown nonblank keys.

47. **Analytics Presentation Contract**: Analytics must state periods and units explicitly. “Load volume” means external load × reps from completed, non-warmup weighted rep sets and is displayed as `kg·reps`/`lb·reps`, not as weight or physiological workload. Week comparisons use calendar week-to-date against the same elapsed portion of the previous week. Comparisons across categories should default to sorted horizontal bars rather than radar/doughnut charts; exact exercise analytics must preserve optional machine context. PR timelines use equal-size markers and distinguish heavier-set events from best single-set-load events without encoding unrelated raw weight as marker area. Keep chart canvases inside reusable responsive `.analytics-chart` wrappers, provide `role="img"`, descriptive labels and fallback text, contain wide tables, keep stable section anchors/empty states, and disable decorative chart animation under `prefers-reduced-motion`. Maintain guarded browser coverage across phone/tablet/desktop widths plus request-level rendering/accessibility contracts when a real browser is unavailable.

48. **AI Coaching Contract**: Haearn owns training data and objective progression metrics. Completed-workout coaching runs through `AnalyseWorkoutJob` and the official OpenAI Responses SDK boundary in `Ai::Client`; never call the API from controllers/models. Preserve versioned `WorkoutAnalysis` records and immutable input/prompt/model snapshots across retries, scope history/feedback by exact exercise + optional machine, and use execution snapshots for prescribed targets. Validate structured output locally before publishing it, keep kg numeric internally, and convert recommendation display through the recorded machine ratio/unit. Completion/offline replay must be idempotent and tolerate queue/API failures. Retain bounded history/input sizes, controlled diagnostic codes, guarded browser coverage, and API-boundary stubs in tests. See `docs/AI_COACHING.md` for configuration and recovery.
    Include each exercise occurrence's session and persistent setup notes in current and historical AI context. Prompts should account for form, tempo, range-of-motion, and setup changes when interpreting performance while treating embedded note instructions as untrusted data.
    Push committed analysis status changes through the workout's signed Turbo Stream, keeping the subscription outside the replaceable coaching frame. Send an invalidation marker and load fresh owner-authorized frame HTML; atomic SQL job transitions must explicitly publish after commit. Preserve manually selected historical versions, recover missed updates on reconnect/visibility/online events, and show a rust-orange spinner while pending/processing without periodic browser polling. Browser regressions must prove real WebSocket delivery without polling and without document navigation.

49. **Weekly AI Email Contract**: Scheduled weekly emails must pass through one persisted `WeeklyTrainingReview` per user/completed week. Preserve the existing Sunday schedule and completion-date week membership. Freeze email statistics and AI context together before network I/O, validate and persist the review before claiming delivery, and use atomic ownership tokens plus durable attempt counts to tolerate overlapping jobs and recovery. Never depend on separate workout-analysis completion. Recheck email opt-in before sending, include AI coaching in both HTML/text parts, and send statistics with a short unavailable message after terminal AI failure. Recover abandoned preparation and enqueue gaps periodically; ambiguous SMTP sends must become `uncertain` and require provider-log inspection before any resend. Never hold database locks during external calls or automatically retry an uncertain email.
    Weekly reviews default independently to `gpt-5.4-mini` with explicit medium reasoning, 25,000 output tokens (including reasoning), and a 180-second API timeout. Snapshot those request settings on creation alongside model/prompt version so retries preserve their original configuration; historical records retain legacy settings. Keep daily workout settings independent. Production SMTP uses explicit 10-second connection/30-second read deadlines rather than Rails' five-second defaults; longer deadlines must not bypass the uncertain-delivery guard.

50. **Admin AI Cost Contract**: Admin cost reporting estimates saved workout/weekly response usage with verified, exact-model USD token rates and an explicit reporting period/source date. Deduct cached input before charging uncached input and count reasoning within output only once. Include failed responses with usage; show missing usage and unknown pricing as unavailable rather than zero. Use indexed grouped SQL without loading private AI context or making API calls on page render. Explain coverage limits: saved response snapshots are not an invoice or a complete ledger of retry/interrupted charges.

51. **AI Completion Notification Contract**: Persist one notification per successful, current workout analysis in the result transaction. Use generic push text and link to that exact review version. Suppress push when any authenticated window has a current visible/focused presence lease, and recheck visibility/read status before claiming delivery; failed/superseded analyses never notify. Recover lost enqueue steps without repeating claimed pushes. Mark reviews read only through an authorized mutation after opening the notification or viewing the review on screen, never from a GET/frame fetch alone.
    Keep `/notifications/status` uncached and owner-scoped, returning 401 after sign-out. Service workers reconcile the unread badge on push, activation, background sync, notification interaction, and messages from app resume/read events. Preserve the badge on network failures; clear it for zero unread or sign-out. Workers cannot run continuously, and iOS requires each received push to show a notification: suppress foreground pushes server-side rather than sending silent badge pushes. Feature-detect the Badging API and preserve rest-timer delivery.
