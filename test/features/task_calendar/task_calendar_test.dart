import 'dart:convert';
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:skilltrack/core/utils/date_formatter.dart';
import 'package:skilltrack/features/kanban/models/kanban_task.dart';
import 'package:skilltrack/features/kanban/repositories/supabase_kanban_repository.dart';
import 'package:skilltrack/features/task_calendar/models/calendar_task.dart';
import 'package:skilltrack/features/task_calendar/repositories/task_calendar_repository.dart';
import 'package:skilltrack/features/task_calendar/viewmodels/task_calendar_view_model.dart';
import '../projects/fake_project_repository.dart';

CalendarTask item({
  String id = 'task',
  String project = 'p',
  DateTime? deadline,
  bool timed = false,
  String status = 'todo',
}) => CalendarTask(
  projectId: project,
  projectName: 'Project $project',
  task: KanbanTask.fromMap({
    'id': id,
    'board_id': 'board',
    'title': 'Configure SDK',
    'deadline': (deadline ?? DateFormatter.endOfDateUtc(DateTime(2026, 11, 17)))
        .toIso8601String(),
    'deadline_has_time': timed,
    'status': status,
    'priority': 'high',
  }),
);

class CalendarRepo implements TaskCalendarRepository {
  @override
  String? currentUserId = 'user-1';
  final changes = StreamController<String?>.broadcast(sync: true);
  @override
  Stream<String?> get userChanges => changes.stream;
  final requests =
      <({DateTime start, DateTime end, String? project, bool completed})>[];
  List<CalendarTask> rows = [item()];
  bool fail = false;
  final queue = <Completer<List<CalendarTask>>>[];
  @override
  Future<List<CalendarTask>> calendarTasks({
    required DateTime start,
    required DateTime end,
    String? projectId,
    bool showCompleted = false,
  }) async {
    requests.add((
      start: start,
      end: end,
      project: projectId,
      completed: showCompleted,
    ));
    if (queue.isNotEmpty) return queue.removeAt(0).future;
    if (fail) throw StateError('offline');
    return rows
        .where(
          (r) =>
              !r.day.isBefore(start) &&
              r.day.isBefore(end) &&
              (projectId == null || r.projectId == projectId) &&
              (showCompleted || !r.task.isCompleted),
        )
        .toList();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'month grid includes Monday/Sunday boundaries, leap and year transitions',
    () async {
      final repo = CalendarRepo(),
          m = TaskCalendarViewModel(
            CalendarRepo(),
            FakeProjectRepository(),
            now: DateTime.utc(2026, 10, 31, 18),
          );
      expect(m.month, DateTime(2026, 11));
      expect(m.rangeStart, DateTime(2026, 10, 26));
      expect(m.rangeEnd, DateTime(2026, 12, 7));
      expect(m.days.length, 42);
      await m.changeMonth(1);
      expect(m.month, DateTime(2026, 12));
      await m.changeMonth(1);
      expect(m.month, DateTime(2027, 1));
      m.month = DateTime(2028, 2);
      expect(m.days, contains(DateTime(2028, 2, 29)));
      expect(m.days.first.weekday, 1);
      expect(m.days.last.weekday, 7);
      final source = m.repository as CalendarRepo;
      m.dispose();
      await source.changes.close();
      await repo.changes.close();
    },
  );
  test(
    'Malaysia date-only, timed midnight, overdue and completed rules are reused',
    () {
      final dateOnly = item();
      expect(dateOnly.day, DateTime(2026, 11, 17));
      expect(dateOnly.task.hasDeadlineTime, false);
      expect(dateOnly.task.isOverdueAt(DateTime.utc(2026, 11, 17, 15)), false);
      expect(dateOnly.task.isOverdueAt(DateTime.utc(2026, 11, 17, 16)), true);
      final timed = item(deadline: DateTime.utc(2026, 11, 16, 16), timed: true);
      expect(timed.day, DateTime(2026, 11, 17));
      expect(timed.task.hasDeadlineTime, true);
      expect(
        item(status: 'completed').task.isOverdueAt(DateTime.utc(2027)),
        false,
      );
    },
  );
  test(
    'filters and grouping agree; refresh retains rows and errors recover',
    () async {
      final repo = CalendarRepo()
        ..rows = [
          item(),
          item(id: 'other', project: 'other'),
          item(id: 'done', status: 'completed'),
        ];
      final m = TaskCalendarViewModel(
        repo,
        FakeProjectRepository(),
        now: DateTime.utc(2026, 11, 17),
      );
      await m.load();
      expect(m.tasksFor(m.selectedDate).length, 2);
      await m.completed(true);
      expect(m.tasksFor(m.selectedDate).length, 3);
      await m.filterProject('p');
      expect(m.tasksFor(m.selectedDate).length, 2);
      expect(repo.requests.last.project, 'p');
      repo.fail = true;
      await m.load();
      expect(m.error, isNotNull);
      expect(m.tasksFor(m.selectedDate).length, 2);
      expect(m.loading, false);
      repo.fail = false;
      await m.load();
      expect(m.error, isNull);
      m.dispose();
      await repo.changes.close();
    },
  );
  test(
    'duplicate and month A-B-A loads reuse requests and reject stale results',
    () async {
      final repo = CalendarRepo(),
          a = Completer<List<CalendarTask>>(),
          b = Completer<List<CalendarTask>>();
      repo.queue.addAll([a, b]);
      final m = TaskCalendarViewModel(
        repo,
        FakeProjectRepository(),
        now: DateTime.utc(2026, 11, 17),
      );
      final first = m.load(), duplicate = m.load();
      expect(repo.requests.length, 1);
      final next = m.changeMonth(1), back = m.changeMonth(-1);
      expect(repo.requests.length, 2);
      a.complete([item()]);
      await Future.wait([first, duplicate, back]);
      expect(m.tasksFor(m.selectedDate).length, 1);
      b.complete([]);
      await next;
      expect(m.tasksFor(m.selectedDate).length, 1);
      expect(m.loading, false);
      m.dispose();
      await repo.changes.close();
    },
  );
  test(
    'timeouts retry and account changes discard late rows immediately',
    () async {
      final repo = CalendarRepo(), old = Completer<List<CalendarTask>>();
      repo.queue.add(old);
      final m = TaskCalendarViewModel(
        repo,
        FakeProjectRepository(),
        now: DateTime.utc(2026, 11, 17),
        timeout: const Duration(milliseconds: 10),
      );
      await m.load();
      expect(m.error, isNotNull);
      expect(m.loading, false);
      await m.load();
      expect(m.error, isNull);
      old.complete([]);
      await Future<void>.delayed(Duration.zero);
      expect(m.tasksFor(m.selectedDate).length, 1);
      final pending = Completer<List<CalendarTask>>();
      repo.queue.add(pending);
      final request = m.load();
      repo.currentUserId = 'other';
      repo.changes.add('other');
      expect(m.tasksFor(m.selectedDate), isEmpty);
      expect(m.projects, isEmpty);
      pending.complete([item()]);
      await request;
      expect(m.tasksFor(m.selectedDate), isEmpty);
      m.dispose();
      await repo.changes.close();
    },
  );
  test(
    'repository selects only range summaries with owner/archive filters, paging and correct UTC bounds',
    () async {
      final requests = <Uri>[];
      final client = SupabaseClient(
        'https://example.supabase.co',
        'anon',
        httpClient: MockClient((r) async {
          requests.add(r.url);
          return http.Response(
            '[]',
            200,
            headers: {'content-type': 'application/json'},
            request: r,
          );
        }),
      );
      final repo = OwnedCalendar(client);
      await repo.calendarTasks(
        start: DateTime(2026, 10, 26),
        end: DateTime(2026, 12, 7),
        projectId: 'p',
      );
      final q = requests.single.queryParameters;
      expect(q['deadline'], isNotNull);
      expect(requests.single.query, contains('2026-10-25T16'));
      expect(requests.single.query, contains('2026-12-06T16'));
      expect(q['kanban_boards.projects.owner_id'], 'eq.owner');
      expect(q['kanban_boards.projects.status'], 'neq.archived');
      expect(q['is_archived'], 'eq.false');
      expect(q['kanban_boards.is_archived'], 'eq.false');
      expect(q['status'], 'neq.completed');
      expect(q['kanban_boards.project_id'], 'eq.p');
      for (final field in ['description', 'attachments', 'checklist', 'body']) {
        expect(q['select'], isNot(contains(field)));
      }
      requests.clear();
      await repo.calendarTasks(
        start: DateTime(2026, 11),
        end: DateTime(2026, 12),
        showCompleted: true,
      );
      expect(requests.single.queryParameters.containsKey('status'), false);
      final signedOut = SupabaseKanbanRepository(client);
      await expectLater(
        signedOut.calendarTasks(
          start: DateTime(2026, 11),
          end: DateTime(2026, 12),
        ),
        throwsA(anything),
      );
      expect(requests.length, 1);
      await client.dispose();
    },
  );
  test(
    'repository pages summaries without truncation and maps project context',
    () async {
      var pages = 0;
      final client = SupabaseClient(
        'https://example.supabase.co',
        'anon',
        httpClient: MockClient((request) async {
          final count = pages++ == 0 ? 500 : 1;
          final rows = List.generate(
            count,
            (i) => {
              'id': 'task-$pages-$i',
              'board_id': 'b',
              'title': 'Task',
              'status': 'todo',
              'priority': 'low',
              'deadline': '2026-11-16T16:00:00Z',
              'deadline_has_time': true,
              'kanban_boards': {
                'id': 'b',
                'project_id': 'p',
                'is_archived': false,
                'projects': {
                  'id': 'p',
                  'owner_id': 'owner',
                  'name': 'Project',
                  'status': 'active',
                },
              },
            },
          );
          return http.Response(
            jsonEncode(rows),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      final rows = await OwnedCalendar(
        client,
      ).calendarTasks(start: DateTime(2026, 11), end: DateTime(2026, 12));
      expect(pages, 2);
      expect(rows.length, 501);
      expect(rows.first.projectId, 'p');
      expect(rows.first.task.boardId, 'b');
      expect(rows.first.day, DateTime(2026, 11, 17));
      expect(rows.first.task.attachments, isEmpty);
      expect(rows.first.task.checklistItems, isEmpty);
      await client.dispose();
    },
  );
  test(
    'all months use 42 dates and urgency reuses existing task rules',
    () async {
      final repo = CalendarRepo(),
          m = TaskCalendarViewModel(
            repo,
            FakeProjectRepository(),
            now: DateTime.utc(2026, 2, 1),
          );
      for (var month = 1; month <= 12; month++) {
        m.month = DateTime(2026, month);
        expect(m.days.length, 42);
        expect(m.days.first.weekday, 1);
        expect(m.days.last.weekday, 7);
        expect(
          m.rangeEnd,
          DateTime(
            m.rangeStart.year,
            m.rangeStart.month,
            m.rangeStart.day + 42,
          ),
        );
      }
      final now = DateTime.utc(2026, 11, 17, 4);
      expect(
        item(
          deadline: now.subtract(const Duration(minutes: 1)),
          timed: true,
        ).stateAt(now),
        CalendarDeadlineState.overdue,
      );
      expect(
        item(
          deadline: now.add(const Duration(hours: 1)),
          timed: true,
        ).stateAt(now),
        CalendarDeadlineState.dueSoon,
      );
      expect(
        item(
          deadline: now.add(const Duration(days: 10)),
          timed: true,
        ).stateAt(now),
        CalendarDeadlineState.scheduled,
      );
      expect(
        item(
          deadline: now.subtract(const Duration(days: 1)),
          status: 'completed',
        ).stateAt(now),
        CalendarDeadlineState.completed,
      );
      m.month = DateTime(2026, 11);
      m.selectedDate = DateTime(2026, 11, 17);
      repo.rows = [
        item(deadline: now.subtract(const Duration(minutes: 1)), timed: true),
        item(
          id: 'soon',
          deadline: now.add(const Duration(hours: 1)),
          timed: true,
        ),
        item(id: 'done', deadline: now, status: 'completed'),
      ];
      await m.load();
      expect(m.statesFor(m.selectedDate, now: now), {
        CalendarDeadlineState.overdue,
        CalendarDeadlineState.dueSoon,
      });
      await m.completed(true);
      expect(
        m.statesFor(m.selectedDate, now: now),
        contains(CalendarDeadlineState.completed),
      );
      m.dispose();
      await repo.changes.close();
    },
  );
}

class OwnedCalendar extends SupabaseKanbanRepository {
  OwnedCalendar(super.client);
  @override
  String? get currentUserId => 'owner';
  @override
  Stream<String?> get userChanges => const Stream.empty();
}
