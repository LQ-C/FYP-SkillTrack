# Initial generation while navigating

The running SkillTrackApp owns one InitialGenerationCoordinator. It retains the
existing CreateProjectViewModel as an in-memory initial-project operation. An
inherited scope supplies it to Create Project and the existing editable preview;
those screens do not own/dispose the session operation. Edit Project and
append/replacement generation retain their existing independent lifetimes.

The existing app auth synchronization and ProjectSessionSource reset the operation
on user changes. Disposed operations reject late generation/revision/save results.
Inputs, constraints, dates and draft edits are held in memory; no draft is written
to the database until the existing confirmation runs. Save operation IDs and
uncertain-response recovery remain in the existing ViewModel/repository; a known
successful confirmation is reused if invoked again. Discard is disabled during
saving or an uncertain confirmation so it cannot abandon recovery accidentally.

Create Project allows Back while initial generation runs. Completion updates a
compact floating status at the bottom right; it never pushes a route. Return reopens the
same form; Review opens the existing preview with a shared duplicate-route guard.
Back from a session preview keeps edits; its explicit Cancel keeps the existing
preview-discard behavior. The status Discard action explains that remote provider
processing may continue after local handling is discarded. Failed operations keep
inputs and expose Retry/Return. Initial generation has a 120-second local bound
in addition to existing transport/provider timeouts. A timed-out future cannot
later replace a newer draft.

The status is one 48px circular white control with purple spinner/check/error icon,
a subtle themed border/shadow, and state-specific tooltip/screen-reader action.
It occupies no space above the Navigator. A presentation-only route observer and
shell-tab placement keep it above New Project/New Task/library FAB regions and
bottom navigation/safe area. It hides with keyboard insets, modal dialogs, and
preview/form footer routes. Taps reuse the existing return/review/error form route;
failure never automatically retries. Create Project retains an explicit Discard
control and confirmation. No generation coordinator/request contracts changed.

Backgrounding keeps the in-memory state if the process survives, but the OS can
suspend network/Dart execution. Requests may resume, fail or time out on return.
Closing, force-stopping, restarting or losing the process loses unconfirmed local
work. There is no background service, push alert, durable draft recovery, or claim
of reliable OS-background execution. A confirmation already sent may have committed
on the server; the existing in-memory operation ID supports retry during the same
session, not durable recovery after process termination.

Changed implementation files:
- lib/features/ai_task_generation/view_models/initial_generation_coordinator.dart
- lib/features/ai_task_generation/widgets/initial_generation_status.dart
- lib/features/projects/viewmodels/create_project_view_model.dart
- lib/features/projects/views/create_project_screen.dart
- lib/features/ai_task_generation/views/generated_task_preview_screen.dart
- lib/app/skill_track_app.dart
- lib/app/router/app_router.dart

Focused tests are in initial_generation_session_test.dart; project_flow_test.dart
now explicitly reviews a ready plan instead of expecting completion navigation.
Existing project/AI tests cover empty creation, preview editing/revision, uncertain
save retries, deadlines, milestones, append generation and replacement generation.
No backend contracts, dependencies, tables or columns changed.

Native-device background suspension, process termination and large-text/keyboard
layout still need observation on Android. Automated verification uses repository
fakes and Flutter widget tests, not live AI generation or hosted writes.

Local validation: Flutter analysis reports no issues. The combined relevant suite
passed 119 tests (AI generation, project flows/ViewModels/staged loading and app
shell), including 6 new session-operation tests. git diff --check passed. Tests
use isolated fakes; no hosted generation requests or project writes were made.

Floating-status UI revision: relevant Flutter suite passed 121 tests, including
icon states, actual New Project/navigation geometry, keyboard/dialog hiding,
single-instance nested-route rendering, explicit Review/return and failure taps,
and retained Discard. Analysis is clean. The status and app/shell presentation,
Create Project discard entry point, and corresponding widget tests changed;
request/coordinator/draft/save behavior remains the same as before this UI revision.
