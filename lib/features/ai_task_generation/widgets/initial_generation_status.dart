import 'package:flutter/material.dart';
import '../../../app/router/app_router.dart';
import '../../../app/widgets/app_snack_bar.dart';
import '../view_models/initial_generation_coordinator.dart';

Future<bool?> confirmDiscardGeneration(
  BuildContext context,
) => showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Discard task plan?'),
    content: const Text(
      'This clears this local plan. A request already sent may continue processing at the provider. Plans are kept only while this app session is running.',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Keep plan'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, true),
        child: const Text('Discard'),
      ),
    ],
  ),
);

void showActiveGenerationMessage(
  BuildContext context,
  InitialGenerationCoordinator coordinator,
) {
  final operation = coordinator.plan;
  showAppSnackBar(
    context,
    'You already have a task plan in progress.',
    actionGroup: coordinator,
    action: SnackBarAction(
      label: 'Return',
      onPressed: () {
        if (context.mounted && identical(coordinator.plan, operation)) {
          AppRouter.openGeneration(context, coordinator);
        }
      },
    ),
  );
}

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
  // Projects, boards and task details isolate their Undo messages in local messengers.
  final _localHosts = Expando<({BuildContext context, int? tab})>();
  int? _tab;
  VoidCallback? showProjects;
  void registerHost(Route<dynamic> route, BuildContext context, int? tab) {
    if (_localHosts[route]?.context == context) return;
    _localHosts[route] = (context: context, tab: tab);
    changed();
  }

  BuildContext? get feedbackContext {
    final route = current;
    if (route is! ModalRoute || route is PopupRoute) return null;
    final host = _localHosts[route];
    if (host != null &&
        host.context.mounted &&
        (host.tab == null || host.tab == _tab)) {
      return host.context;
    }
    return route.subtreeContext;
  }

  bool viewingGeneration(InitialGenerationCoordinator c) {
    final page = _routes.where((r) => r is! PopupRoute).lastOrNull;
    final args = page?.settings.arguments;
    return (page?.settings.name == AppRoutes.createProject &&
            c.board == null) ||
        (page?.settings.name == AppRoutes.boardGeneration &&
            identical(args, c.board)) ||
        (args is GeneratedTaskPreviewRouteArgs &&
            identical(args.viewModel, c.plan));
  }

  Route<dynamic>? routeForPlan(InitialGenerationCoordinator c) =>
      _routes.where((r) {
        final args = r.settings.arguments;
        return (args is GeneratedTaskPreviewRouteArgs &&
                identical(args.viewModel, c.plan)) ||
            (r.settings.name == AppRoutes.boardGeneration &&
                identical(args, c.board));
      }).lastOrNull;
  bool get containsCreation =>
      _routes.any((r) => r.settings.name == AppRoutes.createProject);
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
    if (_tab == index && rootHasNavigation && rootHasAction == action) return;
    _tab = index;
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

/// Exposes the existing route-local messenger to app-level generation feedback.
class GenerationFeedbackMessenger extends StatelessWidget {
  const GenerationFeedbackMessenger({super.key, required this.child, this.tab});
  final Widget child;
  final int? tab;

  @override
  Widget build(BuildContext context) => ScaffoldMessenger(
    child: Builder(
      builder: (context) {
        final route = ModalRoute.of(context);
        if (route != null) {
          InitialGenerationScope.navigationOf(
            context,
          )?.registerHost(route, context, tab);
        }
        return child;
      },
    ),
  );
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

class _InitialGenerationStatusState extends State<InitialGenerationStatus>
    with WidgetsBindingObserver {
  VoidCallback? _withdraw;
  GenerationFeedback? _offered;
  BuildContext? _host;
  bool _scheduled = false;
  Object? _displayedNotice;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.coordinator.addListener(_schedule);
    widget.navigation?.addListener(_schedule);
    _schedule();
  }

  @override
  void didUpdateWidget(InitialGenerationStatus old) {
    super.didUpdateWidget(old);
    if (old.coordinator != widget.coordinator ||
        old.navigation != widget.navigation) {
      old.coordinator.removeListener(_schedule);
      old.navigation?.removeListener(_schedule);
      widget.coordinator.addListener(_schedule);
      widget.navigation?.addListener(_schedule);
      _schedule();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _schedule();

  void _schedule() {
    final c = widget.coordinator;
    final event = c.feedback;
    if (event != null && widget.navigation?.viewingGeneration(c) == true) {
      c.acknowledge(event);
    }
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _syncFeedback();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _syncFeedback() {
    final c = widget.coordinator, nav = widget.navigation, event = c.feedback;
    final host = nav?.feedbackContext;
    bool relevant() =>
        mounted &&
        event != null &&
        identical(c, widget.coordinator) &&
        c.feedback == event &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        nav?.feedbackContext == host &&
        nav?.viewingGeneration(c) == false;
    if (_withdraw != null &&
        (_offered != event || _host != host || !relevant())) {
      _withdraw!();
      _withdraw = null;
    }
    if (event == null ||
        host == null ||
        _withdraw != null ||
        c.feedbackHandled ||
        !relevant()) {
      return;
    }
    final route = nav!.current;
    if (route is TransitionRoute &&
        (route.animation?.isAnimating == true ||
            route.secondaryAnimation?.isAnimating == true)) {
      _schedule();
      return;
    }
    final ready = event.error == null;
    _host = host;
    _offered = event;
    final notice = Object();
    _withdraw = suggestAppSnackBar(
      host,
      event.error ?? 'Your task plan is ready.',
      actionGroup: c,
      stillRelevant: relevant,
      onShowing: () {
        if (mounted) setState(() => _displayedNotice = notice);
      },
      onClosed: () {
        if (mounted && identical(_displayedNotice, notice)) {
          setState(() => _displayedNotice = null);
        }
      },
      onVisible: () {
        if (relevant()) c.acknowledge(event);
      },
      action: SnackBarAction(
        label: ready ? 'Review' : 'Retry',
        onPressed: () {
          if (!relevant()) return;
          if (ready) {
            AppRouter.openGeneration(host, c);
          } else {
            c.retry();
          }
        },
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.coordinator.removeListener(_schedule);
    widget.navigation?.removeListener(_schedule);
    final withdraw = _withdraw;
    // The messenger can be unmounting with the app.
    if (withdraw != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => withdraw());
    }
    super.dispose();
  }

  bool opening = false;
  Future<void> open() async {
    final c = widget.coordinator, context = widget.navigatorKey.currentContext;
    final nav = widget.navigation;
    if (opening ||
        !c.visible ||
        context == null ||
        (nav?.viewingGeneration(c) ?? c.createOpen)) {
      return;
    }
    setState(() => opening = true);
    // Route identity guards subsequent taps once the navigator has built its new page.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => opening = false);
    });
    await AppRouter.openGeneration(context, c, navigation: nav);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.coordinator,
      if (widget.navigation != null) widget.navigation!,
    ]),
    builder: (context, _) {
      final c = widget.coordinator, m = c.plan;
      final media = MediaQuery.of(context);
      if (!c.visible ||
          (widget.navigation?.viewingGeneration(c) ?? c.createOpen) ||
          _displayedNotice != null ||
          m == null ||
          media.viewInsets.bottom > 0 ||
          widget.navigation?.hidden == true) {
        return const SizedBox.shrink();
      }
      final generating = m.isGeneratingTasks, ready = m.hasDraft;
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
            onTap: opening ? null : open,
            enabled: !opening,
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
                  onTap: opening ? null : open,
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
