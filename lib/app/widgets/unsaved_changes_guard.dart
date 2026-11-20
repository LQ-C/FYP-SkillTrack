import 'package:flutter/material.dart';

/// System Back, barrier dismissal and the form's maybePop buttons share one decision.
class UnsavedChangesGuard extends StatefulWidget {
  const UnsavedChangesGuard({
    super.key,
    required this.dirty,
    this.blocked,
    this.changes,
    required this.child,
    this.onExit,
  });
  final bool Function() dirty;
  final bool Function()? blocked;
  final Listenable? changes;
  final Widget child;
  final VoidCallback? onExit;

  static Future<bool?> confirm(BuildContext context) => showDialog<bool>(
    context: context,
    useRootNavigator: false,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Discard changes?'),
      content: const Text(
        'You have unsaved changes. Leaving will discard them.',
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (ModalRoute.of(context)!.isCurrent) {
              Navigator.pop(context, false);
            }
          },
          child: const Text('Keep editing'),
        ),
        TextButton(
          onPressed: () {
            if (ModalRoute.of(context)!.isCurrent) Navigator.pop(context, true);
          },
          child: const Text('Discard'),
        ),
      ],
    ),
  );

  static void back(BuildContext context) {
    final route = ModalRoute.of(context);
    if (route == null || !route.isCurrent) return;
    final guard = _guards[route];
    if (guard?.blocked == true) return;
    if (guard != null && guard.widget.dirty()) {
      guard.discardForNavigation();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  // Notification navigation may unwind multiple forms, including a nested editor.
  static final _guards = Expando<_UnsavedChangesGuardState>();

  static Future<void> returnTo(
    NavigatorState navigator,
    RoutePredicate target,
  ) async {
    while (navigator.mounted) {
      Route<dynamic>? form;
      navigator.popUntil((route) {
        if (target(route) || route.isFirst) return true;
        if (_guards[route] != null &&
            route.popDisposition == RoutePopDisposition.doNotPop) {
          form = route;
          return true;
        }
        return false;
      });
      final route = form;
      if (route == null || !await _guards[route]!.discardForNavigation()) {
        return;
      }
    }
  }

  @override
  State<UnsavedChangesGuard> createState() => _UnsavedChangesGuardState();
}

class _UnsavedChangesGuardState extends State<UnsavedChangesGuard> {
  bool asking = false;
  bool get blocked => widget.blocked?.call() ?? false;
  ModalRoute<dynamic>? registeredRoute;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    registeredRoute = route;
    if (route != null) UnsavedChangesGuard._guards[route] = this;
  }

  @override
  void dispose() {
    final route = registeredRoute;
    if (route != null && identical(UnsavedChangesGuard._guards[route], this)) {
      UnsavedChangesGuard._guards[route] = null;
    }
    super.dispose();
  }

  Future<void> handleBack(bool popped, Object? result) async {
    if (popped) {
      widget.onExit?.call();
      return;
    }
    await discardForNavigation(result);
  }

  Future<bool> discardForNavigation([Object? result]) async {
    final route = ModalRoute.of(context);
    if (asking || blocked || !widget.dirty() || route?.isCurrent != true) {
      return false;
    }
    asking = true;
    try {
      final discard = await UnsavedChangesGuard.confirm(context);
      if (mounted && discard == true && !blocked && route!.isCurrent) {
        Navigator.of(context).pop(result);
        return true;
      }
      return false;
    } finally {
      asking = false;
    }
  }

  Widget scope() => PopScope<Object?>(
    canPop: !blocked && !widget.dirty(),
    onPopInvokedWithResult: handleBack,
    child: widget.child,
  );

  @override
  Widget build(BuildContext context) => widget.changes == null
      ? scope()
      : ListenableBuilder(
          listenable: widget.changes!,
          builder: (_, _) => scope(),
        );
}
