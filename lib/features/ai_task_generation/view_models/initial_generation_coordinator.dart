import 'dart:async';
import '../../kanban/repositories/kanban_repository.dart';
import 'append_task_generation_view_model.dart';
import 'generated_task_preview_state.dart';
import 'package:flutter/foundation.dart';
import '../../projects/repositories/project_repository.dart';
import '../../projects/viewmodels/create_project_view_model.dart';
import '../repositories/ai_task_generation_repository.dart';

typedef GenerationFeedback = ({int attempt, String? error});

/// Owns the active in-memory generation operation for this signed-in session.
class InitialGenerationCoordinator extends ChangeNotifier {
  InitialGenerationCoordinator(this.projects, this.generator, {this.tasks})
    : _owner = projects.currentUserId {
    if (projects is ProjectSessionSource) {
      _session = (projects as ProjectSessionSource).userChanges.listen(
        (_) => syncSession(),
      );
    }
  }
  StreamSubscription<String?>? _session;
  final ProjectRepository projects;
  final TaskGenerationRepository? generator;
  final KanbanRepository? tasks;
  AppendTaskGenerationViewModel? _board;
  AppendTaskGenerationViewModel? get board => _board;
  GeneratedTaskPreviewState? get plan => _board ?? _model;
  String? _constraints, _replacementFeedback;
  bool _boardStarted = false;
  ({String boardId, int sequence, String? message})? lastBoardSave;
  bool get _failed =>
      visible &&
      !plan!.hasDraft &&
      !plan!.isGeneratingTasks &&
      plan!.errorMessage != null;
  bool get reserved => (_board != null || visible) && !_failed;
  bool get boardBlocksCreation => _board != null && reserved;

  bool _allowInitial() {
    if (!active || boardBlocksCreation) return false;
    if (_board != null) _clearBoard();
    return true;
  }

  bool get canGenerateForBoard => tasks != null && generator != null && active;

  AppendTaskGenerationViewModel? prepareBoard(
    String projectId,
    String boardId,
  ) {
    syncSession();
    if (!canGenerateForBoard || reserved) return null;
    if (_board != null) _clearBoard();
    final m = AppendTaskGenerationViewModel(
      projectId: projectId,
      boardId: boardId,
      projectRepository: projects,
      taskRepository: tasks!,
      generationRepository: generator!,
    );
    _board = m..addListener(_changed);
    notifyListeners();
    return m;
  }

  bool startBoard(
    AppendTaskGenerationViewModel m,
    String constraints,
    String? feedback,
  ) {
    if (!active || !identical(_board, m) || _boardStarted) return false;
    _model?.forgetFailedGeneration();
    _constraints = constraints;
    _replacementFeedback = feedback;
    _boardStarted = true;
    unawaited(retry());
    return true;
  }

  void releasePreparation(AppendTaskGenerationViewModel m) {
    if (!_boardStarted && identical(_board, m)) finishBoard(m);
  }

  void finishBoard(AppendTaskGenerationViewModel m) {
    if (!identical(_board, m) ||
        m.isConfirmingGeneratedTasks ||
        m.isRevisingGeneratedTasks) {
      return;
    }
    if (m.saved && active) {
      lastBoardSave = (
        boardId: m.boardId,
        sequence: (lastBoardSave?.sequence ?? 0) + 1,
        message: m.feedbackMessage,
      );
    }
    _clearBoard();
    notifyListeners();
  }

  void _clearBoard() {
    _board?.removeListener(_changed);
    _board?.dispose();
    _board = null;
    _boardStarted = false;
    _constraints = _replacementFeedback = null;
    _feedback = null;
    _wasGenerating = false;
  }

  String? _owner;
  CreateProjectViewModel? _model;
  bool createOpen = false;
  bool _disposed = false;
  void screenClosed({required CreateProjectViewModel model}) {
    if (_disposed || !identical(model, _model)) return;
    createOpen = false;
    if (!model.hasGenerationAttempt && !model.isSaving) {
      _clearInitial();
    }
    Future.microtask(() {
      if (!_disposed) notifyListeners();
    });
  }

  CreateProjectViewModel? get model => _model;
  bool get active =>
      !_disposed && _owner != null && projects.currentUserId == _owner;
  bool get visible =>
      active &&
      (_board != null
          ? _boardStarted
          : _model != null &&
                _model!.hasGenerationAttempt &&
                _model!.confirmedProject == null);
  CreateProjectViewModel obtain() {
    syncSession();
    if (_model?.confirmedProject != null) _clearInitial();
    return _model ??= (CreateProjectViewModel(
      projects,
      generationRepository: generator,
      canStartGeneration: _allowInitial,
    )..addListener(_changed));
  }

  int _attempt = 0;
  bool _wasGenerating = false;
  GenerationFeedback? _feedback;
  bool _feedbackHandled = false;
  bool get feedbackHandled => _feedbackHandled;
  void acknowledge(GenerationFeedback event) {
    if (feedback == event) _feedbackHandled = true;
  }

  GenerationFeedback? get feedback => visible ? _feedback : null;

  void _changed() {
    final m = plan!;
    if (m is AppendTaskGenerationViewModel && m.saved) {
      // Release after the editor finishes notifying its preview listeners.
      scheduleMicrotask(() {
        if (!_disposed) finishBoard(m);
      });
    }
    if (m.isGeneratingTasks && !_wasGenerating) {
      _attempt++;
      _feedback = null;
      _feedbackHandled = false;
    } else if (_wasGenerating && !m.isGeneratingTasks && visible) {
      _feedback = (attempt: _attempt, error: m.errorMessage);
    }
    if (!visible) _feedback = null;
    _wasGenerating = m.isGeneratingTasks;
    notifyListeners();
  }

  void syncSession() {
    if (_disposed || _owner == projects.currentUserId) return;
    _clearBoard();
    _clearInitial();
    lastBoardSave = null;
    _owner = projects.currentUserId;
    notifyListeners();
  }

  Future<void> retry() async {
    final operation = _board;
    if (operation != null) {
      if (!active ||
          !_boardStarted ||
          operation.isGeneratingTasks ||
          operation.hasDraft) {
        return;
      }
      await operation.generateMoreTasks(
        constraints: _constraints,
        replacementFeedback: _replacementFeedback,
      );
      return;
    }
    final current = _model;
    if (!active || current == null || current.isGeneratingTasks) return;
    await current.generateTaskPreview(
      name: current.draftName,
      description: current.draftDescription,
      constraints: current.draftConstraints,
    );
  }

  bool discard() {
    if (_board != null) {
      if (_board!.isConfirmingGeneratedTasks ||
          _board!.isRevisingGeneratedTasks ||
          _board!.hasPendingSave) {
        return false;
      }
      finishBoard(_board!);
      return true;
    }
    if (_model?.isSaving == true ||
        _model?.hasPendingConfirmation == true ||
        createOpen) {
      return false;
    }
    _clearInitial();
    notifyListeners();
    return true;
  }

  void _clearInitial() {
    createOpen = false;
    if (_board == null) {
      _feedback = null;
      _wasGenerating = false;
    }
    _model?.removeListener(_changed);
    _model?.dispose();
    _model = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _session?.cancel();
    _clearBoard();
    _clearInitial();
    super.dispose();
  }
}
