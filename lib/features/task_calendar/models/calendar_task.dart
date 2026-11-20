import '../../../core/utils/date_formatter.dart';
import '../../kanban/models/kanban_task.dart';

enum CalendarDeadlineState {
  overdue('Overdue'),
  dueSoon('Due soon'),
  scheduled('Scheduled'),
  completed('Completed');

  const CalendarDeadlineState(this.label);
  final String label;
}

/// Calendar summaries reuse task deadline/overdue semantics without child data.
class CalendarTask {
  const CalendarTask({
    required this.task,
    required this.projectId,
    required this.projectName,
  });
  final KanbanTask task;
  final String projectId, projectName;
  DateTime get day =>
      DateFormatter.dateOnly(DateFormatter.malaysiaTime(task.deadline!));
  CalendarDeadlineState stateAt(DateTime now) {
    if (task.isCompleted) return CalendarDeadlineState.completed;
    if (task.isOverdueAt(now)) return CalendarDeadlineState.overdue;
    if (task.isDueSoonAt(now)) return CalendarDeadlineState.dueSoon;
    return CalendarDeadlineState.scheduled;
  }

  factory CalendarTask.fromMap(Map<String, dynamic> row) {
    final board = Map<String, dynamic>.from(row['kanban_boards'] as Map);
    final project = Map<String, dynamic>.from(board['projects'] as Map);
    return CalendarTask(
      task: KanbanTask.fromMap(row),
      projectId: project['id'] as String,
      projectName: project['name'] as String,
    );
  }
}
