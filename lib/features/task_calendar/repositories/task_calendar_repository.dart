import '../models/calendar_task.dart';

abstract interface class TaskCalendarRepository {
  String? get currentUserId;
  Stream<String?> get userChanges;

  /// Malaysia calendar boundaries, inclusive start / exclusive end.
  Future<List<CalendarTask>> calendarTasks({
    required DateTime start,
    required DateTime end,
    String? projectId,
    bool showCompleted = false,
  });
}
