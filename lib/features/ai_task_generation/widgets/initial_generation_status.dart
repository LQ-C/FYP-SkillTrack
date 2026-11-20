import 'package:flutter/material.dart';
import '../../../app/router/app_router.dart';
import '../view_models/initial_generation_coordinator.dart';

class InitialGenerationScope extends InheritedWidget {
  const InitialGenerationScope({
    super.key,
    required this.coordinator,
    this.navigation,
    required super.child,
  });
  final InitialGenerationCoordinator coordinator;
  final GenerationStatusNavigation? navigation;
  static InitialGenerationCoordinator? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<InitialGenerationScope>()
      ?.coordinator;
  static GenerationStatusNavigation? navigationOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<InitialGenerationScope>()
          ?.navigation;
  @override
  bool updateShouldNotify(InitialGenerationScope oldWidget) =>
      oldWidget.coordinator != coordinator ||
      oldWidget.navigation != navigation;
}

/// Presentation-only route/tab placement; owns no generation state.
class GenerationStatusNavigation extends NavigatorObserver with ChangeNotifier {
  final _routes = <Route<dynamic>>[];
  bool rootHasNavigation = true, rootHasAction = true;
  Route<dynamic>? get current => _routes.lastOrNull;
  bool get hidden =>
      current is PopupRoute ||
      current?.settings.name == AppRoutes.generatedTaskPreview ||
      current?.settings.name == AppRoutes.createTask ||
      current?.settings.name == AppRoutes.editProject;
  double get reservedBottom {
    if (_routes.length <= 1) {
      return (rootHasNavigation ? 80 : 0) + (rootHasAction ? 72 : 0);
    }
    final name = current?.settings.name;
    return name == AppRoutes.kanbanBoard || name == '/marketplace/library'
        ? 72
        : 0;
  }

  void shellTab(int index) {
    final action = index == 3 || index == 2;
    if (rootHasNavigation && rootHasAction == action) return;
    rootHasNavigation = true;
    rootHasAction = action;
    // Shell selection can occur while its widgets are building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed) notifyListeners();
    });
  }

  bool _disposed = false;
  void changed() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!_disposed) notifyListeners();
  });
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.add(route);
    changed();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    changed();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    changed();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (index >= 0) {
      if (newRoute == null) {
        _routes.removeAt(index);
      } else {
        _routes[index] = newRoute;
      }
    }
    changed();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// One app-level floating control; no text or top-of-screen layout reservation.
class InitialGenerationStatus extends StatefulWidget {
  const InitialGenerationStatus({
    super.key,
    required this.coordinator,
    required this.navigatorKey,
    this.navigation,
  });
  final InitialGenerationCoordinator coordinator;
  final GlobalKey<NavigatorState> navigatorKey;
  final GenerationStatusNavigation? navigation;
  @override
  State<InitialGenerationStatus> createState() =>
      _InitialGenerationStatusState();
}

class _InitialGenerationStatusState extends State<InitialGenerationStatus> {
  bool opening = false;
  Future<void> open() async {
    final c = widget.coordinator, context = widget.navigatorKey.currentContext;
    if (opening || c.createOpen || !c.visible || context == null) return;
    setState(() => opening = true);
    try {
      final m = c.model!;
      if (m.pendingGeneratedTasks.isNotEmpty) {
        await AppRouter.generatedTaskPreview(context, m);
      } else {
        await AppRouter.createProject(context);
      }
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.coordinator,
      if (widget.navigation != null) widget.navigation!,
    ]),
    builder: (context, _) {
      final c = widget.coordinator, m = c.model;
      final media = MediaQuery.of(context);
      if (!c.visible ||
          m == null ||
          media.viewInsets.bottom > 0 ||
          widget.navigation?.hidden == true) {
        return const SizedBox.shrink();
      }
      final generating = m.isGeneratingTasks,
          ready = m.pendingGeneratedTasks.isNotEmpty;
      final label = generating
          ? 'Generating tasks. Return to your plan'
          : ready
          ? 'Your plan is ready. Review tasks'
          : 'Task generation failed. Open retry options';
      final colors = Theme.of(context).colorScheme;
      return Align(
        alignment: Alignment.bottomRight,
        child: Padding(
          padding: EdgeInsets.only(
            right: 16 + media.padding.right,
            bottom:
                16 +
                media.padding.bottom +
                (widget.navigation?.reservedBottom ?? 0),
          ),
          child: Semantics(
            label: label,
            onTap: opening || c.createOpen ? null : open,
            enabled: !opening && !c.createOpen,
            button: true,
            liveRegion: true,
            excludeSemantics: true,
            child: Tooltip(
              message: label,
              child: Material(
                color: Colors.white,
                elevation: 3,
                shadowColor: colors.primary.withValues(alpha: .18),
                shape: CircleBorder(
                  side: BorderSide(
                    color: colors.primary.withValues(alpha: .18),
                  ),
                ),
                child: InkWell(
                  onTap: opening || c.createOpen ? null : open,
                  customBorder: const CircleBorder(),
                  child: SizedBox(
                    key: const Key('initial-generation-status-button'),
                    width: 48,
                    height: 48,
                    child: Center(
                      child: generating
                          ? SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.3,
                                color: colors.primary,
                              ),
                            )
                          : Icon(
                              ready
                                  ? Icons.check_rounded
                                  : Icons.error_outline_rounded,
                              color: colors.primary,
                              size: 25,
                            ),
                    ),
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
