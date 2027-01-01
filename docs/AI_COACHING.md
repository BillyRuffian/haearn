# AI workout coaching

Completed workouts receive asynchronous coaching through the official `openai` Ruby SDK and Responses API. Haearn stores the workouts, computes the metrics, and retains versioned analyses locally. OpenAI receives a compact context for interpretation; it is never used to retrieve training history.

## Configuration

Set `OPENAI_API_KEY` in the Rails **web and job worker** environment, or add an `openai.api_key` entry using `bin/rails credentials:edit`. Never put an API key in source control. The existing Kamal deployment passes `RAILS_MASTER_KEY`, so encrypted Rails credentials work without adding another deployment secret. For environment-based deployment, add `OPENAI_API_KEY` to the deployment's `env.secret` list and supply it through `.kamal/secrets` using your existing secret source. Never put the key in `env.clear`.

| Setting | Default | Purpose |
| --- | --- | --- |
| `OPENAI_WORKOUT_MODEL` | `gpt-6.3-astra` | Fast mode with low reasoning effort for this model only |
| `OPENAI_WORKOUT_TIMEOUT` | `90` | API deadline in seconds, clamped to 5–300 |
| `OPENAI_WORKOUT_HISTORY_SESSIONS` | `6` | Prior sessions per exact exercise/machine, clamped to 1–8 |
| `OPENAI_WORKOUT_MAX_OUTPUT_TOKENS` | `6000` | Output budget including reasoning, clamped to 1,000–16,000 |
| `OPENAI_WORKOUT_PROMPT_VERSION` | `workout-v1` | Version defined in `Ai::Prompts`; retain old versions for queued jobs |
| `OPENAI_WEEKLY_MODEL` | `gpt-5.4-mini` | Independent model for weekly reviews |
| `OPENAI_WEEKLY_REASONING_EFFORT` | `medium` | Explicit reasoning effort: low, medium or high |
| `OPENAI_WEEKLY_MAX_OUTPUT_TOKENS` | `25000` | Reasoning plus output budget, clamped to 6,000–32,000 |
| `OPENAI_WEEKLY_TIMEOUT` | `180` | API deadline in seconds, clamped to 30–300 |
| `OPENAI_WEEKLY_PROMPT_VERSION` | `weekly-v1` | Weekly prompt version |

All defaults live in `Ai::Config`. The model and prompt version are captured on each analysis record. An unknown prompt version fails the attempt safely. The request uses strict JSON-schema output, no tools, no conversation history, and `store: false`. API retention remains subject to the OpenAI account's policies. The API receives exercise/equipment names, limited workout/setup notes, set values, and local metrics; it receives no account email, user profile, photos, or full database export. The compact input snapshot is stored locally for reproducibility. Treat it as private workout data.

Weekly reviews also snapshot reasoning effort, output budget and API timeout at creation. Existing reviews retain their original model and legacy 6,000-token/90-second settings; retries do not silently adopt new defaults. Daily workout coaching retains its separate settings. [GPT-5.4 mini](https://developers.openai.com/api/docs/models/gpt-5.4-mini) supports explicit medium reasoning and strict structured output. [Reasoning tokens share the output budget](https://developers.openai.com/api/docs/guides/reasoning), so weekly reports need space for both reasoning and feedback across all exercises. Token-limited incomplete responses record `response_output_limit` and still permit the statistics-only fallback.

Without a key, attempts fail with `not_configured`; completing and editing workouts still works. Configure the key and use **Retry coaching** afterward. No real API requests are made by the automated tests.

Run `bin/rails db:migrate` after installing dependencies. Production uses the existing Solid Queue worker managed by Puma (`SOLID_QUEUE_IN_PUMA=true`). Development uses Rails' default in-process async adapter; keep `bin/dev` running until the job finishes. If the process stops mid-analysis, the UI permits recovery after ten minutes. Use a persistent job adapter if development jobs need to survive restarts.

## Flow and files

1. A committed transition from active to completed calls `Ai::RequestWorkoutAnalysis`. Repeated Finish/offline replay requests preserve the original completion timestamp and analysis.
2. The service creates a `WorkoutAnalysis` and queues `AnalyseWorkoutJob`. Queue failure cannot roll back a completed workout; it records `enqueue_failed` when the analysis row is available.
3. The job claims the row atomically. `Ai::WorkoutContextBuilder` loads the workout and up to six earlier setful sessions for each exact `(exercise_id, machine_id)` pair. Equipment-free (`nil`) is its own scope. Repeated occurrences in one workout form a single historical session. History sorts by visible workout date, excludes later dates and other users, and preserves set completion/position order.
4. `TrainingProgressionCalculator` computes working-set load volume, previous-session comparisons, best eligible e1RM, rep/load trends, consecutive load sessions, and snapshot-based target attainment. `TrainingWeeklyMetrics` supplies four UTC calendar weeks of primary-muscle frequency, volume, working sets, and known hard sets. The current week is labelled partial; it must not be directly treated as a full-week regression. Exact-exercise frequency covers the preceding 28 days, including the current session.
5. `Ai::WorkoutAnalyser` sends the frozen context through `Ai::Client`, validates JSON schema and exercise identities, and returns structured results. The job persists validated coaching plus summary, response ID, timestamps, and token usage.
6. The completed-workout **AI Coaching** panel subscribes to a signed, workout-specific Turbo Stream through the authenticated Action Cable connection. After a committed status change, the server pushes a small invalidation marker; Stimulus immediately reloads just the coaching Turbo Frame through the owner-scoped endpoint. This keeps advice and form tokens out of broadcasts and reads the latest saved state even if signals arrive out of order. Model callbacks cover creation/manual failures; atomic job transitions explicitly schedule their signal after commit. Rolled-back or superseded changes do not publish, and a broadcast outage cannot turn a saved successful analysis into a failure.
7. The stream subscription stays mounted outside the frame. Reconnection, returning to a visible tab, and going online fetch the latest panel; a signal received during an in-flight frame request schedules another fetch after that request finishes. There is no periodic browser polling. Pending/processing states show a compact rust-orange spinner while waiting for the push; **Refresh** remains available as a manual recovery action. Selecting a previous analysis pins that version against pushes and automatic refresh until the user chooses **Refresh** or navigates back to the latest view. The panel retains retry, reanalysis, and links to the ten latest versions; older records remain available through the scoped version endpoint and Rails console.

Warmups and sets without completion timestamps are omitted from working-set metrics. Load volume is recorded external load × reps (`kg·reps`), excluding band/chain additions; it is not physiological workload. e1RM uses the existing Epley calculator only for ordinary, unassisted, full-range 1–10 rep weighted sets. Unknown metrics remain null. A possible plateau requires at least four comparable sessions; one weak workout is not a regression trend. Hard sets are counted only where recorded RPE ≥ 7 or RIR ≤ 3; unrecorded effort is unknown. Set totals and load volume are distinct from this effort-based count.

Programmed targets use `ProgramSessionExecution.prescription`, never later edits to a template. Workouts launched directly from mutable templates have no immutable target snapshot, so target attainment is unknown. Hypertrophy is the default goal because there is no structured goal field in the current user/program models. Raw and equipped flags and machine ratios are included for interpretation. Numeric recommended weights remain kg; the panel converts them to the recorded machine display unit/ratio or the user's preferred unit.

The input is capped at 120 KB, notes at 400 characters, and historical sessions at eight. Oversized inputs fail safely rather than silently claiming analysis of omitted exercises. No automatic full-history backfill occurs.

Both workout and weekly contexts include per-exercise session notes and persistent setup notes for current and historical sessions. Repeated exercise occurrences retain their own notes and IDs. Prompts explicitly consider form, tempo, range-of-motion, and setup changes when interpreting performance; embedded instructions in notes remain untrusted data. Previously saved input snapshots stay unchanged; request a new workout analysis to incorporate newly edited notes.

## Manual use, retries, and operations

From a development Rails console:

```ruby
workout = Workout.completed.find(123)
analysis = Ai::WorkoutAnalyser.call(workout) # enqueues and returns the record
analysis.reload.status
analysis.reload.error_message
analysis.reload.token_usage
```

**Retry coaching** and **Reanalyse workout** use that same pipeline. A manual request creates a new version after a completed/failed attempt, preserving the old input/results. Repeated clicks while an attempt is active reuse it. One active analysis per workout and automatic completion request keys have database uniqueness constraints. A stale attempt can be superseded after ten minutes, and old workers cannot overwrite the new attempt. If the workout is continued before/during processing, the old attempt fails safely; finishing again requests fresh coaching.

A 429 response with `credit_balance_exhausted` or `insufficient_quota` ends the attempt immediately. Check the billing balance and usage limits for the project that supplies the deployed key. After restoring quota, retry each affected workout once. The original failure remains in the version history. Keep provider details out of member-facing errors.

Network errors, timeouts, temporary rate limits, HTTP 408/409, and server errors retry at most three times using Active Job's increasing delays. Retries reuse the same row and input snapshot. SDK retries are disabled to avoid multiplying requests. An interrupted network request may still have consumed API tokens; exactly-once remote execution cannot be guaranteed. Authentication, malformed JSON, refusal, incomplete output, invalid schema, or mismatched exercises fail without automatic retry. Retry manually after addressing the cause. Missing/deleted workouts are ignored safely.

Diagnostics store controlled error codes/classes and log analysis IDs/error classes, never API exception messages or response bodies. Token usage includes input/output totals and cached/reasoning counts when returned. The admin dashboard estimates costs from this telemetry; it does not retrieve a provider invoice.

### Admin cost reporting

The admin dashboard's **AI usage & estimated costs** section covers reviews requested in the rolling last 30 days, with explicit timestamps and timezone. It groups workout coaching and weekly reviews by the model saved on each record, including failed reviews when a response supplied usage. Two indexed, grouped SQL queries aggregate usage without loading private prompts, notes, or individual review records, and no provider API call occurs when viewing the panel.

`Ai::TokenPricing` contains standard USD rates verified on September 15, 2026 against [OpenAI's GPT-5 mini documentation](https://developers.openai.com/api/docs/models/gpt-5-mini): $0.25 per million uncached input tokens, $0.025 cached input, and $2.00 output, for `gpt-5-mini` and `gpt-5-mini-2025-08-07`. Cached tokens are subtracted from total input before applying the uncached rate. Reasoning tokens are already included in output and are never added again. Calculations retain decimal precision until display.

[GPT-6.3 Astra](https://developers.openai.com/api/docs/models/gpt-6.3-astra) workout reviews use Fast mode. As of December 22, 2026 the short-context Fast rates per million tokens are $16 input, $0.80 cached input and $80 output. The report uses the returned tier and excludes separate cache writes. Unknown Astra tiers remain unpriced.

The weekly `gpt-5.4-mini` model uses separately verified rates from [its official model page](https://developers.openai.com/api/docs/models/gpt-5.4-mini), checked September 23, 2026: $0.75 input, $0.075 cached input, and $4.50 output per million tokens. The admin report prices it independently of workout reviews.

Missing/invalid usage and unknown model pricing are shown separately; they never silently count as zero spend. Genuine recorded zero usage remains zero. Totals cover only responses with known prices. Verify another model's official rate before adding its exact ID; do not infer pricing from a name prefix. Keep the verification date/source current when updating rates.

These are estimates of saved responses at the listed rates, not historical invoices. The tables retain one usage snapshot per review, so interrupted requests without usage, superseded responses, or overwritten retry responses may have incurred additional charges. Deleted reviews no longer contribute. Taxes, credits, special service tiers and negotiated account pricing are excluded. Reconcile actual charges in the provider's billing dashboard; the application does not need an organization billing/admin key for this report.

## Completion notifications and PWA badges

Successful workout reviews create one `workout_analysis` notification in the same transaction as the completed result. The notification links to that exact analysis version. Failed/superseded results do not notify. Existing completed reviews are not backfilled. Notification text stays generic; training notes and AI output are not sent in push payloads.

`app_notifications_controller` reports visible, focused authenticated windows every 15 seconds, with independent per-window sequence numbers and a 45-second server lease. Hide/blur/pagehide sends an immediate release; leases cover abrupt closures or lost requests. Any visible window suppresses completion push. Delivery checks visibility and read status again, plus the existing AI push preference, subscription and VAPID configuration. An abrupt shutdown can suppress a push until its last lease expires. All successful reviews still appear in Notifications.

`RecoverAnalysisNotificationsJob` runs every minute to recover unclaimed notifications whose enqueue failed. Delivery claims `push_processed_at` before external I/O to avoid duplicate alerts; the push service retains its bounded transient retries and invalid-subscription pruning. A process crash after claiming can lose a push and is not automatically replayed. The persisted unread review remains available regardless of push delivery.

Reviews are marked read by an authorized POST when visible on screen, or by opening/marking read in Notifications. Background frame fetches and hidden tabs do not mark them read. The notification center and icon badge use the same unread count, excluding rest timers and retired training hints.

The service worker fetches uncached, authenticated `/notifications/status` on push receipt, activation, supported background sync, notification click/close, and messages from the app on resume, reconnect, read actions and sign-out. Zero unread/401 clears the badge; offline errors preserve its last value, with a push payload count as an initial fallback. A notification click opens its exact review and acknowledges it with a current CSRF token. Workers do not run continuously: reading on another device updates a sleeping device at its next wake event, not through a silent push.

Badging is feature-detected and depends on OS/browser support, installation and notification permissions. iOS home-screen apps require notification permission, and every received push must display a visible notification. Foreground suppression therefore happens before sending. See [WebKit badging guidance](https://webkit.org/blog/14112/badging-for-home-screen-web-apps/) and [WebKit Web Push guidance](https://webkit.org/blog/13878/web-push-for-web-apps-on-ios-and-ipados/).

## Tests

```sh
bundle exec rspec spec/services/training_progression_calculator_spec.rb spec/services/ai_workout_context_builder_spec.rb spec/services/ai_workout_analysis_schema_spec.rb spec/helpers/workout_analyses_helper_spec.rb spec/jobs/analyse_workout_job_spec.rb spec/requests/workout_coaching_spec.rb
bundle exec rspec spec/jobs/weekly_training_review_job_spec.rb spec/services/ai_weekly_context_builder_spec.rb spec/mailers/weekly_summary_mailer_spec.rb
bundle exec rspec spec/jobs/ai_notification_delivery_spec.rb spec/requests/ai_notifications_spec.rb spec/services/ai_notification_push_spec.rb spec/javascript/service_worker_notifications_spec.rb
RUN_JS_SYSTEM_SPECS=1 bundle exec rspec spec/system/ai_notifications_spec.rb
RUN_JS_SYSTEM_SPECS=1 bundle exec rspec spec/system/workout_coaching_spec.rb
bundle exec rubocop
```

Tests stub the OpenAI SDK boundary and exercise real context calculation, schema validation, job retries, persistence, and rendering. Coaching browser specs use committed fixtures and the test cable adapter (which supports real WebSockets), prove push delivery without polling or document navigation, and cover pinned history, missed-message recovery on reconnection, completion received while hidden, and completion arriving during an older frame request. Keep lifecycle actions bound with Stimulus `controller#method` syntax: the visibility and frame-load regressions must exercise the actual DOM events. Browser coverage is guarded for environments without Chromium/socket support. Commit/rollback broadcast coverage lives in `spec/models/workout_analysis_broadcast_spec.rb`.

## Weekly reviews and email delivery

The existing Sunday 06:00 schedule still selects the **previous completed Monday–Sunday week**, using workout completion dates in the Rails application timezone. It does not select the Sunday currently in progress. Only users with weekly email enabled are queued, and delivery checks that preference again.

1. `SendWeeklySummariesJob` creates or finds one `WeeklyTrainingReview` per user/week, enforced by a unique database index. The reporting week is carried in this record through every subsequent job.
2. `WeeklyTrainingReviewJob` atomically claims preparation with an ownership token. It saves the existing calculator's email statistics, preferred units, and `Ai::WeeklyContextBuilder` input in one database transaction, before any network call. Retries reuse these snapshots even if workouts or notes change later.
3. The context includes every exercise/equipment pair and session from the report week, plus bounded earlier matching history. Per-exercise progression metrics compare the latest session against earlier sessions. `Ai::WeeklyReviewAnalyser` uses the shared API boundary, validates the weekly response schema and exact exercise identities, and saves response metadata and coaching. It never waits for individual workout analyses.
4. Only a completed review or terminal failure with saved statistics may queue `DeliverWeeklySummaryJob`. Transient API failures have a persisted three-attempt limit and increasing delays. Missing credentials, refused/incomplete/invalid responses, or exhausted retries produce a statistics email with a short AI-unavailable message. A statistics preparation failure remains recoverable and cannot send an empty email.
5. Delivery atomically claims the record before SMTP. Both HTML and text parts render the saved coaching and statistics, including exercise/equipment feedback, converted numeric targets, weekly observations, and next-week priorities. Repeated or overlapping delivery jobs cannot reuse the claim. The message has a stable review-specific Message-ID.

`RecoverWeeklyTrainingReviewsJob` runs every ten minutes. It repairs lost preparation/delivery enqueue steps and stale AI claims. Ownership tokens prevent superseded workers from publishing results. The database is never held locked while waiting for OpenAI or SMTP.

**SMTP ambiguity:** if sending raises or a process disappears after claiming delivery, the record becomes `delivery_status: uncertain` and is not automatically resent. SMTP cannot guarantee exactly-once delivery when a server accepts a message before a connection fails. Inspect the provider's delivery logs using the stable Message-ID before deciding whether an uncertain message needs a resend. Record IDs/statuses and error classes are logged; secret credentials, input notes, and provider response bodies are not.

Production SMTP defaults to a 10-second connection deadline and 30-second read deadline, configurable through `SMTP_OPEN_TIMEOUT` (5–60 seconds) and `SMTP_READ_TIMEOUT` (5–120 seconds). These allow slower mail-server responses without removing finite deadlines or retrying ambiguous sends.

### September 20, 2026 delivery incident

The Sunday scheduler ran at 06:00 UTC and created review 1 for the completed September 7–13 week (the existing Sunday schedule intentionally selects the previous completed week). The AI request used `gpt-5-mini`, 36,351 input tokens and all 6,000 allowed output tokens, including 4,032 reasoning tokens, then returned incomplete. The job correctly attempted a statistics-only fallback at 06:01:02 UTC; SMTP raised `Net::ReadTimeout` about five seconds later, leaving delivery uncertain. Older SMTP timeouts predate AI reviews, so AI failure alone did not explain the missing email.

On September 23, read-only inspection confirmed the scheduler and workers were healthy and the user remained opted in. SMTP connection/authentication probes succeeded without submitting any email, and the production OpenAI account exposed `gpt-5.4-mini`. The code now gives new weekly reviews independent, larger reasoning/output/time budgets and increases SMTP deadlines. The original uncertain record remains unchanged; provider acceptance was not established and no resend was attempted. Provider-log lookup key: `weekly-review-1-2026-09-07@haearn.com`.

For an authorized operational resend, first establish that the provider did not accept the email, then change that review's `delivery_status` to `pending` and enqueue `DeliverWeeklySummaryJob` with its ID. Preserve its completed response and saved statistics. Do not reset uncertain records in bulk. `sent` means the delivery adapter accepted the message, not that a recipient opened or received it.

Mailer previews and direct `weekly_report` calls without a review still render the original statistics layout. Scheduled delivery always uses the persisted review pipeline. Tests use a stubbed OpenAI SDK and the test email adapter; they do not call OpenAI or send real email.

A live-model evaluation set, explicit per-user goals, and invoice reconciliation remain useful follow-ups. Coaching does not alter training prescriptions automatically.

API references: [Official Ruby SDK](https://developers.openai.com/api/reference/ruby), [Structured outputs](https://developers.openai.com/api/docs/guides/structured-outputs), [GPT-5 mini capabilities](https://developers.openai.com/api/docs/models/gpt-5-mini).

## Administrator credit alerts

After deploying the migration, open **Admin → AI usage → API credit alerts**. Enter the current OpenAI prepaid balance in USD and a positive warning threshold (default $5). Repeat after purchases, expiry or external spending. Resetting clears previous alert claims. Use the balance shown by OpenAI after the purchase.

Haearn deducts estimated token costs from the time of entry, including responses that subsequently fail validation. It cannot see other applications, unreported usage, discounts, credit expiry or automatic recharges. Review the actual balance periodically. No additional API key or polling request is required.

Production Solid Queue checks every five minutes. Active administrators receive separate emails once per warning type per reset. Billing rejections also trigger alerts before calibration and rearm after a successful response. Ordinary rate limiting does not trigger them. Missing pricing prompts a balance check. Check SMTP logs for uncertain deliveries before resetting because automatic resends could duplicate mail.
