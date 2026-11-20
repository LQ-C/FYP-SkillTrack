import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../projects/repositories/project_repository.dart';
import '../../projects/viewmodels/create_project_view_model.dart';
import '../repositories/ai_task_generation_repository.dart';

/// In-memory initial generation only. App/session owns the existing editor VM.
class InitialGenerationCoordinator extends ChangeNotifier {
  InitialGenerationCoordinator(this.projects, this.generator)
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
  String? _owner;
  CreateProjectViewModel? _model;
  bool createOpen = false;
  bool _disposed = false;
  void screenClosed({required CreateProjectViewModel model}) {
    if (_disposed || !identical(model, _model)) return;
    createOpen = false;
    if (!model.hasGenerationAttempt && !model.isSaving) {
      _clear();
    }
    Future.microtask(() {
      if (!_disposed) notifyListeners();
    });
  }

  CreateProjectViewModel? get model => _model;
  bool get active => _owner != null && projects.currentUserId == _owner;
  bool get visible =>
      active &&
      _model != null &&
      _model!.hasGenerationAttempt &&
      _model!.confirmedProject == null;
  CreateProjectViewModel obtain() {
    syncSession();
    if (_model?.confirmedProject != null) _clear();
    return _model ??= (CreateProjectViewModel(
      projects,
      generationRepository: generator,
    )..addListener(_changed));
  }

  void _changed() => notifyListeners();
  void syncSession() {
    if (_owner == projects.currentUserId) return;
    _clear();
    _owner = projects.currentUserId;
    notifyListeners();
  }

  Future<void> retry() async {
    final current = _model;
    if (!active || current == null || current.isGeneratingTasks) return;
    await current.generateTaskPreview(
      name: current.draftName,
      description: current.draftDescription,
      constraints: current.draftConstraints,
    );
  }

  bool discard() {
    if (_model?.isSaving == true ||
        _model?.hasPendingConfirmation == true ||
        createOpen) {
      return false;
    }
    _clear();
    notifyListeners();
    return true;
  }

  void _clear() {
    _model?.removeListener(_changed);
    _model?.dispose();
    _model = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _session?.cancel();
    _clear();
    super.dispose();
  }
}
