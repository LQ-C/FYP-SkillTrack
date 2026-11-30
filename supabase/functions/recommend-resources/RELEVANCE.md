# Task recommendation ranking

Migration 010 keeps the semantic floor and requires a matching objective or corroborating subject terms. Title and summary evidence can qualify a prerequisite even if its platform labels differ. Where similarity and subject coverage are equal, matching technology increases a prerequisite's score. Generic setup needs subject or technology evidence. React web/native implementation conflicts remain excluded, while concept-focused titles can qualify on a shared objective.

Apply 010 after the metadata discovery functions in 008. The embedding contract is unchanged. Existing saved sets continue to load by ID; explicitly refresh to rank again.

## Migration 007 background

## Confirmed cause

Read-only inspection on 2026-11-16 confirmed that the reported Flutter/Supabase
setup task has the UI/UX course saved at position 0. The deployed 16-argument
`match_resource_embeddings` RPC still uses migration 010's broad lexical gate.
Its automatic overload delegates to that RPC. Manual refresh and stalled-task
notifications both use this matching/persistence path.

The task extractor produces Flutter/Supabase keywords and mobile-development /
database topics. The course has design keywords, no framework/domain restriction,
and six normalized topics, including mobile development. Their keyword Jaccard
is zero; topic Jaccard is 1/7. Under the default configuration:

- Old lexical score: `0.7 * 0 + 0.3 * (1/7) = 0.042857`.
- Old total score: `0.75 * similarity + 0.010714`.
- Similarity approximately `0.652381` passes the 0.5 total-score threshold and
  0.65 minimum similarity. A shared framework could bypass lexical evidence too.

The original query vector/scores are not persisted, so this is a reconstruction
of the confirmed qualification path, not a recovered native cosine score. Hosted
ranking-secret overrides were not read. Saved recommendations are resource IDs
and provenance, not a ranking audit log.

The label normalizer also expands broad tags (for example, “interface” can imply
object-oriented programming). Analysis originally framed all resources as mobile/
web development. Future analysis now explicitly asks for objectives actually
supported by the source, separating incidental prerequisites from taught skills.
The existing normalization/indexed-text contract remains unchanged. Broad tags
are no longer positive ranking evidence, including any already-expanded tags.

## Matching behavior

`relevance_rules.json` is the shared ranking vocabulary: a small set of reusable
objective families, technical names, aliases and generic stopwords, with no
resource IDs/titles or task-specific exceptions. Migration 007 carries its
serialized snapshot; tests compare the snapshot, normalization and scores.

- Task evidence comes from the owned task’s title, description and first 10 checklist items in display order (up to 80 characters each). The task version covers the full ordered checklist text so edits during generation invalidate the result. Checking an item does not change its text version.
- Resource evidence comes from its title, summary and saved technical keywords.
  Categories/topic tags cannot qualify a candidate. No media/content downloads
  or per-resource AI calls are introduced.
- When the task names a technology, the resource needs technical overlap as well
  as objective evidence. Existing domain/framework compatibility checks remain.
  React Native and React web cannot match solely through JavaScript.
- Setup, authentication, state management, schema work, queries, design, testing,
  navigation, authorization, deployment and version control have transferable
  aliases. An explicit conflicting title objective rejects incidental keyword
  matches (such as installing Provider inside a state-management lesson).
- For tasks without a recognized objective, meaningful non-generic terms must
  overlap. Technology or “mobile development” alone is insufficient. Vague tasks
  can produce zero results; there is no unrelated fallback/fill.
- Lexical score now means objective/term coverage: `keywordWeight * primary
  coverage + (1-keywordWeight) * coverage including keywords`. Title/summary
  support therefore outranks keyword-only introductions at equal cosine.
  Introductions can qualify when their metadata actually supports the objective.
- The existing 0.65 similarity floor, 0.5 score floor and 0.75 semantic weight
  remain unchanged. `RECOMMENDATION_KEYWORD_WEIGHT` now weights primary evidence
  versus all focused evidence (default 0.7), rather than keywords versus topics.
- Each text parse is bounded to 6,000 characters and 96 fallback terms. Task
  parsing runs once. SQL materializes candidate scores to avoid repeated parsing
  for filtering, ordering and output. Access/freshness/compatibility filtering
  still precedes scoring and the three-result limit. Exact eligible-set search,
  existing request deadlines and final access/version rechecks remain in place.

Saved sets, bookmarks and persistence functions are not rewritten. Reopening
keeps the saved set subject to normal visibility checks. Explicit Refresh uses
the new ranking; an existing successful empty set stays cached too. Normal new
stalled-period generation remains unchanged.

## Deployment steps (not executed)

1. Verify the integrated project has its existing migrations through 006 and
   working resource RLS/entitlements. Review and run **only**
   `supabase/migrations/007_focused_recommendation_relevance.sql` in the target
   project's SQL Editor / established migration process. Do not replay historical
   migrations or blindly run all standalone setup SQL. No data migration occurs.
   The RPC signature is unchanged, so existing callers can use it immediately.
2. From the project root, deploy the shared scoring callers and analysis prompt:

   ```powershell
   Set-Location 'C:\Users\PC\Documents\FYP\SkillTrack - final'
   npx --yes supabase@3.1.0 functions deploy recommend-resources --remote=twvnybxdmqabgwcsksop --use-api --no-verify-jwt
   npx --yes supabase@3.1.0 functions deploy project-notification-generator --remote=twvnybxdmqabgwcsksop --use-api --no-verify-jwt
   npx --yes supabase@3.1.0 functions deploy resource-analysis-queue --remote=twvnybxdmqabgwcsksop --use-api --no-verify-jwt
   ```

   Existing user-authentication middleware and scheduler-secret validation must
   remain enabled. No new secret, scheduler, bucket or client dependency is needed.
3. Open an owned task. Reopening alone should keep the saved recommendations;
   choose Refresh recommendations to evaluate the new matcher. Verify both an
   entitled user and a user without access, plus hidden/revoked resources.
   A task with no suitable indexed material should show an empty result.
4. No Flutter rebuild or bulk re-embedding is required: `gte-small`, 384 dimensions,
   chunking, pooling, resource/task text construction, text version and source
   version contracts are unchanged. Do not clear vectors or saved sets. Future
   ordinary analysis uses the refined prompt. If a particular resource has wrong
   labels, review/reanalyse only that resource through the existing authorized
   analysis workflow; its changed source version triggers normal reindexing.

## Validation and limits

- Backend fixtures: `npm test --prefix supabase/tests` (310 passed).
- Final ranking/access/persistence SQL rerun after materializing scores: 28 passed.
- Affected Edge tests: 57 passed, covering recommendations, persistence,
  resource analysis/images, and stalled-notification coordination.
- Production TypeScript: `deno check --no-lock` for `recommend-resources/index.ts`,
  `resource-analysis-queue/index.ts`, `project-notification-generator/index.ts`.
- Production-file lint passes. Linting the existing analysis test file also
  reports two pre-existing `require-await` fixture warnings; those unrelated
  mocks are unchanged. No Flutter files changed, so Flutter analysis/tests were
  not rerun for this backend-only change.
- Twenty-five positive/negative cases exercise real SQL/vector RPCs and the
  shared helper, including setup vs UI/UX/state, authentication vs schema/RLS,
  useful and unsupported introductions, React Native vs web, synonyms, sparse
  metadata and generic/empty cases. Positive/negative gates are also swept over
  synthetic cosine values 0.65, 0.66, 0.7, 0.8, 0.9 and 0.99. A 0.6 case confirms
  the semantic floor still applies. Configurable lexical weights are parity-tested.
- Recipient-RLS/entitlement fixtures exclude higher-scoring inaccessible resources
  before LIMIT, then revoke access. Existing ownership, hidden/draft/archive,
  source identity/version, leases, retries, notifications and bookmark tests pass.
- Saved-set tests retain the old generation/bookmarks until an explicit refresh
  commits, including refreshing to zero recommendations.

These are isolated synthetic ranking/SQL tests, not native gte-small accuracy or
hosted concurrency measurements. Real task/resource cosine quality, semantic
weights (including any hosted overrides), catalog-scale latency, future Gemini
labels and post-deployment student behavior still need evaluation on an
appropriately authorized test deployment. English aliases are intentionally
conservative; sparse metadata may yield fewer results. No hosted worker/queue,
real payment, migration, deployment or bulk data operation was executed.

## Changed files

- `_shared/recommendations/relevance.js`: focused evidence and coverage scoring.
- `_shared/recommendations/relevance_rules.json`: reusable ranking vocabulary.
- `_shared/recommendations/semantic.js`: shared scoring/query-signal integration;
  embedding text/model unchanged.
- `resource-analysis-queue/generator.ts` and `generator.test.ts`: grounded prompt
  and focused regression.
- `supabase/migrations/007_focused_recommendation_relevance.sql`: backend-only
  helpers and replacement ranking RPC; historical migrations remain intact.
- `supabase/tests/semantic_recommendations.test.mjs` and
  `supabase/tests/fixtures/recommendation_relevance_cases.json`: SQL parity,
  relevance, access and persistence regressions.
- `recommend-resources/README.md` and this guide: current rollout/validation.

When ranking rules change again, prepare a new forward migration and update the
parity fixtures. Do not edit an already-applied migration's snapshot.
