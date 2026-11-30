import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skilltrack/app/skill_track_app.dart';
import 'package:skilltrack/app/widgets/app_snack_bar.dart';
import 'package:skilltrack/app/router/app_router.dart';
import 'package:skilltrack/features/ai_task_generation/widgets/initial_generation_status.dart';
import 'package:skilltrack/features/ai_task_generation/views/generated_task_preview_screen.dart';
import 'package:skilltrack/features/projects/views/create_project_screen.dart';
import '../projects/fake_project_repository.dart';
import '../notifications/fake_notification_repository.dart';
import '../kanban/fake_repository.dart';
import 'initial_generation_session_test.dart' show prepare, generate, result;

const statusKey = Key('initial-generation-status-button');
void main() {
  const ready = 'Your task plan is ready.';
  Future<InitialGenerationStatus> start(
    WidgetTester tester,
    FakeProjectRepository p,
    FakeTaskGenerationRepository g, {
    bool shell = false,
  }) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      SkillTrackApp(
        projectRepository: p,
        kanbanRepository: FakeKanbanRepository(),
        taskGenerationRepository: g,
        notificationRepository: shell
            ? FakeNotificationRepository(currentUserId: p.userId)
            : null,
      ),
    );
    await tester.pumpAndSettle();
    return tester.widget<InitialGenerationStatus>(
      find.byType(InitialGenerationStatus),
    );
  }

  testWidgets(
    'completion while paused waits for resume and yields to other feedback',
    (tester) async {
      final p = FakeProjectRepository(),
          g = FakeTaskGenerationRepository()..pending = Completer();
      final status = await start(tester, p, g), m = status.coordinator.obtain();
      final host = tester.element(find.byKey(const Key('new-project-button')));
      showAppSnackBar(
        host,
        'Payment status',
        action: SnackBarAction(label: 'Done', onPressed: () {}),
      );
      await tester.pumpAndSettle();
      prepare(m);
      final request = generate(m);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      g.pending!.complete(result(m));
      await request;
      await tester.pump();
      expect(find.text(ready), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      final withdraw = suggestAppSnackBar(
        host,
        'Task suggestion',
        action: SnackBarAction(label: 'View resources', onPressed: () {}),
        stillRelevant: () => true,
        onVisible: () {},
      );
      expect(find.text('Payment status'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text(ready), findsOneWidget);
      withdraw();
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      expect(find.byType(GeneratedTaskPreviewScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'background ready waits for route transition; Review opens this draft once',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final p = FakeProjectRepository(),
          g = FakeTaskGenerationRepository()..pending = Completer();
      final status = await start(tester, p, g), m = status.coordinator.obtain();
      prepare(m);
      final request = generate(m);
      status.navigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Another screen')),
        ),
      );
      await tester.pump();
      g.pending!.complete(result(m));
      await request;
      await tester.pump();
      expect(find.text(ready), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('Another screen'), findsOneWidget);
      expect(find.text(ready), findsOneWidget);
      expect(find.byKey(statusKey), findsNothing);
      expect(find.text('Review').hitTestable(), findsOneWidget);
      final action = tester.widget<SnackBarAction>(find.byType(SnackBarAction));
      await tester.tap(find.text('Review'));
      action.onPressed();
      await tester.pumpAndSettle();
      expect(find.byType(GeneratedTaskPreviewScreen), findsOneWidget);
      expect(find.text('Configure SDK'), findsWidgets);
      expect(find.text(ready), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Another screen'), findsOneWidget);
      expect(find.text(ready), findsNothing);
      expect(p.stored, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Undo takes precedence; ready expires once and the checkmark stays usable',
    (tester) async {
      final p = FakeProjectRepository(),
          g = FakeTaskGenerationRepository()..pending = Completer();
      final status = await start(tester, p, g),
          c = status.coordinator,
          m = c.obtain();
      final host = tester.element(find.byKey(const Key('new-project-button')));
      var undone = false;
      showAppSnackBar(
        host,
        'Project archived',
        action: SnackBarAction(label: 'Undo', onPressed: () => undone = true),
      );
      await tester.pumpAndSettle();
      prepare(m);
      final request = generate(m);
      g.pending!.complete(result(m));
      await request;
      await tester.pumpAndSettle();
      expect(find.text(ready), findsNothing);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(undone, isTrue);
      expect(find.text(ready), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.text(ready), findsNothing);
      expect(find.byKey(statusKey), findsOneWidget);
      await tester.tap(find.byKey(statusKey));
      await tester.pumpAndSettle();
      expect(find.byType(GeneratedTaskPreviewScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'background Retry uses retained inputs once; discard and account change retract feedback',
    (tester) async {
      final p = FakeProjectRepository(),
          g = FakeTaskGenerationRepository()..fail = true;
      final status = await start(tester, p, g),
          c = status.coordinator,
          m = c.obtain();
      prepare(m);
      await generate(m);
      await tester.pumpAndSettle();
      expect(find.text(m.errorMessage!), findsOneWidget);
      final retry = tester.widget<SnackBarAction>(find.byType(SnackBarAction));
      g.fail = false;
      g.pending = Completer();
      await tester.tap(find.text('Retry'));
      retry.onPressed();
      expect(g.calls, 2);
      final drafts = result(m);
      expect(c.discard(), isTrue);
      g.pending!.complete(drafts);
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      final next = c.obtain();
      prepare(next);
      g.pending = null;
      await generate(next);
      await tester.pumpAndSettle();
      expect(find.text(ready), findsOneWidget);
      p.userId = 'other';
      c.syncSession();
      await tester.pumpAndSettle();
      expect(find.text(ready), findsNothing);
      expect(find.byKey(statusKey), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'generation retry does not interrupt a covering dialog; discarding rejects late navigation',
    (tester) async {
      final p = FakeProjectRepository(),
          g = FakeTaskGenerationRepository()..fail = true;
      final status = await start(tester, p, g),
          c = status.coordinator,
          m = c.obtain();
      prepare(m);
      await generate(m);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(statusKey));
      await tester.pumpAndSettle();
      expect(find.text(m.errorMessage!), findsOneWidget);
      g.pending = Completer();
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(g.calls, 2);
      await tester.tap(find.byTooltip('Discard task plan'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      g.pending!.complete(result(m));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Discard task plan?'), findsOneWidget);
      expect(find.byType(GeneratedTaskPreviewScreen), findsNothing);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(c.model, isNull);
      expect(find.text(ready), findsNothing);
      expect(find.byType(GeneratedTaskPreviewScreen), findsNothing);
      expect(p.stored, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'minimising after reopening from another tab selects the existing Projects tab',
    (tester) async {
      final p = FakeProjectRepository(),
          g = FakeTaskGenerationRepository()..pending = Completer();
      final status = await start(tester, p, g, shell: true),
          c = status.coordinator,
          m = c.obtain();
      prepare(m);
      final request = generate(m);
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Profile'),
        ),
      );
      await tester.pump();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        4,
      );
      await tester.tap(find.byKey(statusKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Creating your task plan…'), findsOneWidget);
      await tester.binding.handlePopRoute();
      g.pending!.complete(result(m));
      await request;
      await tester.pumpAndSettle();
      expect(status.navigatorKey.currentState!.canPop(), isFalse);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        3,
      );
      expect(find.text(ready), findsOneWidget);
      expect(find.byType(GeneratedTaskPreviewScreen), findsNothing);
      expect(g.calls, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('returning after covered completion leaves review to the user', (
    tester,
  ) async {
    final p = FakeProjectRepository(),
        g = FakeTaskGenerationRepository()..pending = Completer();
    final status = await start(tester, p, g), m = status.coordinator.obtain();
    prepare(m);
    final request = generate(m);
    await tester.pump();
    await tester.tap(find.byKey(statusKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final nav = status.navigatorKey.currentState!;
    nav.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Other page')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    g.pending!.complete(result(m));
    await request;
    await tester.pumpAndSettle();
    expect(find.text('Other page'), findsOneWidget);
    expect(find.byType(GeneratedTaskPreviewScreen), findsNothing);
    nav.pop();
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byType(GeneratedTaskPreviewScreen), findsNothing);
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    expect(find.byType(GeneratedTaskPreviewScreen), findsOneWidget);
    expect(g.calls, 1);
    expect(p.stored, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'account switch during active generation rejects its late result',
    (tester) async {
      final p = FakeProjectRepository(),
          g = FakeTaskGenerationRepository()..pending = Completer();
      final status = await start(tester, p, g),
          c = status.coordinator,
          m = c.obtain();
      prepare(m);
      final drafts = result(m), request = generate(m);
      await tester.pump();
      await tester.tap(find.byKey(statusKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      p.userId = 'another-user';
      c.syncSession();
      g.pending!.complete(drafts);
      await request;
      await tester.pumpAndSettle();
      expect(c.model, isNull);
      expect(find.text('Task plan unavailable.'), findsOneWidget);
      expect(find.byType(GeneratedTaskPreviewScreen), findsNothing);
      expect(find.text(ready), findsNothing);
      expect(find.byKey(statusKey), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('preview reached before presentation consumes the event', (
    tester,
  ) async {
    final p = FakeProjectRepository(), g = FakeTaskGenerationRepository();
    final status = await start(tester, p, g), m = status.coordinator.obtain();
    prepare(m);
    await generate(m);
    AppRouter.generatedTaskPreview(status.navigatorKey.currentContext!, m);
    await tester.pumpAndSettle();
    expect(find.byType(GeneratedTaskPreviewScreen), findsOneWidget);
    expect(find.text(ready), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(ready), findsNothing);
    expect(find.byKey(statusKey), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'single icon-only status clears New Project/navigation, hides for keyboard/dialog, ready opens review',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = FakeViewPadding(bottom: 24);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewInsets);
      final p = FakeProjectRepository(),
          g = FakeTaskGenerationRepository()..pending = Completer();
      await tester.pumpWidget(
        SkillTrackApp(
          projectRepository: p,
          kanbanRepository: FakeKanbanRepository(),
          taskGenerationRepository: g,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(statusKey), findsNothing);
      final c = tester
              .widget<InitialGenerationStatus>(
                find.byType(InitialGenerationStatus),
              )
              .coordinator,
          m = c.obtain();
      prepare(m);
      final request = generate(m);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(statusKey), findsOneWidget);
      expect(tester.getSize(find.byKey(statusKey)), const Size(48, 48));
      expect(
        find.descendant(
          of: find.byKey(statusKey),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(find.text('Generating tasks…'), findsNothing);
      final button = tester.getRect(find.byKey(statusKey));
      expect(
        button.bottom,
        lessThan(
          tester.getRect(find.byKey(const Key('new-project-button'))).top,
        ),
      );
      expect(
        button.bottom,
        lessThan(tester.getRect(find.byType(NavigationBar)).top),
      );
      expect(
        find.byTooltip('Generating tasks. Return to your plan'),
        findsOneWidget,
      );
      tester.view.viewInsets = FakeViewPadding(bottom: 300);
      await tester.pump();
      expect(find.byKey(statusKey), findsNothing);
      tester.view.resetViewInsets();
      await tester.pump();
      expect(find.byKey(statusKey), findsOneWidget);
      final context = tester.element(find.byType(NavigationBar));
      showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(content: Text('Dialog')),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(statusKey), findsNothing);
      Navigator.of(tester.element(find.text('Dialog'))).pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(statusKey));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Creating your task plan…'), findsOneWidget);
      expect(find.byKey(statusKey), findsNothing);
      expect(g.calls, 1);
      await tester.tap(find.text('Minimise'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.byKey(const Key('new-project-button')), findsOneWidget);
      await tester.tap(find.byKey(statusKey));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Creating your task plan…'), findsOneWidget);
      expect(g.calls, 1);
      g.pending!.complete(result(m));
      await request;
      await tester.pumpAndSettle();
      expect(find.byType(GeneratedTaskPreviewScreen), findsOneWidget);
      expect(find.byKey(statusKey), findsNothing);
      expect(g.calls, 1);
      expect(p.stored, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'error icon opens retained retry form without retrying, discard remains explicit',
    (tester) async {
      final p = FakeProjectRepository(),
          g = FakeTaskGenerationRepository()..fail = true;
      await tester.pumpWidget(
        SkillTrackApp(
          projectRepository: p,
          kanbanRepository: FakeKanbanRepository(),
          taskGenerationRepository: g,
        ),
      );
      await tester.pumpAndSettle();
      final c = tester
          .widget<InitialGenerationStatus>(find.byType(InitialGenerationStatus))
          .coordinator;
      final m = c.obtain();
      prepare(m);
      await generate(m);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
      expect(
        find.byTooltip('Task generation failed. Open retry options'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(statusKey));
      await tester.pumpAndSettle();
      expect(g.calls, 1);
      expect(find.byType(CreateProjectScreen), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text(m.errorMessage!),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text(m.errorMessage!), findsOneWidget);
      await tester.tap(find.byTooltip('Discard task plan'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(c.model, isNull);
      expect(find.byKey(statusKey), findsNothing);
      expect(p.stored, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
