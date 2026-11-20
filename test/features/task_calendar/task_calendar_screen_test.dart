import 'package:skilltrack/core/utils/date_formatter.dart';
import 'package:skilltrack/app/widgets/notification_bell.dart';
import 'package:skilltrack/features/notifications/viewmodels/notification_badge_controller.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skilltrack/app/app_theme.dart';
import 'package:skilltrack/app/router/app_router.dart';
import 'package:skilltrack/features/projects/views/project_dashboard_screen.dart';
import 'package:skilltrack/features/task_calendar/views/task_calendar_screen.dart';
import 'package:skilltrack/features/task_calendar/viewmodels/task_calendar_view_model.dart';
import '../projects/fake_project_repository.dart';
import '../kanban/fake_repository.dart';
import 'package:skilltrack/features/task_calendar/models/calendar_task.dart';
import 'package:skilltrack/features/task_calendar/repositories/task_calendar_repository.dart';
import 'task_calendar_test.dart' show CalendarRepo, item;

void main() {
  testWidgets(
    'My Projects retains notifications and calendar action opens dedicated route once',
    (tester) async {
      final projects = FakeProjectRepository(), repo = CalendarKanban();
      final badge = NotificationBadgeController(null);
      addTearDown(badge.dispose);
      final router = AppRouter(
        projectRepository: projects,
        kanbanRepository: repo,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          onGenerateRoute: router.onGenerateRoute,
          home: NotificationBellScope(
            controller: badge,
            child: ProjectDashboardScreen(
              projectRepository: projects,
              kanbanRepository: repo,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Notifications'), findsOneWidget);
      final button = tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.calendar_month_outlined),
          )
          .onPressed!;
      button();
      button();
      await tester.pumpAndSettle();
      expect(find.byType(TaskCalendarScreen), findsOneWidget);
      expect(repo.requests, 1);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('My Projects'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await repo.changes.close();
    },
  );
  testWidgets(
    'day selection opens correct task context once and refreshes after returning',
    (tester) async {
      final repo = CalendarRepo(),
          projects = FakeProjectRepository(
            items: [sampleProject('p', 'Project p')],
          );
      final vm = TaskCalendarViewModel(
        repo,
        projects,
        now: DateTime.utc(2026, 11, 17),
      );
      final routes = <RouteSettings>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          onGenerateRoute: (settings) {
            routes.add(settings);
            return MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                appBar: AppBar(),
                body: const Text('Existing Task Details'),
              ),
            );
          },
          home: TaskCalendarScreen(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Configure SDK'),
        180,
        scrollable: find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Project p'), findsOneWidget);
      expect(find.text('High'), findsOneWidget);
      expect(find.text('All day'), findsOneWidget);
      final tile = tester
          .widget<ListTile>(find.widgetWithText(ListTile, 'Configure SDK'))
          .onTap!;
      tile();
      tile();
      await tester.pumpAndSettle();
      expect(routes.length, 1);
      final args = routes.single.arguments as TaskDetailsRouteArgs;
      expect(routes.single.name, AppRoutes.taskDetails);
      expect(args.projectId, 'p');
      expect(args.boardId, 'board');
      expect(args.taskId, 'task');
      final before = repo.requests.length;
      repo.rows = [];
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(repo.requests.length, before + 1);
      expect(find.text('Configure SDK'), findsNothing);
      expect(find.text('No tasks due on this date.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await repo.changes.close();
    },
  );
  testWidgets(
    'initial loading, failure and retry remain distinct; refresh preserves visible rows',
    (tester) async {
      final repo = CalendarRepo(), pending = Completer<List<CalendarTask>>();
      repo.queue.add(pending);
      final vm = TaskCalendarViewModel(
        repo,
        FakeProjectRepository(),
        now: DateTime.utc(2026, 11, 17),
      );
      await tester.pumpWidget(
        MaterialApp(home: TaskCalendarScreen(viewModel: vm)),
      );
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsWidgets);
      expect(find.text('No tasks due on this date.'), findsNothing);
      pending.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Retry'),
        180,
        scrollable: find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(vm.error, isNull);
      await tester.scrollUntilVisible(
        find.text('Configure SDK'),
        180,
        scrollable: find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final refresh = Completer<List<CalendarTask>>();
      repo.queue.add(refresh);
      final work = vm.load();
      await tester.pump();
      expect(find.text('Configure SDK'), findsOneWidget);
      refresh.complete([item()]);
      await work;
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await repo.changes.close();
    },
  );
  testWidgets(
    'narrow calendar with large text supports months, project filter and completed controls',
    (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = CalendarRepo(),
          p = FakeProjectRepository(
            items: [
              sampleProject('p', 'A very long project name with several words'),
              sampleProject('archived', 'Archived', status: 'archived'),
              sampleProject('foreign', 'Foreign', ownerId: 'someone-else'),
            ],
          );
      final vm = TaskCalendarViewModel(
        repo,
        p,
        now: DateTime.utc(2026, 11, 17),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: TaskCalendarScreen(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();
      expect(vm.projects.length, 1);
      expect(find.text('All Projects'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.byTooltip('Next month'),
        150,
        scrollable: find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      expect(vm.month, DateTime(2026, 12));
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Show Completed').hitTestable(),
        -150,
        scrollable: find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.text('Show Completed'));
      await tester.pumpAndSettle();
      expect(repo.requests.last.completed, true);
      await tester.scrollUntilVisible(
        find.byType(DropdownButtonFormField<String>).hitTestable(),
        -150,
        scrollable: find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byType(DropdownButtonFormField<String>),
          )
          .onChanged!('p');
      await tester.pumpAndSettle();
      expect(vm.projectId, 'p');
      expect(repo.requests.last.project, 'p');
      expect(tester.takeException(), isNull);
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byType(DropdownButtonFormField<String>),
          )
          .onChanged!(null);
      await tester.pumpAndSettle();
      expect(vm.projectId, isNull);
      expect(find.text('All Projects'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await repo.changes.close();
    },
  );
  testWidgets(
    'leading/trailing dates select matching tasks and Today restores Malaysia date',
    (tester) async {
      final repo = CalendarRepo()
        ..rows = [
          item(id: 'leading', deadline: DateTime.utc(2026, 10, 25, 16)),
        ];
      final vm = TaskCalendarViewModel(
        repo,
        FakeProjectRepository(),
        now: DateTime.utc(2026, 11, 17),
      );
      await tester.pumpWidget(
        MaterialApp(home: TaskCalendarScreen(viewModel: vm)),
      );
      await tester.pumpAndSettle();
      final day = find.byKey(const ValueKey('calendar-day-2026-10-26'));
      await tester.scrollUntilVisible(
        day.hitTestable(),
        150,
        scrollable: find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(day);
      await tester.pumpAndSettle();
      expect(vm.selectedDate, DateTime(2026, 10, 26));
      expect(vm.tasksFor(vm.selectedDate).single.task.id, 'leading');
      await tester.tap(find.text('Today'));
      await tester.pumpAndSettle();
      expect(vm.selectedDate, DateFormatter.today());
      await tester.pumpWidget(const SizedBox());
      await repo.changes.close();
    },
  );
  testWidgets(
    'calendar card size stays constant and horizontal swipes change months without stealing vertical scroll',
    (tester) async {
      final repo = CalendarRepo(),
          vm = TaskCalendarViewModel(
            repo,
            FakeProjectRepository(),
            now: DateTime.utc(2026, 2, 17),
          );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: TaskCalendarScreen(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();
      final card = find.byKey(const Key('calendar-month-card'));
      final size = tester.getSize(card);
      await tester.scrollUntilVisible(
        find.byTooltip('Next month').hitTestable(),
        160,
        scrollable: find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final swipe = find.byKey(const Key('calendar-month-swipe'));
      await tester.dragFrom(
        tester.getTopLeft(swipe) + const Offset(150, 90),
        const Offset(-500, 0),
      );
      await tester.pumpAndSettle();
      expect(vm.month, DateTime(2026, 3));
      expect(tester.getSize(card), size);
      await tester.dragFrom(
        tester.getTopLeft(swipe) + const Offset(150, 90),
        const Offset(500, 0),
      );
      await tester.pumpAndSettle();
      expect(vm.month, DateTime(2026, 2));
      expect(tester.getSize(card), size);
      final scroll = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(ListView).first,
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      final before = scroll.pixels;
      await tester.dragFrom(
        tester.getTopLeft(swipe) + const Offset(150, 90),
        const Offset(0, -100),
      );
      await tester.pumpAndSettle();
      expect(vm.month, DateTime(2026, 2));
      expect(scroll.pixels, greaterThan(before));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await repo.changes.close();
    },
  );
  testWidgets(
    'urgent days show coloured markers with legend and completed filter controls markers',
    (tester) async {
      final now = DateTime.now().toUtc();
      final date = DateFormatter.today(now: now);
      final repo = CalendarRepo()
        ..rows = [
          item(
            id: 'late',
            deadline: now.subtract(const Duration(minutes: 1)),
            timed: true,
          ),
          item(
            id: 'soon',
            deadline: now.add(const Duration(minutes: 1)),
            timed: true,
          ),
          item(id: 'done', deadline: now, status: 'completed'),
        ];
      final vm = TaskCalendarViewModel(repo, FakeProjectRepository(), now: now);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: TaskCalendarScreen(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();
      final prefix = 'calendar-dot-${date.year}-${date.month}-${date.day}';
      expect(find.byKey(ValueKey('$prefix-overdue')), findsOneWidget);
      expect(find.byKey(ValueKey('$prefix-dueSoon')), findsOneWidget);
      expect(find.byKey(ValueKey('$prefix-completed')), findsNothing);
      await vm.completed(true);
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('$prefix-completed')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('calendar-deadline-legend')),
        150,
        scrollable: find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Overdue'), findsWidgets);
      expect(find.text('Due soon'), findsWidgets);
      expect(find.text('Scheduled'), findsWidgets);
      expect(find.text('Completed'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
      await repo.changes.close();
    },
  );
  testWidgets(
    'month page follows the finger before release without requesting a partial month',
    (tester) async {
      final repo = CalendarRepo(),
          vm = TaskCalendarViewModel(
            repo,
            FakeProjectRepository(),
            now: DateTime.utc(2026, 11, 17),
          );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: TaskCalendarScreen(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();
      final pager = find.byKey(const Key('calendar-month-swipe'));
      await tester.scrollUntilVisible(
        find.byTooltip('Next month').hitTestable(),
        140,
        scrollable: find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final controller = tester.widget<PageView>(pager).controller!;
      final initial = controller.page!;
      final start = tester.getTopLeft(pager) + const Offset(180, 90);
      final gesture = await tester.startGesture(start);
      await gesture.moveTo(start - const Offset(30, 0));
      await tester.pump();
      await gesture.moveTo(start - const Offset(100, 0));
      await tester.pump();
      expect(controller.page, greaterThan(initial));
      expect(controller.page, lessThan(initial + 1));
      expect(vm.month, DateTime(2026, 11));
      expect(repo.requests.length, 1);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await repo.changes.close();
    },
  );
  testWidgets(
    'month arrows respect reduced motion and Today realigns the pager',
    (tester) async {
      final repo = CalendarRepo(),
          vm = TaskCalendarViewModel(
            repo,
            FakeProjectRepository(),
            now: DateTime.utc(2026, 2, 17),
          );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: TaskCalendarScreen(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byTooltip('Next month').hitTestable(),
        150,
        scrollable: find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      expect(vm.month, DateTime(2026, 3));
      await tester.tap(find.text('Today'));
      await tester.pumpAndSettle();
      final today = DateFormatter.today();
      expect(vm.month, DateTime(today.year, today.month));
      expect(
        tester
            .widget<PageView>(find.byKey(const Key('calendar-month-swipe')))
            .controller!
            .page,
        ((today.year - 1) * 12 + today.month - 1).toDouble(),
      );
      await tester.pumpWidget(const SizedBox());
      await repo.changes.close();
    },
  );
}

class CalendarKanban extends FakeKanbanRepository
    implements TaskCalendarRepository {
  final changes = StreamController<String?>.broadcast(sync: true);
  int requests = 0;
  @override
  Stream<String?> get userChanges => changes.stream;
  @override
  Future<List<CalendarTask>> calendarTasks({
    required DateTime start,
    required DateTime end,
    String? projectId,
    bool showCompleted = false,
  }) async {
    requests++;
    return [];
  }
}
