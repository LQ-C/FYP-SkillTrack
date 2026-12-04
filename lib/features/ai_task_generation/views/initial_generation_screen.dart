import 'package:flutter/material.dart';

import '../../../app/router/app_router.dart';
import '../view_models/generated_task_preview_state.dart';
import '../view_models/initial_generation_coordinator.dart';
import '../widgets/initial_generation_status.dart';

/// The creation route owns navigation and the session coordinator owns the request.
class InitialGenerationScreen extends StatefulWidget {
  const InitialGenerationScreen({
    super.key,
    required this.coordinator,
    required this.model,
    required this.onReady,
    this.onEdit,
    this.onMinimise,
    required this.onDiscard,
  });
  final InitialGenerationCoordinator coordinator;
  final GeneratedTaskPreviewState model;
  final VoidCallback onReady, onDiscard;
  final VoidCallback? onEdit, onMinimise;

  @override
  State<InitialGenerationScreen> createState() =>
      _InitialGenerationScreenState();
}

class _InitialGenerationScreenState extends State<InitialGenerationScreen> {
  bool _leaving = false;
  bool _completedWhileCovered = false;
  ModalRoute<dynamic>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  void _observeCompletion() {
    if (widget.model.isGeneratingTasks) {
      _completedWhileCovered = false;
    } else if (widget.model.hasDraft && _route?.isCurrent == false) {
      _completedWhileCovered = true;
    }
  }

  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    widget.coordinator.addListener(_observeCompletion);
    _lifecycle = AppLifecycleListener(onResume: () => setState(() {}));
  }

  @override
  void dispose() {
    widget.coordinator.removeListener(_observeCompletion);
    _lifecycle.dispose();
    super.dispose();
  }

  void _minimise() {
    if (_leaving || ModalRoute.of(context)?.isCurrent != true) return;
    _leaving = true;
    if (widget.onMinimise != null) {
      widget.onMinimise!();
      return;
    }
    InitialGenerationScope.navigationOf(context)?.showProjects?.call();
    AppRouter.projectDashboard(context);
  }

  bool get _canReview =>
      !_leaving &&
      widget.coordinator.active &&
      identical(widget.coordinator.plan, widget.model) &&
      widget.model.hasDraft &&
      ModalRoute.of(context)?.isCurrent == true &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);

  @override
  Widget build(BuildContext context) {
    final current = ModalRoute.isCurrentOf(context) == true;
    return ListenableBuilder(
      listenable: widget.coordinator,
      builder: (context, _) {
        final model = widget.model;
        final valid =
            widget.coordinator.active &&
            identical(widget.coordinator.plan, model);
        final ready = valid && model.hasDraft;
        if (current && ready && !_completedWhileCovered) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            if (_route?.isCurrent == false) _completedWhileCovered = true;
            if (_canReview && !_completedWhileCovered) widget.onReady();
          });
        }
        final error = valid ? model.errorMessage : null;
        final theme = Theme.of(context);
        return PopScope<Object?>(
          canPop: false,
          onPopInvokedWithResult: (popped, _) {
            if (!popped) _minimise();
          },
          child: Scaffold(
            appBar: AppBar(
              leading: BackButton(onPressed: _minimise),
              actions: [
                if (valid)
                  IconButton(
                    tooltip: 'Discard task plan',
                    icon: const Icon(Icons.close),
                    onPressed: widget.onDiscard,
                  ),
              ],
            ),
            body: SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 400),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (valid && !ready && error == null)
                          CircularProgressIndicator(
                            color: theme.colorScheme.primary,
                            semanticsLabel: 'Generating tasks',
                          ),
                        if (error != null)
                          Icon(
                            Icons.error_outline,
                            color: theme.colorScheme.error,
                            size: 36,
                          ),
                        const SizedBox(height: 20),
                        Text(
                          valid
                              ? (error ??
                                    (ready
                                        ? 'Your task plan is ready.'
                                        : 'Creating your task plan…'))
                              : 'Task plan unavailable.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleLarge,
                        ),
                        const SizedBox(height: 12),
                        if (valid && !ready && error == null)
                          Text(
                            'You can explore SkillTrack while your plan is being created. Keep the app running to keep your draft.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium,
                          ),
                        const SizedBox(height: 24),
                        if (ready)
                          FilledButton(
                            onPressed: widget.onReady,
                            child: const Text('Review'),
                          ),
                        if (error != null) ...[
                          FilledButton(
                            onPressed: widget.coordinator.retry,
                            child: const Text('Retry'),
                          ),
                          if (widget.onEdit != null)
                            TextButton(
                              onPressed: widget.onEdit,
                              child: const Text('Edit project details'),
                            ),
                        ],
                        OutlinedButton(
                          onPressed: _minimise,
                          child: const Text('Minimise'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
