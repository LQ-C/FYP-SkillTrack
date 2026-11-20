import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../../core/utils/date_formatter.dart';
import '../../projects/models/learning_project.dart';
import '../../projects/repositories/project_repository.dart';
import '../repositories/task_calendar_repository.dart';
import '../models/calendar_task.dart';

class TaskCalendarViewModel extends ChangeNotifier {
  TaskCalendarViewModel(
    this.repository,
    this.projectRepository, {
    DateTime? now,
    this.timeout = const Duration(seconds: 20),
  }) : selectedDate = DateFormatter.today(now: now),
       month = DateFormatter.today(now: now),
       _owner = repository.currentUserId {
    month = DateTime(month.year, month.month);
    _session = repository.userChanges.listen((user) {
      if (user != _owner) _endSession();
    });
  }
  final TaskCalendarRepository repository;
  final ProjectRepository projectRepository;
  final Duration timeout;
  final String? _owner;
  late StreamSubscription<String?> _session;
  bool _disposed = false, _ended = false;
  bool get active =>
      !_disposed &&
      !_ended &&
      _owner != null &&
      repository.currentUserId == _owner;
  DateTime month, selectedDate;
  String? projectId, error, projectsError;
  bool showCompleted = false, loading = false, loadingProjects = false;
  final _byDay = <DateTime, List<CalendarTask>>{};
  List<LearningProject> projects = [];
  int _projectVersion = 0;
  Future<void>? _projectsPending;
  final _pending = <Object, Future<void>>{};
  static DateTime gridStart(DateTime month) {
    final first = DateTime(month.year, month.month);
    return DateTime(first.year, first.month, 1 - (first.weekday - 1));
  }

  static List<DateTime> daysForMonth(DateTime month) {
    final start = gridStart(month);
    return List.generate(
      42,
      (i) => DateTime(start.year, start.month, start.day + i),
    );
  }

  DateTime get rangeStart => gridStart(month);
  DateTime get rangeEnd =>
      DateTime(rangeStart.year, rangeStart.month, rangeStart.day + 42);
  List<DateTime> get days => daysForMonth(month);
  Set<CalendarDeadlineState> statesFor(DateTime date, {DateTime? now}) {
    final instant = now ?? DateTime.now();
    final states = tasksFor(date).map((r) => r.stateAt(instant)).toSet();
    return {
      for (final state in CalendarDeadlineState.values)
        if (states.contains(state)) state,
    };
  }

  List<CalendarTask> tasksFor(DateTime date) =>
      (!active
              ? <CalendarTask>[]
              : (_byDay[DateFormatter.dateOnly(date)] ?? <CalendarTask>[]))
          .where(
            (r) =>
                (projectId == null || r.projectId == projectId) &&
                (showCompleted || !r.task.isCompleted),
          )
          .toList();
  void selectDate(DateTime date) {
    if (!active) return;
    selectedDate = DateFormatter.dateOnly(date);
    notifyListeners();
  }

  Future<void> initialize() => Future.wait([loadProjects(), load()]);
  Future<void> loadProjects() {
    if (!active) return Future.value();
    return _projectsPending ??= _loadProjects().whenComplete(
      () => _projectsPending = null,
    );
  }

  Future<void> _loadProjects() async {
    final version = ++_projectVersion;
    loadingProjects = true;
    projectsError = null;
    notifyListeners();
    try {
      final rows = await projectRepository.getUserProjects().timeout(timeout);
      if (!active || version != _projectVersion) return;
      projects = rows
          .where((p) => p.ownerId == _owner && p.status != 'archived')
          .toList();
      if (projectId != null && !projects.any((p) => p.id == projectId)) {
        projectId = null;
        unawaited(load());
      }
    } catch (_) {
      if (active && version == _projectVersion) {
        projectsError = 'Unable to load project filters.';
      }
    } finally {
      if (active && version == _projectVersion) {
        loadingProjects = false;
        notifyListeners();
      }
    }
  }

  Future<void> load() {
    if (!active) return Future.value();
    final key = (month, projectId, showCompleted);
    final existing = _pending[key];
    if (existing != null) {
      loading = true;
      error = null;
      notifyListeners();
      return existing;
    }
    final future = _load(key);
    _pending[key] = future;
    return future.whenComplete(() {
      if (identical(_pending[key], future)) _pending.remove(key);
    });
  }

  Future<void> _load(Object key) async {
    bool current() => active && key == (month, projectId, showCompleted);
    loading = true;
    error = null;
    notifyListeners();
    try {
      final rows = await repository
          .calendarTasks(
            start: rangeStart,
            end: rangeEnd,
            projectId: projectId,
            showCompleted: showCompleted,
          )
          .timeout(timeout);
      if (!current()) return;
      _byDay.clear();
      for (final row in rows) {
        (_byDay[row.day] ??= []).add(row);
      }
    } catch (_) {
      if (current()) {
        error = 'Unable to load task deadlines. Please retry.';
      }
    } finally {
      if (current()) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> changeMonth(int offset) {
    if (!active) return Future.value();
    month = DateTime(month.year, month.month + offset);
    selectedDate = DateTime(
      month.year,
      month.month,
      selectedDate.day.clamp(1, DateTime(month.year, month.month + 1, 0).day),
    );
    return load();
  }

  Future<void> today() {
    if (!active) return Future.value();
    selectedDate = DateFormatter.today();
    month = DateTime(selectedDate.year, selectedDate.month);
    return load();
  }

  Future<void> filterProject(String? id) {
    projectId = id;
    return load();
  }

  Future<void> completed(bool value) {
    showCompleted = value;
    return load();
  }

  Future<void> refresh() => Future.wait([loadProjects(), load()]);
  void _endSession() {
    _ended = true;
    ++_projectVersion;
    _byDay.clear();
    projects = [];
    error = null;
    projectsError = null;
    loading = false;
    loadingProjects = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    ++_projectVersion;
    _session.cancel();
    super.dispose();
  }
}
