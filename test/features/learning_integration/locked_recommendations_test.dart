import 'package:skilltrack/features/tutor_management/models/mentor_payment.dart';
import 'package:skilltrack/app/router/app_router.dart';
import 'package:skilltrack/app/marketplace_dependencies.dart';
import '../../app/views/main_module_shell_test.dart' show Accounts;
import '../projects/fake_project_repository.dart';
import '../kanban/fake_repository.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skilltrack/app/app_theme.dart';
import 'package:skilltrack/features/learning_integration/models/resource_recommendation.dart';
import 'package:skilltrack/features/learning_integration/widgets/task_recommendations_section.dart';
import 'package:skilltrack/features/tutor_management/views/mentor_detail_screen.dart';
import 'package:skilltrack/features/tutor_management/views/demo_checkout_screen.dart';
import '../../marketplace/mentor_detail_test.dart'
    show CheckoutTutors, Previews;
import 'task_recommendations_test.dart' show fixture;

ResourceRecommendation item(bool access) => ResourceRecommendation(
  resourceId: 'one',
  title: 'Flutter setup',
  summary: 'Install and initialise the SDK.',
  type: 'Video',
  mentorId: 'mentor',
  mentorName: 'Example Mentor',
  hasAccess: access,
);
SavedTaskRecommendations saved(bool access) =>
    SavedTaskRecommendations(generated: true, items: [item(access)]);

class NoOfferTutors extends CheckoutTutors {
  @override
  Future<MentorPaymentOffer?> paymentOffer(String mentorId) async => null;
}

void main() {
  test(
    'recommendation wire contract rejects unknown access and keeps only safe metadata',
    () {
      final data = {
        'resource_id': 'one',
        'title': 'Setup',
        'summary': 'Preview',
        'type': 'Video',
        'mentor_id': 'mentor',
        'mentor_name': 'Mentor',
        'has_access': false,
        'body': 'SECRET',
      };
      final parsed = ResourceRecommendation.fromMap(data, requireAccess: true);
      expect(parsed.hasAccess, false);
      expect(parsed.mentorId, 'mentor');
      data.remove('has_access');
      expect(
        () => ResourceRecommendation.fromMap(data, requireAccess: true),
        throwsFormatException,
      );
    },
  );
  test(
    'saved refresh reconciles success, cancellation, failure and revocation without reranking',
    () async {
      final f = await fixture(stalled: false);
      f.repo.items = [item(false)];
      await f.model.getRecommendations();
      final generations = f.repo.calls;
      for (final access in [false, false, true, false]) {
        f.repo.saved = saved(access);
        await f.model.refreshAccess();
        expect(f.model.items.single.hasAccess, access);
        expect(f.repo.calls, generations);
      }
      f.repo.failRead = true;
      expect(await f.model.prepareOpen('one'), isNull);
      expect(f.model.errorMessage, isNotNull);
      f.repo.failRead = false;
      await f.model.refreshAccess();
      expect(f.model.errorMessage, isNull);
      f.repo.saved = const SavedTaskRecommendations(generated: true, items: []);
      expect(await f.model.prepareOpen('one'), isNull);
      expect(f.model.items, isEmpty);
    },
  );
  test(
    'access refresh is deduplicated and late account responses are discarded',
    () async {
      final f = await fixture(stalled: false);
      f.repo.items = [item(false)];
      await f.model.getRecommendations();
      f.repo.pendingRead = Completer();
      final reads = f.repo.reads;
      final a = f.model.refreshAccess(), b = f.model.refreshAccess();
      expect(f.repo.reads, reads + 1);
      f.repo.signOut();
      f.repo.pendingRead!.complete(saved(true));
      await Future.wait([a, b]);
      expect(f.model.items, isEmpty);
      expect(f.model.visible, false);
    },
  );
  for (final outcome in ['success', 'cancelled', 'failed']) {
    testWidgets(
      'locked action opens mentor without payment, then refreshes $outcome',
      (tester) async {
        final f = await fixture(stalled: false);
        f.repo.items = [item(false)];
        await f.model.getRecommendations();
        final tutors = CheckoutTutors()
          ..userId = 'student'
          ..accountRole = 'student';
        final content = Previews();
        final routes = <RouteSettings>[];
        final router = AppRouter(
          projectRepository: FakeProjectRepository(),
          kanbanRepository: FakeKanbanRepository(),
          marketplace: MarketplaceDependencies.inject(
            accounts: Accounts(),
            content: content,
            tutors: tutors,
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            onGenerateRoute: (settings) {
              routes.add(settings);
              return router.onGenerateRoute(settings);
            },
            home: Scaffold(
              body: SingleChildScrollView(
                child: TaskRecommendationsSection(viewModel: f.model),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.lock_outline), findsOneWidget);
        expect(find.textContaining('this mentor’s materials'), findsOneWidget);
        final action = tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'Unlock materials'),
            )
            .onPressed!;
        action();
        action();
        await tester.pumpAndSettle();
        expect(routes.length, 1);
        expect(routes.single.name, '/marketplace/mentor-materials');
        expect(routes.single.arguments, 'mentor');
        expect(find.byType(MentorDetailScreen), findsOneWidget);
        expect(
          tester
              .widget<MentorDetailScreen>(find.byType(MentorDetailScreen))
              .mentor
              .id,
          'mentor',
        );
        expect(tutors.prepared, 0);
        expect(content.fullReads, 0);
        expect(find.byType(DemoCheckoutScreen), findsNothing);
        final unlock = find.text('Unlock Materials').hitTestable();
        await tester.scrollUntilVisible(
          unlock,
          150,
          scrollable: find.byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          ),
        );
        await tester.tap(unlock);
        await tester.pumpAndSettle();
        expect(tutors.prepared, 1);
        expect(find.byType(DemoCheckoutScreen), findsOneWidget);
        await tutors.completeDemoPayment('demo', outcome);
        tester
            .state<NavigatorState>(find.byType(Navigator))
            .pop(outcome == 'success');
        await tester.pumpAndSettle();
        // The recommendation repository, not the navigation/payment return value,
        // supplies the confirmed entitlement for the original task.
        f.repo.saved = saved(outcome == 'success');
        tester.state<NavigatorState>(find.byType(Navigator)).pop();
        await tester.pumpAndSettle();
        expect(
          find.text(
            outcome == 'success' ? 'View resource' : 'Unlock materials',
          ),
          findsOneWidget,
        );
        expect(f.repo.calls, 1);
        expect(content.fullReads, 0);
      },
    );
  }
  testWidgets(
    'locked metadata fits narrow screens and larger text without protected images',
    (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final f = await fixture(stalled: false);
      f.repo.items = [item(false)];
      await f.model.getRecommendations();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: TaskRecommendationsSection(viewModel: f.model),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(Image), findsNothing);
    },
  );
  testWidgets(
    'unavailable offer keeps existing checkout disabled and return stays locked',
    (tester) async {
      final f = await fixture(stalled: false);
      f.repo.items = [item(false)];
      await f.model.getRecommendations();
      final tutors = NoOfferTutors()
        ..userId = 'student'
        ..accountRole = 'student';
      final content = Previews();
      final router = AppRouter(
        projectRepository: FakeProjectRepository(),
        kanbanRepository: FakeKanbanRepository(),
        marketplace: MarketplaceDependencies.inject(
          accounts: Accounts(),
          content: content,
          tutors: tutors,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          onGenerateRoute: router.onGenerateRoute,
          home: Scaffold(body: TaskRecommendationsSection(viewModel: f.model)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unlock materials'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Unlock Materials'),
        150,
        scrollable: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Unlock Materials'),
            )
            .onPressed,
        isNull,
      );
      expect(tutors.prepared, 0);
      expect(content.fullReads, 0);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(find.text('Unlock materials'), findsOneWidget);
    },
  );
  test('account switching rejects a late confirmed entitlement', () async {
    final f = await fixture(stalled: false);
    f.repo.items = [item(false)];
    await f.model.getRecommendations();
    f.repo.pendingRead = Completer();
    final result = f.model.prepareOpen('one');
    f.repo.signOut();
    f.repo.currentUserId = 'another-account';
    f.repo.pendingRead!.complete(saved(true));
    expect(await result, isNull);
    expect(f.model.items, isEmpty);
  });
}
