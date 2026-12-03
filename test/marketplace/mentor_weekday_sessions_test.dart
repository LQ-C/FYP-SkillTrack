import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:skilltrack/features/tutor_management/widgets/session_booking_dialog.dart';
import 'package:skilltrack/features/tutor_management/models/tutor_models.dart';
import 'package:skilltrack/features/tutor_management/views/mentor_detail_screen.dart';

MentorSlot slot(String id, DateTime start) => MentorSlot.fromJson({
  'id': id,
  'starts_at': start.toIso8601String(),
  'ends_at': start.add(const Duration(hours: 1)).toIso8601String(),
});

void main() {
  test('groups all dates under their weekdays and orders slots by time', () {
    final monday = DateTime(2026, 11, 9, 9);
    final sessions = [
      slot('later-monday', monday.add(const Duration(days: 7))),
      slot('tuesday', monday.add(const Duration(days: 1))),
      slot('monday', monday),
      slot('same-day-later', monday.add(const Duration(hours: 2))),
    ];
    expect(sessionsByWeekday(sessions).map((day) => day.map((s) => s.id)), [
      ['monday', 'same-day-later', 'later-monday'],
      ['tuesday'],
    ]);
    expect(sessionsByWeekday([]), isEmpty);
  });
  testWidgets('shows the mentor’s hours and books in Malaysia time', (
    tester,
  ) async {
    MentorSlot scheduledSlot(String id, DateTime start) => MentorSlot.fromJson({
      'id': id,
      'starts_at': start.toIso8601String(),
      'ends_at': start.add(const Duration(hours: 1)).toIso8601String(),
      'utc_offset_minutes': 720,
      'window_start': 6 * 60,
      'window_end': 16 * 60,
    });
    final first = scheduledSlot('seven', DateTime.utc(2026, 11, 8, 23));
    final second = scheduledSlot('eight', DateTime.utc(2026, 11, 9));
    final nextWeek = scheduledSlot('next-week', DateTime.utc(2026, 11, 16, 2));
    MentorSlot? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showDialog<MentorSlot>(
                  context: context,
                  builder: (_) =>
                      SessionBookingDialog(sessions: [first, second, nextWeek]),
                );
              },
              child: Text(weekdaySessionTime(context, first, last: second)),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Monday · 6:00 AM–4:00 PM'));
    await tester.pumpAndSettle();
    expect(find.textContaining('November 9, 2026'), findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<MentorSlot>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('8:00 AM–9:00 AM').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<DateTime>));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('November 16, 2026').last);
    await tester.pumpAndSettle();
    expect(find.text('8:00 AM–9:00 AM'), findsNothing);
    expect(find.text('10:00 AM–11:00 AM'), findsOneWidget);
    await tester.tap(find.text('Confirm booking'));
    await tester.pumpAndSettle();
    expect(result?.id, 'next-week');
  });
}
