import '../../../app/widgets/unsaved_changes_guard.dart';
import 'package:flutter/material.dart';

import '../../../app/router/app_router.dart';

import '../models/kanban_task.dart';
import '../models/task_checklist_item.dart';
import '../viewmodels/kanban_view_model.dart';

class ChecklistSection extends StatefulWidget {
  const ChecklistSection({
    super.key,
    required this.task,
    this.input,
    required this.viewModel,
  });
  final KanbanTask task;
  final TextEditingController? input;
  final KanbanViewModel viewModel;
  @override
  State<ChecklistSection> createState() => _ChecklistSectionState();
}

class _ChecklistSectionState extends State<ChecklistSection> {
  late final _controller = widget.input ?? TextEditingController();
  bool _isEditing = false;
  @override
  void dispose() {
    if (widget.input == null) _controller.dispose();
    super.dispose();
  }

  Future<void> _edit(TaskChecklistItem item) async {
    if (_isEditing || widget.viewModel.isSaving) return;
    setState(() => _isEditing = true);
    try {
      var enteredTitle = item.title;
      var saving = false;
      String? error;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, update) => UnsavedChangesGuard(
            dirty: () => enteredTitle.trim() != item.title.trim(),
            blocked: () => saving,
            child: AlertDialog(
              title: const Text('Edit checklist item'),
              content: TextFormField(
                initialValue: item.title,
                autofocus: true,
                enabled: !saving,
                decoration: InputDecoration(errorText: error),
                onChanged: (value) => update(() => enteredTitle = value),
              ),
              actions: [
                TextButton(
                  onPressed: saving
                      ? null
                      : () => UnsavedChangesGuard.back(context),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: saving
                      ? null
                      : () async {
                          if (saving) return;
                          update(() => saving = true);
                          final ok = await widget.viewModel.updateChecklistItem(
                            item,
                            enteredTitle,
                          );
                          if (!context.mounted) return;
                          if (ok) {
                            AppRouter.back(context);
                          } else {
                            update(() {
                              saving = false;
                              error =
                                  widget.viewModel.errorMessage ??
                                  'Unable to save checklist item.';
                            });
                          }
                        },
                  child: const Text('Save'),
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _isEditing = false);
    }
  }

  Future<void> _add() async {
    if (widget.viewModel.isSaving) return;
    if (await widget.viewModel.createChecklistItem(
          widget.task.id,
          _controller.text,
        ) &&
        mounted) {
      _controller.clear();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.viewModel,
    builder: (context, child) {
      final fields = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Checklist (${widget.task.checklistCompletedCount}/${widget.task.checklistTotalCount})',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: widget.task.checklistItems.length,
            onReorder: (oldIndex, newIndex) {
              if (widget.viewModel.isSaving || _isEditing) return;
              if (newIndex > oldIndex) newIndex--;
              widget.viewModel.reorderChecklistItems(
                widget.task.id,
                oldIndex,
                newIndex,
              );
            },
            itemBuilder: (context, index) {
              final item = widget.task.checklistItems[index];
              return Row(
                key: ValueKey(item.id),
                children: [
                  Expanded(
                    child: CheckboxListTile(
                      value: item.isCompleted,
                      title: Text(
                        item.title,
                        style: TextStyle(
                          color: item.isCompleted
                              ? Theme.of(context).colorScheme.onSurfaceVariant
                              : Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                      contentPadding: EdgeInsets.zero,
                      onChanged: widget.viewModel.isSaving || _isEditing
                          ? null
                          : (_) => widget.viewModel.toggleChecklistItem(item),
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Checklist item actions',
                    enabled: !widget.viewModel.isSaving && !_isEditing,
                    onSelected: (action) => action == 'edit'
                        ? _edit(item)
                        : widget.viewModel.deleteChecklistItem(item),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'edit', child: Text('Edit')),
                      PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ],
                  ),
                  ReorderableDragStartListener(
                    index: index,
                    enabled: !widget.viewModel.isSaving && !_isEditing,
                    child: const Tooltip(
                      message: 'Drag to reorder checklist item',
                      child: SizedBox(
                        width: 44,
                        height: 48,
                        child: Icon(Icons.drag_handle),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  decoration: const InputDecoration(
                    hintText: 'Add checklist item',
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Add checklist item',
                color: Theme.of(context).colorScheme.primary,
                icon: const Icon(Icons.add),
                onPressed: widget.viewModel.isSaving ? null : _add,
              ),
            ],
          ),
        ],
      );
      if (widget.input != null) return fields;
      return UnsavedChangesGuard(
        changes: _controller,
        dirty: () => _controller.text.trim().isNotEmpty,
        blocked: () =>
            widget.viewModel.isSaving && _controller.text.trim().isNotEmpty,
        child: fields,
      );
    },
  );
}
