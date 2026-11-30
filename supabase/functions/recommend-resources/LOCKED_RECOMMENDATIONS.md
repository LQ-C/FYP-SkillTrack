# Locked task recommendations (migration 008)

## Behavior and boundaries

Recommendation generation now discovers eligible preview metadata for the owned
task, including mentors whose materials the student has not purchased. Migration
007's focused semantic/objective ranking, thresholds and three-result maximum are
unchanged. Empty results are valid. The service uses protected analysis/vector
sources internally without exposing them to students.

The preview contract follows existing migration 005: published, non-hidden
resources from content publishers whose mentor profile is listed (or the owner).
Title, resource type, author ID/name and at most 500 characters of the published
summary are approved preview fields under that existing contract. There is no
new approval field or image/media fetching. Authors must treat the summary as
public preview copy, just as on Mentor Details. Resource body, files, Storage
references, signed URLs, extraction/transcript text and vectors are not preview
fields. The Edge response additionally allowlists its output keys.

The new metadata core requires a verified permitted account and ownership of
the task. Its recipient wrapper is backend-only and uses/restores the existing
JWT-context pattern. Authentication middleware or the existing notification
scheduler supplies the recipient; client requests still accept only task_id and
mode. Matching repeats discovery eligibility inside the RPC before scoring/LIMIT,
so stale or forged candidate IDs cannot bypass it. A current ready embedding,
model/text version and source-version join are required both for generation and
saved-set reads. Full-resource SELECT, Storage, and bookmark policies are not
changed. No recommendation operation creates a payment or entitlement.

Saved resource IDs/order/generation timestamps remain intact. Reopening or
returning from Mentor Details reloads that saved set with current access flags;
it does not rerank. Hidden/unlisted/unpublished/ineligible/stale-index resources
are omitted without deleting their saved associations. Explicit Refresh performs
the existing replacement transaction. Bookmarks remain separate and adding a
locked bookmark is neither offered nor permitted by the existing backend RLS.

Accessible cards use **View resource**. Before navigation, the ViewModel reloads
the saved metadata; the existing Resource Details repository/RLS and private
file-signing flows remain the final authority for protected content. Locked cards
show **Unlock materials**, the mentor name, and explain that this unlocks that
mentor's materials while sessions are separate. The router resolves the mentor
through the existing tutor_directory rules and opens the existing Learning
Materials tab. This does not prepare an order or start payment. Its existing
price, unavailable-offer state, checkout confirmation and demo payment semantics
are reused. Success/cancellation/failure/back all return to a backend entitlement
reload; a route/payment return value is not proof of access.

Stalled generation shares the same discovery/store implementation. Notifications
still contain only their safe title/task context and resource ID. Notification
navigation now opens the owned Task Details recommendations section even when an
old payload includes a resource ID, rather than opening protected content directly.
The current card then chooses View resource or the mentor materials entry point.

There are no tables, columns, dependencies, new checkout implementations, access
grants or embedding changes. No reindexing is required.

## Rollout (not executed)

1. Confirm the integrated target has migration 007 (and its prerequisites). Review
   and apply **only** `supabase/migrations/008_locked_task_recommendation_previews.sql`
   through SQL Editor/the established migration process. Do not replay all historical
   or standalone setup migrations. It adds private preview helpers and replaces
   matching, saved-set read/completion and stalled-notification validation RPCs.
2. Deploy the two affected callers from the project root:

   ```powershell
   Set-Location 'C:\Users\PC\Documents\FYP\SkillTrack - final'
   npx --yes supabase@3.1.0 functions deploy recommend-resources --remote=twvnybxdmqabgwcsksop --use-api --no-verify-jwt
   npx --yes supabase@3.1.0 functions deploy project-notification-generator --remote=twvnybxdmqabgwcsksop --use-api --no-verify-jwt
   ```

   Keep the existing withSupabase user validation and scheduler-secret validation.
   No new secrets, cron jobs, resource-analysis deployment or re-embedding are
   needed for this change. If 007's rollout is still pending, follow its guide first.
3. Rebuild/update the Flutter client **after** the backend rollout:

   ```powershell
   flutter pub get
   flutter run
   # Or build the Android artifact using the existing client configuration:
   flutter build apk --debug
   ```

   Older clients ignore the new access fields and cannot display the new unlock
   action, so update clients together with the rollout. Full-content RLS still
   rejects unpaid reads on an older client. The updated client requires explicit
   backend access/mentor metadata; it fails safely if used before migration 008.
4. Existing saved sets are preserved. Explicitly refresh a task to discover
   additional unpaid resources; reopen to recheck their current eligibility/access.
   Verify the mentor price and purchase scope before confirming any checkout.

## Local validation

- Flutter analysis: clean after fixing braces style in the new lookup/navigation guards.
- 157 relevant Flutter tests passed (plus 13 final focused widget tests after the navigation guard adjustment): recommendation/bookmark state and layout,
  actual router to Mentor Details, mocked checkout success/cancellation/failure,
  unavailable offer, duplicate taps, account-switch stale responses, narrow/large
  text, existing mentor payments/sessions, notification navigation and app shell.
- 26 affected Deno tests passed; production TypeScript checks passed for both
  deployed entry points. Tests cover discovery paging, ownership validation,
  safe response allowlisting, persistence and scheduled generation.
- Full backend fixture suite: 313 passed, 1 unrelated failure in
  `supabase/tests/resource_categories.test.mjs` (expects 17 category entries,
  current concurrently edited category list contains 13). Those unrelated category
  edits were preserved. All 32 semantic/recommendation SQL tests passed, including
  the four new locked-access cases using actual marketplace access functions.
- SQL fixtures prove unpaid resources can rank/persist, protected rows and new
  bookmarks remain denied, no payment rows are created, confirmed entitlement
  changes affect saved reads, unavailable/stale sources are filtered, and locked
  stalled notifications retain safe metadata. Synthetic vectors are used.

No hosted migration, deployment, queue/worker execution, payment, access grant,
commit or push was performed. Native-device navigation, deployed PostgREST paging,
production embedding quality/latency, concurrent hosted policy changes and a real
payment processor have not been verified. Current checkout is the existing demo
flow; automated tests use isolated SQL data and mocked payment repositories.

## Files changed for this feature

Flutter:
- `lib/features/learning_integration/models/resource_recommendation.dart`
- `lib/features/learning_integration/repositories/supabase_recommendation_repository.dart`
- `lib/features/learning_integration/view_models/task_recommendations_view_model.dart`
- `lib/features/learning_integration/view_models/task_bookmarks_view_model.dart`
- `lib/features/learning_integration/widgets/task_recommendations_section.dart`
- `lib/features/tutor_management/repositories/tutor_repository.dart`
- `lib/features/tutor_management/repositories/supabase_tutor_repository.dart`
- `lib/features/notifications/viewmodels/notification_list_view_model.dart`
- `lib/app/router/app_router.dart`, `lib/core/errors/app_exception.dart`

Backend:
- `supabase/migrations/008_locked_task_recommendation_previews.sql`
- `supabase/functions/_shared/recommendations/recommend.ts`, `persistence.ts`
- `supabase/functions/recommend-resources/store.ts`, `handler.ts`, `index.ts`
- `supabase/functions/project-notification-generator/recommendations.ts`

Tests/docs:
- `test/features/learning_integration/locked_recommendations_test.dart`
- `test/features/learning_integration/task_recommendations_test.dart`
- `test/features/notifications/notification_screen_test.dart`
- `test/marketplace/tutor_management_test.dart` (repository fake)
- `supabase/tests/semantic_recommendations.test.mjs`
- `supabase/functions/recommend-resources/handler.test.ts`
- `supabase/functions/project-notification-generator/recommendations.test.ts`
- This guide and the recommendation README link.
