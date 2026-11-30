import '../dashboard_view_model_test.dart' show FakeDashboard;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skilltrack/features/dashboard/views/home_screen.dart';
import 'package:skilltrack/features/tutor_management/models/tutor_models.dart';
import 'package:skilltrack/features/tutor_management/repositories/tutor_repository.dart';

class UpcomingMeetingSource implements MentorshipMeetingSource {
  UpcomingMeetingSource(this.link);
  final Uri? link;
  String? checkedRequest;

  @override
  Future<List<MentorshipMeeting>> upcomingMeetings() async => [
    MentorshipMeeting(
      requestId: 'session-1',
      mentorName: 'Mentor Alex',
      startsAt: DateTime(2026, 11, 30, 16),
    ),
  ];

  @override
  Future<Uri?> meetingLink(String requestId) async {
    checkedRequest = requestId;
    return link;
  }
}

void main() {
  for (final hasLink in [true, false]) {
    testWidgets('Upcoming session shows meeting details (link: $hasLink)', (
      tester,
    ) async {
      const url = 'https://meet.google.com/abc-defg-hij';
      final meetings = UpcomingMeetingSource(hasLink ? Uri.parse(url) : null);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            meetings: meetings,
            loadProfile: () async => {
              'full_name': 'Learner',
              'role': 'student',
            },
            onProfile: () async {},
            onLibrary: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final session = find.text('Session with Mentor Alex');
      expect(find.text('Upcoming sessions'), findsOneWidget);
      expect(find.textContaining('30/11/2026'), findsOneWidget);
      expect(find.text(url), findsNothing);
      expect(meetings.checkedRequest, isNull);
      await tester.tap(session);
      await tester.pumpAndSettle();
      expect(meetings.checkedRequest, 'session-1');
      expect(find.text(url), hasLink ? findsOneWidget : findsNothing);
      expect(
        find.text('Join Google Meet'),
        hasLink ? findsOneWidget : findsNothing,
      );
      if (!hasLink) {
        expect(
          find.textContaining('link is currently unavailable'),
          findsOneWidget,
        );
      }
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(session, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('read-only Library navigation does not reload Home sections', (
    tester,
  ) async {
    final repo = FakeDashboard();
    var profiles = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          repository: repo,
          loadProfile: () async {
            profiles++;
            return {'full_name': 'Alex'};
          },
          onProfile: () async {},
          onLibrary: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(repo.calls, 1);
    expect(profiles, 1);
    await tester.tap(find.text('Explore the library'));
    await tester.pumpAndSettle();
    expect(repo.calls, 1);
    expect(profiles, 1);
    await tester.pumpWidget(const SizedBox());
    await repo.changes.close();
  });

  testWidgets('home greets the user and opens the library and profile', (
    tester,
  ) async {
    String? category;
    var libraryOpened = false;
    var profileOpened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          loadProfile: () async => {'full_name': 'Liau'},
          onProfile: () async {
            profileOpened = true;
          },
          onLibrary: (value) async {
            category = value;
            libraryOpened = true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Welcome back, Liau'), findsOneWidget);
    await tester.tap(find.text('Explore the library'));
    await tester.pumpAndSettle();
    expect(libraryOpened, isTrue);
    expect(category, isNull);
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect(profileOpened, isTrue);
  });

  testWidgets('home remains usable if profile request fails', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          loadProfile: () async => throw Exception('offline'),
          onProfile: () async {},
          onLibrary: (_) async {
            opened = true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home fits a small phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: HomeScreen(
          loadProfile: () async => {'full_name': 'Liau'},
          onProfile: () async {},
          onLibrary: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
