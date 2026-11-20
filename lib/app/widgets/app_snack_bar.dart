import 'package:flutter/material.dart';

enum SnackTone { info, success, error }

typedef _Notice = ({
  BuildContext source,
  String message,
  SnackTone tone,
  SnackBar bar,
  Object? group,
  bool Function()? stillRelevant,
});

final _queues = Expando<_SnackQueue>();

/// Supply an actionGroup when a newer operation supersedes an older callback.
void showAppSnackBar(
  BuildContext context,
  String message, {
  SnackTone tone = SnackTone.info,
  SnackBarAction? action,
  Object? actionGroup,
}) {
  _show(context, message, tone: tone, action: action, actionGroup: actionGroup);
}

/// A route-owned suggestion yields to all regular feedback. The caller can
/// withdraw it without dismissing another message on the messenger.
VoidCallback suggestAppSnackBar(
  BuildContext context,
  String message, {
  required SnackBarAction action,
  required bool Function() stillRelevant,
  required VoidCallback onVisible,
}) => _show(
  context,
  message,
  tone: SnackTone.info,
  action: action,
  stillRelevant: stillRelevant,
  onVisible: onVisible,
);

VoidCallback _show(
  BuildContext context,
  String message, {
  required SnackTone tone,
  SnackBarAction? action,
  Object? actionGroup,
  bool Function()? stillRelevant,
  VoidCallback? onVisible,
}) {
  final messenger = ScaffoldMessenger.of(context);
  final queue = _queues[messenger] ??= _SnackQueue();
  final colors = Theme.of(context).colorScheme;
  final bar = SnackBar(
    duration: const Duration(seconds: 5),
    persist: action != null && MediaQuery.accessibleNavigationOf(context),
    behavior: SnackBarBehavior.floating,
    dismissDirection: DismissDirection.down,
    action: action,
    onVisible: onVisible,
    content: Row(
      children: [
        ExcludeSemantics(
          child: Icon(
            switch (tone) {
              SnackTone.info => Icons.info_outline,
              SnackTone.success => Icons.check_circle_outline,
              SnackTone.error => Icons.error_outline,
            },
            size: 20,
            color: colors.inversePrimary,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(message)),
      ],
    ),
  );
  final _Notice notice = (
    source: context,
    message: message,
    tone: tone,
    bar: bar,
    group: actionGroup,
    stillRelevant: stillRelevant,
  );
  queue.add(messenger, notice);
  return () {
    if (identical(queue.suggestion?.bar, bar)) queue.suggestion = null;
    if (messenger.mounted && identical(queue.current?.bar, bar)) {
      messenger.removeCurrentSnackBar();
    }
  };
}

class _SnackQueue {
  _Notice? current;
  _Notice? suggestion;
  final pending = <_Notice>[];

  void add(ScaffoldMessengerState messenger, _Notice next) {
    final active = current;
    if (next.stillRelevant != null && active != null) {
      suggestion = next;
      return;
    }
    final ordinary = next.bar.action == null;
    if (ordinary) {
      pending.removeWhere((n) => n.bar.action == null);
      if (active != null &&
          active.bar.action == null &&
          active.source == next.source &&
          active.message == next.message &&
          active.tone == next.tone) {
        return;
      }
    }
    bool superseded(_Notice n) => next.group != null && n.group == next.group;
    pending.removeWhere(superseded);
    if (active != null &&
        active.bar.action != null &&
        active.stillRelevant == null &&
        !superseded(active)) {
      // Independent actions keep their turn; only the latest routine update waits.
      if (ordinary) {
        pending.add(next);
      } else {
        final i = pending.indexWhere((n) => n.bar.action == null);
        pending.insert(i < 0 ? pending.length : i, next);
      }
      return;
    }
    if (active != null) messenger.removeCurrentSnackBar();
    display(messenger, next);
  }

  void display(ScaffoldMessengerState messenger, _Notice next) {
    current = next;
    messenger.showSnackBar(next.bar).closed.then((_) {
      if (current?.bar != next.bar) return;
      current = null;
      while (messenger.mounted && pending.isNotEmpty) {
        final waiting = pending.removeAt(0);
        if (waiting.source.mounted) {
          display(messenger, waiting);
          return;
        }
      }
      final hint = suggestion;
      suggestion = null;
      if (messenger.mounted &&
          hint != null &&
          hint.source.mounted &&
          hint.stillRelevant!()) {
        display(messenger, hint);
      }
    });
  }
}
