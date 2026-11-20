# Task Calendar

Open My Projects > Task calendar (calendar icon beside the notification bell).
The fixed six-week (42-date) Monday-Sunday grid displays leading/trailing dates, Today, month
navigation, deadline dots, and distinct selected/today styling. Select a date for
its tasks, project name, priority/status, all-day or Malaysia time, and unfinished
overdue indication. Project and Show Completed filters affect both dots and rows.
The existing Task Details route receives project/board/task context and calendar
metadata refreshes on return. Deadline editing remains in existing task editing.

Implementation:
- lib/features/task_calendar/models/calendar_task.dart: lightweight context wrapper
  over KanbanTask's existing deadline/overdue semantics; no children loaded.
- lib/features/task_calendar/repositories/task_calendar_repository.dart: scoped
  date-range summary contract.
- lib/features/kanban/repositories/supabase_kanban_repository.dart: authenticated
  read-only summary query, inner joins to boards/projects, explicit owner/archive
  filters, completed filter, stable deadline/ID paging (500 rows/page), and session
  guards. No privileged credentials or RLS/policy changes.
- lib/features/task_calendar/viewmodels/task_calendar_view_model.dart: month/date,
  filters, date grouping, separate project-filter loading, per-query deduplication,
  20-second stage timeouts, retry, retained refresh data, stale/session guards.
- lib/features/task_calendar/views/task_calendar_screen.dart: responsive calendar
  and task list with existing purple theme/AppContent/router.
- lib/app/router/app_router.dart: dedicated calendar route and guarded entry point.
- lib/features/projects/views/project_dashboard_screen.dart: calendar action while
  preserving the notification bell.
- test/features/task_calendar/task_calendar_test.dart and
  task_calendar_screen_test.dart: focused model/query/widget regressions.

Only summary columns are fetched from tasks. Description, checklist, attachment,
activity, timer and resource contents are not fetched for calendar display.
The project filter reuses the existing user-project list method, with archived and
foreign-owner project data excluded. Archived projects/boards/tasks and null
(deadline-less) tasks are excluded by server-side filters before paging. Completed
projects are permitted, but completed tasks are hidden unless selected.

Visible range endpoints are Malaysia midnight instants converted with
DateFormatter.fromMalaysia, inclusive start/exclusive end. Deadline grouping and
time labels use DateFormatter.malaysiaTime; date-only deadlines remain on their
existing Malaysia calendar date with an All day label. Legacy unknown time intent
uses the existing hasDeadlineTime rule; midnight is not guessed to mean all-day.
Overdue uses KanbanTask.isOverdue. Calendar-day counts use UTC component arithmetic
so device daylight-saving changes cannot remove a displayed date.

Requests use existing user Supabase/RLS access. No tasks are written, and no new
SQL, tables, columns, package, backend deployment or secret is needed. The existing
deadline_has_time schema migration must already be installed as required by Kanban.

Validation: flutter analyze passed. The relevant combined suite passed 476 tests
(calendar, Kanban, projects, AI generation, notifications and app shell), including
12 focused calendar cases for boundaries/leap years, date-only/timed Malaysia
rules, overdue/completed, filters, refresh/failure/retry, account/stale responses,
A-B-A request reuse, owner/archive query filters, summary paging/mapping, navigation,
leading/trailing selection and narrow/large-text layouts. git diff --check passed.
These use isolated fakes/mocked HTTP; they do not prove live PostgREST/RLS query
execution or multi-user hosted concurrency. Verify live authorized queries and
Android scrolling, selection, timezone display and return navigation on a device.
No hosted writes, migrations, deployments, commit or push were performed.

Calendar refinement: every month now uses the same card/grid height at a given
text size, with shared cell/header sizing that grows for accessible text. Swipe
left/right over the calendar to change month; vertical dashboard-style scrolling
and date taps remain independent. Existing arrow buttons and Today remain.
Deadline indicators/legend and task badges use red overdue, amber due soon
(today plus the next three Malaysia dates), purple scheduled and green completed.
Mixed-state dates can show multiple markers. Completed markers follow the existing
Show Completed filter. State classification delegates to KanbanTask's existing
overdue/due-soon helpers; no deadline or access semantics changed. The visible
summary query now covers all 42 dates, including extra adjacent-month dates.
Refinement validation: analysis clean; 69 calendar/deadline/project-navigation/shell
tests passed, including fixed size, horizontal/vertical gesture separation,
urgency/filters and narrow large-text layouts. Native swipe feel remains unverified.

Smooth month paging: the grid now uses a persistent PageController/PageView so it
tracks the finger and snaps naturally. Arrows animate 280ms using the existing
app motion curve, or jump when reduced motion is enabled. Today realigns the
pager directly without loading intervening months. Adjacent grids reuse the same
ViewModel date-grid helper; queries still run only for selected visible months
with existing deduplication/session guards. Vertical list scrolling is independent.
Validation after this change: analysis clean; 71 relevant tests passed, including
intermediate finger-following position, no partial-drag query, snapping/size,
reduced motion and Today alignment. Device swipe feel remains unverified.
