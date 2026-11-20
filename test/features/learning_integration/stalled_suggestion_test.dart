import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skilltrack/app/app_theme.dart';
import 'package:skilltrack/app/router/app_router.dart';
import 'package:skilltrack/features/projects/models/learning_project.dart';
import '../projects/fake_project_repository.dart';
import 'package:skilltrack/app/widgets/app_snack_bar.dart';
import 'package:skilltrack/features/kanban/viewmodels/kanban_view_model.dart';
import 'package:skilltrack/features/kanban/widgets/task_details_sheet.dart';
import 'package:skilltrack/features/learning_integration/models/resource_recommendation.dart';
import 'package:skilltrack/features/learning_integration/view_models/task_recommendations_view_model.dart';

import 'task_recommendations_test.dart'
    show fixture, FakeRecommendations, recommendation;

const hint = 'Stuck on this task? These resources may help.';
final episode = DateTime.utc(2026, 11, 18, 4, 30);
SavedTaskRecommendations saved(DateTime time) => SavedTaskRecommendations(
  generated: true,
  stalledAt: time,
  items: const [recommendation],
);
Widget details(KanbanViewModel tasks, TaskRecommendationsViewModel model) =>
    MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: TaskDetailsSheet(
          fullScreen: true,
          taskId: 't',
          viewModel: tasks,
          recommendations: model,
          onEdit: null,
        ),
      ),
    );

class _SlowProject extends FakeProjectRepository {
  final result = Completer<LearningProject?>();
  @override
  Future<LearningProject?> getProject(String projectId) => result.future;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'unrelated': 'keep'}));

  test(
    'the same timestamp is independent for different owners and tasks',
    () async {
      for (final (owner, task, expected) in [
        ('user-1', 't', true),
        ('user-2', 't', true),
        ('user-1', 'other', true),
        ('user-1', 't', false),
      ]) {
        final repo = FakeRecommendations()
          ..currentUserId = owner
          ..saved = saved(episode);
        final f = await fixture(
          episode: episode,
          taskId: task,
          recommendations: repo,
        );
        await Future<void>.delayed(Duration.zero);
        final key = f.model.suggestionEpisode!;
        expect(await f.model.prepareSuggestion(key), expected);
        await f.model.suggestionPresented(key);
      }
    },
  );

  testWidgets(
    'the task opens while project context for recommendations is pending',
    (tester) async {
      final repo = FakeRecommendations()..saved = saved(episode);
      final f = await fixture(episode: episode, recommendations: repo);
      final projects = _SlowProject();
      final router = AppRouter(
        projectRepository: projects,
        kanbanRepository: f.tasksRepo,
        recommendationRepository: repo,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              child: const Text('Open'),
              onPressed: () => AppRouter.taskDetails(
                context,
                const TaskDetailsRouteArgs(
                  projectId: 'project',
                  boardId: 'board-1',
                  projectName: 'Fixture',
                  taskId: 't',
                ),
              ),
            ),
          ),
          onGenerateRoute: router.onGenerateRoute,
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Build Flutter layout'), findsOneWidget);
      expect(find.text(hint), findsNothing);
      projects.result.complete(sampleProject('project', 'Fixture').project);
      await tester.pumpAndSettle();
      expect(find.text(hint), findsOneWidget);
    },
  );

  testWidgets(
    'saved results prompt once, scroll to the section, and a new episode can prompt again',
    (tester) async {
      final repo = FakeRecommendations()..saved = saved(episode);
      final f = await fixture(episode: episode, recommendations: repo);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 550);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(details(f.tasks, f.model));
      await tester.pumpAndSettle();
      expect(find.text(hint), findsOneWidget);
      expect(repo.reads, 1);
      expect(repo.calls, 0);
      await tester.pumpWidget(details(f.tasks, f.model));
      await tester.tap(find.text('View resources'));
      await tester.pumpAndSettle();
      expect(find.text('Learning resources').hitTestable(), findsOneWidget);
      expect(find.text(hint), findsNothing);
      await tester.pumpWidget(const SizedBox());
      final reopened = TaskRecommendationsViewModel(
        repo,
        taskId: 't',
        tasks: f.tasks,
      );
      addTearDown(reopened.dispose);
      await tester.pumpWidget(details(f.tasks, reopened));
      await tester.pumpAndSettle();
      expect(find.text(hint), findsNothing);
      final next = episode.add(const Duration(days: 2));
      repo.saved = saved(next);
      f.tasksRepo.stored = [
        f.tasksRepo.stored.single.copyWith(stalledAt: next),
      ];
      await f.tasks.refresh();
      await tester.pumpAndSettle();
      expect(find.text(hint), findsOneWidget);
      expect(repo.calls, 0);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('unrelated'), 'keep');
      expect(
        prefs.getKeys().where(
          (k) => k.startsWith('skilltrack.resources.stalled.user-1.t.'),
        ),
        hasLength(2),
      );
    },
  );

  testWidgets('unseen suggestion waits for Undo, then disappears on sign-out', (
    tester,
  ) async {
    final repo = FakeRecommendations()..pendingRead = Completer();
    final f = await fixture(episode: episode, recommendations: repo);
    await tester.pumpWidget(details(f.tasks, f.model));
    await tester.pump();
    var undone = false;
    showAppSnackBar(
      tester.element(find.byType(TaskDetailsSheet)),
      'Task moved',
      action: SnackBarAction(label: 'Undo', onPressed: () => undone = true),
    );
    repo.pendingRead!.complete(saved(episode));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsOneWidget);
    expect(find.text(hint), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), {'unrelated'});
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(undone, isTrue);
    expect(find.text(hint), findsOneWidget);
    repo.signOut();
    await tester.pumpAndSettle();
    expect(find.text(hint), findsNothing);
  });

  testWidgets(
    'resuming the task withdraws a queued hint without consuming its episode',
    (tester) async {
      final repo = FakeRecommendations()..pendingRead = Completer();
      final f = await fixture(episode: episode, recommendations: repo);
      await tester.pumpWidget(details(f.tasks, f.model));
      showAppSnackBar(
        tester.element(find.byType(TaskDetailsSheet)),
        'Try again',
        action: SnackBarAction(label: 'Retry', onPressed: () {}),
      );
      repo.pendingRead!.complete(saved(episode));
      await tester.pumpAndSettle();
      await f.tasks.resumeTask('t');
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text(hint), findsNothing);
      expect((await SharedPreferences.getInstance()).getKeys(), {'unrelated'});
    },
  );

  testWidgets('late results after leaving never mark the episode', (
    tester,
  ) async {
    final repo = FakeRecommendations()..pendingRead = Completer();
    final f = await fixture(episode: episode, recommendations: repo);
    await tester.pumpWidget(details(f.tasks, f.model));
    await tester.pumpWidget(const SizedBox());
    repo.pendingRead!.complete(saved(episode));
    await tester.pumpAndSettle();
    expect(find.text(hint), findsNothing);
    expect((await SharedPreferences.getInstance()).getKeys(), {'unrelated'});
  });

  testWidgets(
    'a covered route cannot present, returning can present and pushing again hides it',
    (tester) async {
      final repo = FakeRecommendations()..pendingRead = Completer();
      final f = await fixture(episode: episode, recommendations: repo);
      await tester.pumpWidget(details(f.tasks, f.model));
      final nav = Navigator.of(tester.element(find.byType(TaskDetailsSheet)));
      void cover() => nav.push<void>(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('Elsewhere')),
        ),
      );
      cover();
      await tester.pumpAndSettle();
      repo.pendingRead!.complete(saved(episode));
      await tester.pumpAndSettle();
      expect(find.text(hint), findsNothing);
      expect((await SharedPreferences.getInstance()).getKeys(), {'unrelated'});
      nav.pop();
      await tester.pumpAndSettle();
      expect(find.text(hint), findsOneWidget);
      cover();
      await tester.pumpAndSettle();
      expect(find.text(hint), findsNothing);
    },
  );

  test(
    'non-stalled, absent episode, empty, failed and stale loads do not qualify',
    () async {
      for (final scenario in [
        'normal',
        'no episode',
        'empty',
        'failed',
        'stale',
      ]) {
        final repo = FakeRecommendations()..saved = saved(episode);
        if (scenario == 'empty') {
          repo.saved = SavedTaskRecommendations(
            generated: true,
            stalledAt: episode,
            items: const [],
          );
        }
        if (scenario == 'failed') repo.failRead = true;
        if (scenario == 'stale') repo.pendingRead = Completer();
        final f = await fixture(
          stalled: scenario != 'normal',
          episode: scenario == 'no episode' ? null : episode,
          recommendations: repo,
        );
        if (scenario == 'stale') {
          repo.signOut();
          repo.pendingRead!.complete(saved(episode));
        }
        await Future<void>.delayed(Duration.zero);
        expect(f.model.suggestionEpisode, isNull, reason: scenario);
      }
    },
  );
}
