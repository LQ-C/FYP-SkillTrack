import 'package:skilltrack/app/views/main_module_shell.dart';
import 'package:skilltrack/features/notifications/viewmodels/notification_badge_controller.dart';
import 'package:skilltrack/app/marketplace_dependencies.dart';
import '../../app/views/main_module_shell_test.dart' show Accounts;
import '../../marketplace/content_test.dart' show FakeContentRepository;
import '../../marketplace/tutor_management_test.dart' show MemoryTutors;
import '../notifications/fake_notification_repository.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skilltrack/app/app_theme.dart';
import 'package:skilltrack/app/router/app_router.dart';
import 'package:skilltrack/features/ai_task_generation/models/generated_task_draft.dart';
import 'package:skilltrack/features/ai_task_generation/view_models/initial_generation_coordinator.dart';
import 'package:skilltrack/features/ai_task_generation/widgets/initial_generation_status.dart';
import 'package:skilltrack/features/ai_task_generation/views/generated_task_preview_screen.dart';
import 'package:skilltrack/features/projects/viewmodels/create_project_view_model.dart';
import 'package:skilltrack/features/projects/views/create_project_screen.dart';
import '../projects/fake_project_repository.dart';
import '../kanban/fake_repository.dart';

void prepare(CreateProjectViewModel m) {
  final today = DateUtils.dateOnly(DateTime.now());
  m.draftName = 'App';
  m.draftDescription = 'Build an app';
  m.draftConstraints = 'Flutter only';
  m.setStartDate(today);
  m.setEndDate(today.add(const Duration(days: 10)));
}

List<GeneratedTaskDraft> result(CreateProjectViewModel m) => [
  GeneratedTaskDraft(
    title: 'Configure SDK',
    description: 'Set up client',
    priority: 'medium',
    deadline: m.startDate!,
    position: 0,
  ),
];
Future<Object?> generate(CreateProjectViewModel m) => m.generateTaskPreview(
  name: m.draftName,
  description: m.draftDescription,
  constraints: m.draftConstraints,
);

void main() {
  test(
    'one operation retains inputs, edits and revision; confirmation is idempotent',
    () async {
      final projects = FakeProjectRepository()
        ..generatedTaskRepository = FakeKanbanRepository();
      final generator = FakeTaskGenerationRepository()..pending = Completer();
      final c = InitialGenerationCoordinator(projects, generator);
      addTearDown(c.dispose);
      final m = c.obtain();
      prepare(m);
      final request = generate(m);
      expect(identical(c.obtain(), m), true);
      expect(await generate(m), isNull);
      expect(generator.calls, 1);
      generator.pending!.complete(result(m));
      await request;
      expect(projects.stored, isEmpty);
      expect(
        m.updateGeneratedTask(
          0,
          m.pendingGeneratedTasks.first.copyWith(title: 'Edited SDK'),
        ),
        true,
      );
      expect(await m.reviseGeneratedTasks('Keep focused'), true);
      expect(generator.revisionCalls, 1);
      final first = await m.confirmGeneratedTasks();
      final second = await m.confirmGeneratedTasks();
      expect(identical(first, second), true);
      expect(projects.stored.length, 1);
      expect(c.visible, false);
      expect(identical(c.obtain(), m), false);
    },
  );
  test(
    'discard and session changes reject pending results and clear retained inputs',
    () async {
      final p = FakeProjectRepository(),
          g = FakeTaskGenerationRepository()..pending = Completer();
      final c = InitialGenerationCoordinator(p, g);
      addTearDown(c.dispose);
      final m = c.obtain();
      prepare(m);
      final request = generate(m);
      expect(c.discard(), true);
      g.pending!.complete(result(m));
      await request;
      expect(c.model, isNull);
      g.pending = Completer();
      final next = c.obtain();
      prepare(next);
      final pending = generate(next);
      p.userId = 'other';
      c.syncSession();
      g.pending!.complete(result(next));
      await pending;
      expect(c.model, isNull);
      expect(c.obtain().draftName, isEmpty);
      expect(p.stored, isEmpty);
    },
  );
  test(
    'timeout allows retry with retained inputs and late response cannot overwrite it',
    () async {
      final p = FakeProjectRepository(),
          g = FakeTaskGenerationRepository()..pending = Completer();
      final m = CreateProjectViewModel(
        p,
        generationRepository: g,
        generationTimeout: const Duration(milliseconds: 10),
      );
      addTearDown(m.dispose);
      prepare(m);
      final old = g.pending!;
      await generate(m);
      expect(m.isGeneratingTasks, false);
      expect(m.errorMessage, isNotNull);
      expect(m.draftConstraints, 'Flutter only');
      g.pending = null;
      await generate(m);
      final newer = m.pendingGeneratedTasks;
      old.complete(result(m));
      await Future<void>.delayed(Duration.zero);
      expect(m.pendingGeneratedTasks, newer);
    },
  );
  test('coordinator retry retains failed inputs and dates', () async {
    final p = FakeProjectRepository(),
        g = FakeTaskGenerationRepository()..fail = true;
    final c = InitialGenerationCoordinator(p, g);
    addTearDown(c.dispose);
    final m = c.obtain();
    prepare(m);
    await generate(m);
    expect(c.visible, true);
    expect(m.errorMessage, isNotNull);
    g.fail = false;
    await c.retry();
    expect(g.calls, 2);
    expect(g.lastConstraints, 'Flutter only');
    expect(m.pendingGeneratedTasks, isNotEmpty);
  });
  testWidgets(
    'leaving creation keeps generation; other screens work; review does not auto-open or lose edits',
    (tester) async {
      final projects = FakeProjectRepository()
        ..generatedTaskRepository = FakeKanbanRepository();
      final generator = FakeTaskGenerationRepository()..pending = Completer();
      final c = InitialGenerationCoordinator(projects, generator);
      final m = c.obtain();
      prepare(m);
      final navigator = GlobalKey<NavigatorState>();
      final router = AppRouter(
        projectRepository: projects,
        kanbanRepository: FakeKanbanRepository(),
        taskGenerationRepository: generator,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          navigatorKey: navigator,
          onGenerateRoute: router.onGenerateRoute,
          builder: (context, child) => InitialGenerationScope(
            coordinator: c,
            child: Overlay.wrap(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  child!,
                  InitialGenerationStatus(
                    coordinator: c,
                    navigatorKey: navigator,
                  ),
                ],
              ),
            ),
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  TextButton(
                    onPressed: () => AppRouter.createProject(context),
                    child: const Text('Create'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            const Scaffold(body: Text('Explore content')),
                      ),
                    ),
                    child: const Text('Explore'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('generate-tasks-button')).hitTestable(),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.byKey(const Key('generate-tasks-button')));
      await tester.pump();
      expect(generator.calls, 1);
      expect(
        find.byTooltip('Generating tasks. Return to your plan'),
        findsOneWidget,
      );
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.byType(CreateProjectScreen), findsNothing);
      expect(m.isGeneratingTasks, true);
      await tester.tap(find.text('Explore'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      generator.pending!.complete(result(m));
      await tester.pumpAndSettle();
      expect(find.text('Explore content'), findsOneWidget);
      expect(find.byType(GeneratedTaskPreviewScreen), findsNothing);
      expect(
        find.byTooltip('Your plan is ready. Review tasks'),
        findsOneWidget,
      );
      expect(projects.stored, isEmpty);
      await tester.tap(find.byTooltip('Your plan is ready. Review tasks'));
      await tester.pumpAndSettle();
      expect(find.byType(GeneratedTaskPreviewScreen), findsOneWidget);
      m.updateGeneratedTask(
        0,
        m.pendingGeneratedTasks.first.copyWith(title: 'Keep edit'),
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(m.pendingGeneratedTasks.first.title, 'Keep edit');
      await tester.tap(find.byTooltip('Your plan is ready. Review tasks'));
      await tester.pumpAndSettle();
      expect(generator.calls, 1);
      expect(find.text('Keep edit'), findsWidgets);
      final feedback = find.byKey(const Key('revision-feedback-field'));
      await tester.ensureVisible(feedback);
      await tester.enterText(feedback, 'More testing');
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(feedback).controller!.text,
        'More testing',
      );
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(m.pendingGeneratedTasks.first.title, 'Keep edit');
      await tester.pumpAndSettle();
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('project-name-field')))
            .controller!
            .text,
        'App',
      );
      expect(generator.calls, 1);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );
  testWidgets(
    'running app keeps actual tabs usable and clears plan on logout',
    (tester) async {
      final p = FakeProjectRepository(),
          g = FakeTaskGenerationRepository()..pending = Completer();
      final c = InitialGenerationCoordinator(p, g);
      final key = GlobalKey<NavigatorState>();
      final notifications = FakeNotificationRepository(currentUserId: 'user-1');
      final badge = NotificationBadgeController(notifications);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: key,
          theme: AppTheme.light,
          builder: (context, child) => InitialGenerationScope(
            coordinator: c,
            child: Overlay.wrap(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  child!,
                  InitialGenerationStatus(coordinator: c, navigatorKey: key),
                ],
              ),
            ),
          ),
          home: MainModuleShell(
            projectRepository: p,
            kanbanRepository: FakeKanbanRepository(),
            notificationRepository: notifications,
            badgeController: badge,
            marketplace: MarketplaceDependencies.inject(
              accounts: Accounts(),
              content: FakeContentRepository(),
              tutors: MemoryTutors(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final m = c.obtain();
      prepare(m);
      final operation = generate(m);
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Profile'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        4,
      );
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Library'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        2,
      );
      g.pending!.complete(result(m));
      await operation;
      await tester.pumpAndSettle();
      expect(
        find.byTooltip('Your plan is ready. Review tasks'),
        findsOneWidget,
      );
      expect(find.byType(GeneratedTaskPreviewScreen), findsNothing);
      expect(p.stored, isEmpty);
      p.userId = null;
      c.syncSession();
      await tester.pumpAndSettle();
      expect(c.model, isNull);
      expect(find.byTooltip('Your plan is ready. Review tasks'), findsNothing);
      expect(m.draftName, isEmpty);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
      badge.dispose();
    },
  );
}
