import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skilltrack/app/skill_track_app.dart';
import 'package:skilltrack/features/ai_task_generation/widgets/initial_generation_status.dart';
import 'package:skilltrack/features/ai_task_generation/views/generated_task_preview_screen.dart';
import 'package:skilltrack/features/projects/views/create_project_screen.dart';
import '../projects/fake_project_repository.dart';
import '../kanban/fake_repository.dart';
import 'initial_generation_session_test.dart' show prepare, generate, result;

const statusKey = Key('initial-generation-status-button');
void main() {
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
      expect(find.byType(CreateProjectScreen), findsOneWidget);
      expect(find.byKey(statusKey), findsOneWidget);
      expect(g.calls, 1);
      final nested = tester.getRect(find.byKey(statusKey));
      expect(nested.bottom, lessThanOrEqualTo(844 - 24 - 16));
      g.pending!.complete(result(m));
      await request;
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      Navigator.of(tester.element(find.byType(CreateProjectScreen))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(statusKey));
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
