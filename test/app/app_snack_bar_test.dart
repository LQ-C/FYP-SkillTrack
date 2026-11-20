import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skilltrack/app/app_theme.dart';
import 'package:skilltrack/app/widgets/app_snack_bar.dart';

Future<BuildContext> screen(
  WidgetTester tester, {
  bool accessible = false,
  double scale = 1,
  double keyboard = 0,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 840);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  late BuildContext source;
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          accessibleNavigation: accessible,
          textScaler: TextScaler.linear(scale),
          viewInsets: EdgeInsets.only(bottom: keyboard),
        ),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) {
            source = context;
            return const SizedBox.expand();
          },
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: () {},
          child: const Icon(Icons.add),
        ),
        bottomNavigationBar: const SizedBox(height: 64, key: Key('navigation')),
      ),
    ),
  );
  return source;
}

void main() {
  testWidgets(
    'a same-frame burst leaves only the newest message and an expired action cannot run',
    (tester) async {
      final context = await screen(tester);
      for (var i = 0; i < 10; i++) {
        showAppSnackBar(context, 'Update $i');
      }
      await tester.pumpAndSettle();
      expect(find.text('Update 9'), findsOneWidget);
      var calls = 0;
      showAppSnackBar(
        context,
        'Task moved',
        action: SnackBarAction(label: 'Undo', onPressed: () => calls++),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      expect(calls, 0);
    },
  );

  testWidgets(
    'ordinary feedback expires five seconds after appearing; duplicates do not restart it',
    (tester) async {
      final context = await screen(tester);
      showAppSnackBar(context, 'Saved', tone: SnackTone.success);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
      expect(
        tester.widget<SnackBar>(find.byType(SnackBar)).duration,
        const Duration(seconds: 5),
      );
      await tester.pump(const Duration(seconds: 4));
      showAppSnackBar(context, 'Saved', tone: SnackTone.success);
      await tester.pump();
      expect(find.text('Saved'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  testWidgets(
    'latest Undo replaces its predecessor, independent Retry and latest message survive',
    (tester) async {
      final context = await screen(tester);
      final actions = <String>[];
      void show(String text, String label, String group) => showAppSnackBar(
        context,
        text,
        actionGroup: group,
        action: SnackBarAction(
          label: label,
          onPressed: () => actions.add(text),
        ),
      );
      show('First move', 'Undo', 'task');
      await tester.pumpAndSettle();
      show('Offline', 'Retry', 'network');
      showAppSnackBar(context, 'Older update');
      showAppSnackBar(context, 'Latest update');
      show('Second move', 'Undo', 'task');
      await tester.pumpAndSettle();
      expect(find.text('First move'), findsNothing);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(actions, ['Second move', 'Offline']);
      expect(find.text('Latest update'), findsOneWidget);
      expect(find.text('Older update'), findsNothing);
    },
  );

  testWidgets(
    'accessible action stays available, is announced, and can be swiped away',
    (tester) async {
      final context = await screen(tester, accessible: true);
      showAppSnackBar(
        context,
        'Task archived',
        action: SnackBarAction(label: 'Undo', onPressed: () {}),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 15));
      expect(find.text('Undo'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.liveRegion == true,
          ),
        ),
        findsOneWidget,
      );
      await tester.drag(find.text('Task archived'), const Offset(0, 180));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  testWidgets(
    'multiline feedback fits above FAB, navigation and keyboard at large text',
    (tester) async {
      final context = await screen(tester, scale: 1.8, keyboard: 220);
      const message =
          'Attachment upload failed. Please check your connection and try again.';
      showAppSnackBar(
        context,
        message,
        tone: SnackTone.error,
        action: SnackBarAction(label: 'Retry', onPressed: () {}),
      );
      await tester.pumpAndSettle();
      final action = tester.getRect(find.text('Retry'));
      expect(
        action.bottom,
        lessThan(tester.getTopLeft(find.byType(FloatingActionButton)).dy),
      );
      expect(
        action.bottom,
        lessThan(tester.getTopLeft(find.byKey(const Key('navigation'))).dy),
      );
      expect(action.bottom, lessThan(840 - 220));
      expect(tester.getSize(find.text(message)).height, greaterThan(50));
      expect(tester.takeException(), isNull);
    },
  );
}
