import 'package:flutter/material.dart';
import 'package:skilltrack/core/utils/date_formatter.dart';
import '../models/tutor_models.dart';

String bookingTime(BuildContext context, DateTime value) =>
    MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(DateFormatter.malaysiaTime(value)),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );

class SessionBookingDialog extends StatefulWidget {
  const SessionBookingDialog({super.key, required this.sessions, this.price});
  final List<MentorSlot> sessions;
  final String? price;
  @override
  State<SessionBookingDialog> createState() => _SessionBookingDialogState();
}

class _SessionBookingDialogState extends State<SessionBookingDialog> {
  late final sessionsByDate = <DateTime, List<MentorSlot>>{};
  late DateTime selectedDate;
  late MentorSlot selected;

  @override
  void initState() {
    super.initState();
    final sorted = [...widget.sessions]
      ..sort((a, b) => a.start.compareTo(b.start));
    for (final slot in sorted) {
      final date = DateUtils.dateOnly(DateFormatter.malaysiaTime(slot.start));
      (sessionsByDate[date] ??= []).add(slot);
    }
    selectedDate = sessionsByDate.keys.first;
    selected = sessionsByDate[selectedDate]!.first;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Choose and confirm your session'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<DateTime>(
                initialValue: selectedDate,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Session date'),
                items: [
                  for (final date in sessionsByDate.keys)
                    DropdownMenuItem(
                      value: date,
                      child: Text(
                        MaterialLocalizations.of(context).formatFullDate(date),
                      ),
                    ),
                ],
                onChanged: (date) {
                  if (date == null) return;
                  setState(() {
                    selectedDate = date;
                    selected = sessionsByDate[date]!.first;
                  });
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<MentorSlot>(
                key: ValueKey(selectedDate),
                initialValue: selected,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Available session time (MYT)',
                ),
                items: [
                  for (final slot in sessionsByDate[selectedDate]!)
                    DropdownMenuItem(
                      value: slot,
                      child: Text(
                        '${bookingTime(context, slot.start)}–${bookingTime(context, slot.end)}',
                      ),
                    ),
                ],
                onChanged: (value) => setState(() => selected = value!),
              ),
              const SizedBox(height: 12),
              Text(
                'Duration: ${selected.end.difference(selected.start).inMinutes} minutes',
              ),
              const SizedBox(height: 16),
              const Text(
                'The selected time is confirmed when you finish booking.',
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, selected),
          child: Text(
            widget.price == null
                ? 'Confirm booking'
                : 'Continue to pay ${widget.price}',
          ),
        ),
      ],
    );
  }
}
