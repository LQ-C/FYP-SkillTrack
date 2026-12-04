import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skilltrack/app/skill_track_app.dart';
import 'package:skilltrack/features/ai_task_generation/models/generated_task_draft.dart';
import 'package:skilltrack/features/ai_task_generation/models/task_generation_request.dart';
import 'package:skilltrack/features/ai_task_generation/view_models/initial_generation_coordinator.dart';
import '../projects/fake_project_repository.dart';
import 'append_task_generation_test.dart' show ReplacementTasks;
import 'initial_generation_session_test.dart' show prepare, generate;

Future<void> transition(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
}

void main() {
  for (final replace in [false, true]) {
    testWidgets(
      'minimise and review after leaving the board: replace=$replace',
      (tester) async {
        final projects = FakeProjectRepository(), tasks = ReplacementTasks();
        final today = DateUtils.dateOnly(DateTime.now());
        final created = await projects.createProject(
          name: 'Board workflow',
          description: 'Build the project',
          startDate: today,
          endDate: today.add(const Duration(days: 10)),
        );
        final generator = FakeTaskGenerationRepository()..pending = Completer();
        final draft = GeneratedTaskDraft(
          title: 'New board task',
          description: 'Implement the changes',
          priority: 'medium',
          deadline: today.add(const Duration(days: 2)),
          position: 0,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpWidget(
          SkillTrackApp(
            projectRepository: projects,
            kanbanRepository: tasks,
            taskGenerationRepository: generator,
          ),
        );
        await tester.pumpAndSettle();
        final id = created.project.id;
        await tester.tap(find.byKey(Key('project-$id')));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Board menu'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.text(replace ? 'Regenerate Task List' : 'Generate More Tasks'),
        );
        await tester.pumpAndSettle();
        if (replace) {
          await tester.enterText(
            find.byType(TextField).last,
            'Use smaller steps',
          );
          await tester.pump();
          await tester.tap(find.widgetWithText(TextButton, 'Generate'));
        } else {
          await tester.tap(
            find.byKey(const Key('generate-additional-tasks-button')),
          );
        }
        await transition(tester);
        expect(find.text('Creating your task plan…'), findsOneWidget);
        expect(generator.calls, 1);
        expect(generator.lastProjectId, id);
        expect(
          generator.lastMode,
          replace ? TaskGenerationMode.replace : TaskGenerationMode.append,
        );
        await tester.tap(find.text('Minimise'));
        await transition(tester);
        final indicator = find.byKey(
          const Key('initial-generation-status-button'),
        );
        expect(indicator, findsOneWidget);
        await tester.tap(indicator);
        await transition(tester);
        expect(find.text('Creating your task plan…'), findsOneWidget);
        expect(generator.calls, 1);
        await tester.binding.handlePopRoute();
        await transition(tester);
        await tester.tap(find.byTooltip('Back').first);
        await transition(tester);
        expect(find.byKey(const Key('new-project-button')), findsOneWidget);
        expect(
          tester.getRect(indicator).bottom,
          lessThanOrEqualTo(
            tester.getRect(find.byKey(const Key('new-project-button'))).top,
          ),
        );
        generator.pending!.complete([draft]);
        await tester.pumpAndSettle();
        expect(find.text('Your task plan is ready.'), findsOneWidget);
        expect(indicator, findsNothing);
        await tester.tap(find.text('Review'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            replace ? 'Review Replacement Tasks' : 'Review Additional Tasks',
          ),
          findsOneWidget,
        );
        expect(tasks.writes, isEmpty);
        expect(tasks.generatedInsertCalls, 0);
        final confirm = find.byKey(const Key('confirm-generated-tasks-button'));
        await tester.ensureVisible(confirm);
        await tester.tap(confirm);
        if (replace) {
          await tester.pumpAndSettle();
          expect(
            find.textContaining('Archive all 2 active tasks'),
            findsOneWidget,
          );
          expect(tasks.writes, isEmpty);
          await tester.tap(
            find.widgetWithText(TextButton, 'Replace task list'),
          );
        }
        await tester.pumpAndSettle();
        expect(tasks.generatedInsertCalls, replace ? 0 : 1);
        expect(tasks.writes.length, replace ? 1 : 0);
        expect(indicator, findsNothing);
        expect(projects.stored.length, 1);
      },
    );
  }

  testWidgets(
    'failed board generation retries in place and Back from review keeps the plan',
    (tester) async {
      final projects = FakeProjectRepository(), tasks = ReplacementTasks();
      final today = DateUtils.dateOnly(DateTime.now());
      final target = await projects.createProject(
        name: 'Target',
        description: 'Project tasks',
        startDate: today,
        endDate: today.add(const Duration(days: 8)),
      );
      final generator = FakeTaskGenerationRepository()..fail = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        SkillTrackApp(
          projectRepository: projects,
          kanbanRepository: tasks,
          taskGenerationRepository: generator,
        ),
      );
      await tester.pumpAndSettle();
      final id = target.project.id;
      await tester.tap(find.byKey(Key('project-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Board menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Generate More Tasks'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('generate-additional-tasks-button')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);
      expect(generator.calls, 1);
      generator.fail = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Review Additional Tasks'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Board menu'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<PopupMenuItem<String>>(
              find.widgetWithText(
                PopupMenuItem<String>,
                'Regenerate Task List',
              ),
            )
            .enabled,
        false,
      );
      await tester.tap(find.text('Return to active task plan'));
      await tester.pumpAndSettle();
      expect(find.text('Review Additional Tasks'), findsOneWidget);
      final cancel = find.byKey(const Key('cancel-generated-tasks-button'));
      await tester.ensureVisible(cancel);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('initial-generation-status-button')),
        findsNothing,
      );
      expect(generator.calls, 2);
      expect(tasks.generatedInsertCalls, 0);
    },
  );

  test(
    'initial generation and revision reserve the board actions; a failed attempt can be superseded',
    () async {
      final projects = FakeProjectRepository(), tasks = ReplacementTasks();
      final generator = FakeTaskGenerationRepository()..pending = Completer();
      final c = InitialGenerationCoordinator(projects, generator, tasks: tasks);
      addTearDown(c.dispose);
      final m = c.obtain();
      prepare(m);
      final request = generate(m);
      expect(c.prepareBoard('project', 'board'), isNull);
      generator.pending!.complete([
        GeneratedTaskDraft(
          title: 'Plan work',
          description: 'Start the project',
          priority: 'medium',
          deadline: m.startDate!,
          position: 0,
        ),
      ]);
      await request;
      expect(c.prepareBoard('project', 'board'), isNull);
      generator.pendingRevision = Completer();
      final revision = m.reviseGeneratedTasks('More detail');
      expect(c.prepareBoard('project', 'board'), isNull);
      generator.pendingRevision!.complete(m.pendingGeneratedTasks);
      expect(await revision, true);
      m.cancelGeneratedTaskPreview();
      generator.pending = null;
      generator.fail = true;
      await generate(m);
      expect(c.visible, true);
      expect(c.reserved, false);
      final board = c.prepareBoard('project', 'board');
      expect(board, isNotNull);
      expect(c.reserved, true);
      c.releasePreparation(board!);
      expect(c.model, same(m));
    },
  );

  test(
    'single reservation, retry, pending review, revision, discard and session invalidation',
    () async {
      final projects = FakeProjectRepository(),
          tasks = ReplacementTasks(),
          generator = FakeTaskGenerationRepository();
      final created = await projects.createProject(
        name: 'Target',
        description: 'Task plan',
        startDate: DateTime.now(),
        endDate: DateTime.now().add(const Duration(days: 10)),
      );
      final c = InitialGenerationCoordinator(projects, generator, tasks: tasks);
      addTearDown(c.dispose);
      final initial = c.obtain();
      prepare(initial);
      final project = created.project.id, board = created.boardId!;
      final first = c.prepareBoard(project, board)!;
      expect(c.prepareBoard(project, board), isNull);
      expect(await generate(initial), isNull);
      generator.fail = true;
      expect(c.startBoard(first, 'Constraints', 'Split tasks'), isTrue);
      expect(c.startBoard(first, '', null), isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(first.errorMessage, isNotNull);
      expect(first.isGeneratingTasks, isFalse);
      generator.fail = false;
      await Future.wait([c.retry(), c.retry()]);
      expect(generator.calls, 2);
      expect(generator.lastMode, TaskGenerationMode.replace);
      expect(generator.lastConstraints, 'Constraints');
      expect(first.hasDraft, true);
      expect(c.prepareBoard('different', 'different'), isNull);
      expect(await generate(initial), isNull);
      generator.pendingRevision = Completer();
      final revise = first.reviseGeneratedTasks('More detail');
      expect(await first.reviseGeneratedTasks('Duplicate'), false);
      expect(c.prepareBoard(project, board), isNull);
      expect(c.discard(), isFalse);
      generator.pendingRevision!.complete(first.pendingGeneratedTasks);
      expect(await revise, true);
      expect(c.discard(), isTrue);
      final late = Completer<List<GeneratedTaskDraft>>();
      generator.pending = late;
      final discarded = c.prepareBoard(project, board)!;
      c.startBoard(discarded, '', null);
      await Future<void>.delayed(Duration.zero);
      expect(c.discard(), true);
      final next = c.prepareBoard(project, board)!;
      final other = Completer<List<GeneratedTaskDraft>>();
      generator.pending = other;
      c.startBoard(next, '', null);
      await Future<void>.delayed(Duration.zero);
      late.complete([]);
      await Future<void>.delayed(Duration.zero);
      expect(c.board, same(next));
      expect(next.isGeneratingTasks, true);
      projects.userId = 'different';
      c.syncSession();
      other.complete([]);
      await Future<void>.delayed(Duration.zero);
      expect(c.plan, isNull);
      expect(c.feedback, isNull);
      expect(tasks.writes, isEmpty);
      expect(tasks.generatedInsertCalls, 0);
    },
  );
}
