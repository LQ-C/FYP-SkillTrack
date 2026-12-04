import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../../../core/utils/date_formatter.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/errors/app_exception.dart';
import '../../../core/utils/operation_id.dart';
import '../../kanban/repositories/kanban_repository.dart';
import '../../projects/models/project_milestone.dart';
import '../../projects/repositories/project_repository.dart';
import '../models/generated_milestone_draft.dart';
import '../models/generated_task_draft.dart';
import '../models/task_generation_request.dart';
import '../repositories/ai_task_generation_repository.dart';
import 'generated_task_preview_state.dart';

class AppendTaskGenerationViewModel extends ChangeNotifier
    with GeneratedTaskPreviewEditor {
  AppendTaskGenerationViewModel({
    required this.projectId,
    required this.boardId,
    this.requestTimeout = const Duration(seconds: 120),
    required ProjectRepository projectRepository,
    required KanbanRepository taskRepository,
    required TaskGenerationRepository generationRepository,
  }) : _owner = projectRepository.currentUserId,
       _projects = projectRepository,
       _tasks = taskRepository,
       _generator = generationRepository;

  final Duration requestTimeout;
  final String? _owner;
  bool get _current =>
      !_disposed && _owner != null && _owner == _projects.currentUserId;
  @override
  bool get hasDraft => _pending != null;
  bool saved = false;
  bool get hasPendingSave => _saveDraft != null;
  final String projectId;
  final String boardId;
  final ProjectRepository _projects;
  final KanbanRepository _tasks;
  final TaskGenerationRepository _generator;
  bool _disposed = false;
  bool _isGenerating = false;
  bool _isConfirming = false;
  bool _isRevising = false;
  DateTime? _generationStartDate, _generationEndDate;
  List<ExistingTaskSummary> _existingSummaries = const [];
  List<ProjectMilestone> _existingMilestones = const [];
  @override
  Iterable<GeneratedMilestoneDraft> get existingGeneratedMilestones =>
      _existingMilestones.map(GeneratedMilestoneDraft.existing);
  List<GeneratedTaskDraft>? _pending;
  List<GeneratedTaskDraft>? _saveDraft;
  String? _saveRequestId;
  String _pendingConstraints = '';
  String? _errorMessage;
  String? _feedbackMessage;

  @override
  TaskGenerationMode get generationMode =>
      _replacement ? TaskGenerationMode.replace : TaskGenerationMode.append;
  bool _replacement = false;
  String? _replacementVersion;
  int replacementCount = 0;
  @override
  bool get canCustomizeGeneratedTasks =>
      !_disposed && !_isGenerating && _saveDraft == null;
  @override
  bool get isGeneratingTasks => _isGenerating;
  @override
  bool get isConfirmingGeneratedTasks => _isConfirming;
  @override
  bool get isRevisingGeneratedTasks => _isRevising;
  @override
  DateTime get generationStartDate => _generationStartDate!;
  @override
  DateTime get generationEndDate => _generationEndDate!;
  @override
  String? get errorMessage => _errorMessage;
  String? get feedbackMessage => _feedbackMessage;
  @override
  List<GeneratedTaskDraft> get pendingGeneratedTasks =>
      UnmodifiableListView(_pending ?? const <GeneratedTaskDraft>[]);

  Future<String?> loadGenerationConstraints() async {
    if (!_current) return null;
    if (_pending != null) return _pendingConstraints;
    try {
      final project = await _projects
          .getProject(projectId)
          .timeout(requestTimeout);
      if (!_current) return null;
      if (project == null || project.status == 'archived') {
        throw const AppException(AppErrorMessages.requestFailed);
      }
      return project.constraints ?? '';
    } catch (error) {
      if (_current) {
        _errorMessage = AppException.messageFor(error);
        notifyListeners();
      }
      return null;
    }
  }

  Future<List<GeneratedTaskDraft>?> generateMoreTasks({
    String? constraints,
    String? replacementFeedback,
  }) async {
    if (!_current || _isGenerating || _isConfirming || _isRevising) return null;
    if (_pending != null) return pendingGeneratedTasks;
    _replacement = replacementFeedback != null;
    if (_replacement &&
        (replacementFeedback!.trim().isEmpty ||
            replacementFeedback.trim().length > 1000)) {
      _errorMessage = AppErrorMessages.invalidRevisionFeedback;
      notifyListeners();
      return null;
    }
    final trimmedConstraints = constraints?.trim();
    if ((trimmedConstraints?.length ?? 0) >
        AppLimits.maxTaskGenerationConstraintsLength) {
      _errorMessage = AppErrorMessages.invalidGenerationConstraints;
      notifyListeners();
      return null;
    }
    _isGenerating = true;
    _errorMessage = null;
    _feedbackMessage = null;
    notifyListeners();
    try {
      final project = await _projects
          .getProject(projectId)
          .timeout(requestTimeout);
      if (!_current) return null;
      final activeBoard = await _projects
          .getProjectBoard(projectId)
          .timeout(requestTimeout);
      if (!_current) return null;
      if (project == null ||
          project.status == 'archived' ||
          activeBoard != boardId) {
        _errorMessage = AppErrorMessages.requestFailed;
        return null;
      }
      final requestConstraints =
          trimmedConstraints ?? project.constraints?.trim() ?? '';
      if (requestConstraints.length >
          AppLimits.maxTaskGenerationConstraintsLength) {
        throw const AppException(AppErrorMessages.invalidGenerationConstraints);
      }
      final description = project.description?.trim() ?? '';
      if (description.isEmpty) {
        _errorMessage = AppErrorMessages.projectDescriptionRequired;
        return null;
      }
      final today = DateFormatter.today();
      final projectStart = project.startDate;
      final start = projectStart != null && projectStart.isAfter(today)
          ? projectStart
          : today;
      final end =
          project.endDate ?? DateTime(start.year, start.month, start.day + 7);
      if (end.isBefore(today) || end.isBefore(start)) {
        _errorMessage = AppErrorMessages.expiredProjectDeadline;
        return null;
      }
      if (_replacement) {
        final context = await (_tasks as TaskListReplacementRepository)
            .replacementContext(boardId)
            .timeout(requestTimeout);
        if (!_current) return null;
        _replacementVersion = context['version'] as String;
        replacementCount = context['count'] as int;
      }
      final existing = await _tasks
          .getTaskSummaries(boardId)
          .timeout(requestTimeout);
      if (!_current) return null;
      final milestones = await _projects
          .getProjectMilestones(projectId)
          .timeout(requestTimeout);
      if (!_current) return null;
      final generated = await _generator
          .generate(
            title: project.name,
            description: description,
            feedback: replacementFeedback ?? '',
            constraints: requestConstraints,
            projectId: projectId,
            existingMilestones: milestones,
            startDate: start,
            endDate: end,
            mode: generationMode,
            existingTasks: existing.take(100).toList(),
          )
          .timeout(requestTimeout);
      if (!_current) return null;
      final fresh = _replacement
          ? generated
          : _withoutDuplicates(generated, existing);
      if (fresh.isEmpty) {
        _errorMessage = AppErrorMessages.noAdditionalTasks;
        return null;
      }
      _pending = List.unmodifiable(GeneratedTaskDraft.grouped(fresh));
      rememberGeneratedPreview();
      _pendingConstraints = requestConstraints;
      _generationStartDate = start;
      _generationEndDate = end;
      _existingSummaries = List.unmodifiable(existing);
      _existingMilestones = List.unmodifiable(milestones);
      return pendingGeneratedTasks;
    } catch (error) {
      if (_current) {
        _errorMessage = AppException.messageFor(
          error,
          fallback: AppErrorMessages.generateTasksFailed,
        );
      }
      return null;
    } finally {
      if (_current) {
        _isGenerating = false;
        notifyListeners();
      }
    }
  }

  @override
  Future<bool?> confirmGeneratedTasks() async {
    if (!_current ||
        _isGenerating ||
        _isConfirming ||
        _isRevising ||
        _pending == null ||
        _pending!.isEmpty) {
      return null;
    }
    final validation = GeneratedTaskDraft.validationError(
      _pending!,
      startDate: generationStartDate,
      endDate: generationEndDate,
    );
    if (validation != null) {
      _errorMessage = validation;
      notifyListeners();
      return null;
    }
    _isConfirming = true;
    _errorMessage = null;
    notifyListeners();
    try {
      if (await _projects.getProjectBoard(projectId).timeout(requestTimeout) !=
          boardId) {
        _errorMessage = AppErrorMessages.requestFailed;
        return null;
      }
      if (!_current) return null;
      var fresh = _saveDraft;
      if (fresh == null) {
        final current = await _tasks.getTaskSummaries(boardId);
        if (!_current) return null;
        fresh = _replacement
            ? _pending!
            : _withoutDuplicates(_pending!, current);
      }
      if (fresh.isEmpty) {
        _pending = null;
        _pendingConstraints = '';
        saved = true;
        _feedbackMessage = AppErrorMessages.additionalTasksAlreadyExist;
        return true;
      }
      final payload = _saveDraft ??= List.unmodifiable(
        GeneratedTaskDraft.grouped(fresh),
      );
      _saveRequestId ??= createOperationId();
      if (_replacement) {
        await (_tasks as TaskListReplacementRepository).replaceGeneratedTasks(
          boardId,
          payload,
          requestId: _saveRequestId!,
          expectedVersion: _replacementVersion!,
        );
      } else {
        await _tasks.createGeneratedTasks(
          boardId,
          payload,
          requestId: _saveRequestId,
        );
      }
      if (!_current) return null;
      _pendingConstraints = '';
      _pending = null;
      _saveDraft = null;
      _saveRequestId = null;
      saved = true;
      return true;
    } catch (_) {
      if (_current) {
        _errorMessage = _replacement
            ? AppErrorMessages.replaceTaskListFailed
            : AppErrorMessages.addGeneratedTasksFailed;
      }
      return null;
    } finally {
      if (_current) {
        _isConfirming = false;
        notifyListeners();
      }
    }
  }

  @override
  Iterable<String> get savedTaskTitles =>
      _replacement ? const [] : _existingSummaries.map((task) => task.title);

  @override
  void setGeneratedTaskPreview(
    List<GeneratedTaskDraft> tasks, {
    String? error,
  }) {
    _pending = List.unmodifiable(GeneratedTaskDraft.grouped(tasks));
    _errorMessage = error;
    notifyListeners();
  }

  @override
  Future<bool> reviseGeneratedTasks(String feedback) async {
    final text = feedback.trim();
    if (!_current ||
        _isGenerating ||
        _isConfirming ||
        _isRevising ||
        _saveDraft != null ||
        _pending == null ||
        _pending!.isEmpty) {
      return false;
    }
    if (text.isEmpty || text.length > 1000) {
      _errorMessage = AppErrorMessages.invalidRevisionFeedback;
      notifyListeners();
      return false;
    }
    final validation = GeneratedTaskDraft.validationError(
      _pending!,
      startDate: generationStartDate,
      endDate: generationEndDate,
    );
    if (validation != null) {
      _errorMessage = validation;
      notifyListeners();
      return false;
    }
    _isRevising = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final project = await _projects
          .getProject(projectId)
          .timeout(requestTimeout);
      if (!_current ||
          project == null ||
          project.status == 'archived' ||
          await _projects.getProjectBoard(projectId).timeout(requestTimeout) !=
              boardId) {
        throw const AppException(AppErrorMessages.requestFailed);
      }
      if (!_current) return false;
      final existing = await _tasks
          .getTaskSummaries(boardId)
          .timeout(requestTimeout);
      if (!_current) return false;
      final milestones = await _projects
          .getProjectMilestones(projectId)
          .timeout(requestTimeout);
      if (!_current) return false;
      final revised = await _generator
          .revise(
            title: project.name,
            description: project.description?.trim() ?? '',
            constraints: _pendingConstraints,
            projectId: projectId,
            existingMilestones: milestones,
            startDate: generationStartDate,
            endDate: generationEndDate,
            sourceMode: generationMode,
            feedback: text,
            currentDraft: _pending!,
            existingTasks: existing.take(100).toList(),
          )
          .timeout(requestTimeout);
      if (!_current) return false;
      final fresh = _replacement
          ? revised
          : _withoutDuplicates(revised, existing);
      if (fresh.isEmpty) {
        throw const AppException(AppErrorMessages.noAdditionalTasks);
      }
      final checked = GeneratedTaskDraft.grouped(fresh);
      final invalid = GeneratedTaskDraft.validationError(
        checked,
        startDate: generationStartDate,
        endDate: generationEndDate,
        existingTitles: _replacement
            ? const []
            : existing.map((task) => task.title),
      );
      if (invalid != null) throw AppException(invalid);
      _pending = List.unmodifiable(checked);
      _existingSummaries = List.unmodifiable(existing);
      _existingMilestones = List.unmodifiable(milestones);
      return true;
    } catch (error) {
      if (_current) {
        _errorMessage = AppException.messageFor(
          error,
          fallback: AppErrorMessages.generateTasksFailed,
        );
      }
      return false;
    } finally {
      if (_current) {
        _isRevising = false;
        notifyListeners();
      }
    }
  }

  static List<GeneratedTaskDraft> _withoutDuplicates(
    List<GeneratedTaskDraft> drafts,
    List<ExistingTaskSummary> existing,
  ) {
    final titles = existing
        .map((task) => normalizedTaskTitle(task.title))
        .toSet();
    return [
      for (final draft in drafts)
        if (titles.add(normalizedTaskTitle(draft.title))) draft,
    ];
  }

  @override
  void cancelGeneratedTaskPreview() {
    if (_disposed || _isConfirming || _isRevising || _pending == null) return;
    _pending = null;
    _pendingConstraints = '';
    _saveDraft = null;
    _saveRequestId = null;
    _errorMessage = null;
    notifyListeners();
  }

  void clearFeedback() {
    if (_feedbackMessage == null) return;
    _feedbackMessage = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _pending = _saveDraft = null;
    _existingSummaries = const [];
    _existingMilestones = const [];
    _pendingConstraints = '';
    _replacementVersion = _saveRequestId = null;
    super.dispose();
  }
}
