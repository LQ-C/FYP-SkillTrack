import '../../../app/app_theme.dart';
import 'dart:math' as math;
import '../../kanban/utils/kanban_colors.dart';
import '../../kanban/models/kanban_status.dart';
import 'package:flutter/material.dart';
import '../../../app/router/app_router.dart';
import '../../../app/widgets/app_content.dart';
import '../../../core/utils/date_formatter.dart';
import '../viewmodels/task_calendar_view_model.dart';
import '../models/calendar_task.dart';

class TaskCalendarScreen extends StatefulWidget {
  const TaskCalendarScreen({super.key, required this.viewModel});
  final TaskCalendarViewModel viewModel;
  @override
  State<TaskCalendarScreen> createState() => _TaskCalendarScreenState();
}

class _TaskCalendarScreenState extends State<TaskCalendarScreen> {
  TaskCalendarViewModel get model => widget.viewModel;
  bool opening = false;
  late final PageController _months;
  bool _animatingMonth = false;
  bool _jumpWhenAttached = false;
  int _pageFor(DateTime month) => (month.year - 1) * 12 + month.month - 1;
  DateTime _monthFor(int page) => DateTime(page ~/ 12 + 1, page % 12 + 1);
  void _monthChanged(int page) {
    final date = _monthFor(page);
    final delta =
        (date.year - model.month.year) * 12 + date.month - model.month.month;
    if (delta != 0) model.changeMonth(delta);
  }

  Future<void> _stepMonth(int offset) async {
    if (_animatingMonth || !_months.hasClients || !model.active) return;
    final target =
        (_months.page ?? _pageFor(model.month).toDouble()).round() + offset;
    if (target < 0 || target >= 9999 * 12) return;
    final duration = AppTheme.motionDuration(context, AppTheme.contentDuration);
    if (duration == Duration.zero) {
      _months.jumpToPage(target);
      return;
    }
    setState(() => _animatingMonth = true);
    try {
      await _months.animateToPage(
        target,
        duration: duration,
        curve: AppTheme.transitionCurve,
      );
    } finally {
      if (mounted) setState(() => _animatingMonth = false);
    }
  }

  void _today() {
    if (!model.active) return;
    if (_months.hasClients) {
      _months.jumpToPage(_pageFor(DateFormatter.today()));
    } else {
      _jumpWhenAttached = true;
    }
    model.today();
  }

  double _cellHeight(BuildContext context) =>
      math.max(60.0, MediaQuery.textScalerOf(context).scale(14) * 3 + 20);
  Widget _monthGrid(BuildContext context) {
    if (_jumpWhenAttached) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _months.hasClients && _jumpWhenAttached) {
          _jumpWhenAttached = false;
          _months.jumpToPage(_pageFor(model.month));
        }
      });
    }
    final labelStyle = Theme.of(context).textTheme.labelSmall;
    final weekHeight =
        MediaQuery.textScalerOf(context).scale(labelStyle?.fontSize ?? 11) *
            1.8 +
        16;
    return SizedBox(
      height: weekHeight + 6 * _cellHeight(context),
      child: PageView.builder(
        key: const Key('calendar-month-swipe'),
        controller: _months,
        itemCount: 9999 * 12,
        onPageChanged: _monthChanged,
        itemBuilder: (context, index) {
          final month = _monthFor(index),
              days = TaskCalendarViewModel.daysForMonth(_monthFor(index));
          return Table(
            key: ValueKey('calendar-grid-${month.year}-${month.month}'),
            children: [
              TableRow(
                children: [
                  for (final label in ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
                    SizedBox(
                      height: weekHeight,
                      child: Center(child: Text(label, style: labelStyle)),
                    ),
                ],
              ),
              for (var row = 0; row < 6; row++)
                TableRow(
                  children: [
                    for (final date in days.skip(row * 7).take(7))
                      _day(context, date, month),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }

  Color _color(BuildContext context, CalendarDeadlineState state) =>
      switch (state) {
        CalendarDeadlineState.overdue => Theme.of(context).colorScheme.error,
        CalendarDeadlineState.dueSoon => KanbanColors.status(
          KanbanStatus.inProgress,
        ),
        CalendarDeadlineState.completed => KanbanColors.status(
          KanbanStatus.completed,
        ),
        CalendarDeadlineState.scheduled => Theme.of(
          context,
        ).colorScheme.primary,
      };
  Widget _badge(BuildContext context, CalendarDeadlineState state) {
    final color = _color(context, state);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .09),
        border: Border.all(color: color.withValues(alpha: .3)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            switch (state) {
              CalendarDeadlineState.overdue => Icons.error_outline,
              CalendarDeadlineState.dueSoon => Icons.schedule,
              CalendarDeadlineState.completed => Icons.check_circle_outline,
              CalendarDeadlineState.scheduled => Icons.event_outlined,
            },
            color: color,
            size: 16,
          ),
          const SizedBox(width: 4),
          Text(
            state.label,
            style: TextStyle(color: color, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _months = PageController(initialPage: _pageFor(model.month));
    model.initialize();
  }

  @override
  void dispose() {
    _months.dispose();
    model.dispose();
    super.dispose();
  }

  Future<void> open(CalendarTask item) async {
    if (opening || !model.active) return;
    setState(() => opening = true);
    try {
      await AppRouter.taskDetails(
        context,
        TaskDetailsRouteArgs(
          projectId: item.projectId,
          boardId: item.task.boardId,
          projectName: item.projectName,
          taskId: item.task.id,
        ),
      );
      if (mounted && model.active) await model.refresh();
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final theme = Theme.of(context), colors = Theme.of(context).colorScheme;
      final locale = MaterialLocalizations.of(context);
      final tasks = model.tasksFor(model.selectedDate);
      return Scaffold(
        appBar: AppBar(
          title: const Text('Task Calendar'),
          actions: [
            TextButton(
              onPressed: model.active ? _today : null,
              child: const Text('Today'),
            ),
          ],
        ),
        body: !model.active
            ? const Center(child: Text('Sign in to view your task calendar.'))
            : RefreshIndicator(
                onRefresh: model.refresh,
                child: AppContent(
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    children: [
                      DropdownButtonFormField<String>(
                        key: ValueKey(model.projectId),
                        initialValue: model.projectId,
                        isExpanded: true,
                        isDense: false,
                        itemHeight: null,
                        menuMaxHeight: 320,
                        hint: const Text('All Projects'),
                        decoration: const InputDecoration(labelText: 'Project'),
                        items: [
                          const DropdownMenuItem<String>(
                            value: null,
                            child: Text('All Projects'),
                          ),
                          for (final p in model.projects)
                            DropdownMenuItem(
                              value: p.id,
                              child: Text(
                                p.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: model.filterProject,
                      ),
                      if (model.loadingProjects)
                        const LinearProgressIndicator(minHeight: 2),
                      if (model.projectsError != null)
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(model.projectsError!),
                            TextButton(
                              onPressed: model.loadProjects,
                              child: const Text('Retry projects'),
                            ),
                          ],
                        ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Show Completed'),
                        value: model.showCompleted,
                        onChanged: model.completed,
                      ),
                      if (model.loading)
                        const LinearProgressIndicator(minHeight: 2),
                      Card(
                        key: const Key('calendar-month-card'),
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Column(
                            children: [
                              SizedBox(
                                height: math.max(
                                  48,
                                  MediaQuery.textScalerOf(context).scale(
                                        theme.textTheme.titleMedium?.fontSize ??
                                            16,
                                      ) *
                                      2.8,
                                ),
                                child: Row(
                                  children: [
                                    IconButton(
                                      tooltip: 'Previous month',
                                      onPressed: _animatingMonth
                                          ? null
                                          : () => _stepMonth(-1),
                                      icon: const Icon(Icons.chevron_left),
                                    ),
                                    Expanded(
                                      child: Text(
                                        locale.formatMonthYear(model.month),
                                        textAlign: TextAlign.center,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleMedium,
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Next month',
                                      onPressed: _animatingMonth
                                          ? null
                                          : () => _stepMonth(1),
                                      icon: const Icon(Icons.chevron_right),
                                    ),
                                  ],
                                ),
                              ),
                              _monthGrid(context),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        key: const Key('calendar-deadline-legend'),
                        spacing: 12,
                        runSpacing: 6,
                        children: [
                          for (final state in CalendarDeadlineState.values)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: _color(context, state),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  state.label,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                        ],
                      ),
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text(
                          'Due soon: today and the next 3 days. Swipe left or right to change month.',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        locale.formatFullDate(model.selectedDate),
                        style: theme.textTheme.titleMedium,
                      ),

                      if (model.error != null)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              model.error!,
                              style: TextStyle(color: colors.error),
                            ),
                            TextButton(
                              onPressed: model.loading ? null : model.load,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      if (!model.loading &&
                          model.error == null &&
                          tasks.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 24),
                          child: Text('No tasks due on this date.'),
                        ),
                      for (final item in tasks)
                        Card(
                          child: ListTile(
                            onTap: opening ? null : () => open(item),
                            title: Text(item.task.title),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(item.projectName),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  children: [
                                    Text(item.task.priority.label),
                                    Text(item.task.status.label),
                                    if (item.task.hasDeadlineTime)
                                      Text(
                                        '${locale.formatTimeOfDay(TimeOfDay.fromDateTime(DateFormatter.malaysiaTime(item.task.deadline!)))} MYT',
                                      )
                                    else
                                      const Text('All day'),
                                    _badge(
                                      context,
                                      item.stateAt(DateTime.now()),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            trailing: const Icon(Icons.chevron_right),
                          ),
                        ),
                      const SizedBox(height: 64),
                    ],
                  ),
                ),
              ),
      );
    },
  );
  Widget _day(BuildContext context, DateTime date, DateTime month) {
    final colors = Theme.of(context).colorScheme;
    final selected = date == model.selectedDate,
        today = date == DateFormatter.today(),
        states = model.statesFor(date);
    final hasTasks = states.isNotEmpty;
    final cellHeight = _cellHeight(context);
    return Semantics(
      label:
          '${MaterialLocalizations.of(context).formatFullDate(date)}${today ? ', today' : ''}${hasTasks ? ', ${states.map((s) => s.label).join(', ')} tasks' : ''}',
      selected: selected,
      button: true,
      child: SizedBox(
        height: cellHeight,
        child: Padding(
          padding: const EdgeInsets.all(1),
          child: TextButton(
            key: ValueKey(
              'calendar-day-${date.year}-${date.month}-${date.day}',
            ),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 1),
              foregroundColor: selected
                  ? colors.onPrimary
                  : date.month == month.month
                  ? colors.onSurface
                  : colors.onSurfaceVariant,
              backgroundColor: selected
                  ? colors.primary
                  : today
                  ? colors.primaryContainer
                  : null,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: today
                    ? BorderSide(color: colors.primary, width: 1.5)
                    : !selected &&
                          states.contains(CalendarDeadlineState.overdue)
                    ? BorderSide(color: colors.error.withValues(alpha: .45))
                    : BorderSide.none,
              ),
            ),
            onPressed: () => model.selectDate(date),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${date.day}',
                  style: const TextStyle(fontSize: 14, height: 1.2),
                ),
                const SizedBox(height: 3),
                Container(
                  height: 12,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 3,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: hasTasks ? Colors.white : null,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final state in states)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 1),
                          child: Container(
                            key: ValueKey(
                              'calendar-dot-${date.year}-${date.month}-${date.day}-${state.name}',
                            ),
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _color(context, state),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
