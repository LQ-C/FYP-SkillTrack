import '../../../app/widgets/category_dropdown.dart';
import 'package:flutter/material.dart';
import 'package:skilltrack/app/widgets/notice.dart';
import 'package:skilltrack/core/constants/content_options.dart';
import 'package:skilltrack/features/educational_content/utils/content_validation.dart';
import '../models/tutor_models.dart';
import '../repositories/tutor_repository.dart';
import '../viewmodels/tutor_view_model.dart';
import 'weekly_availability_field.dart';

String sessionTime(BuildContext context, DateTime date) {
  final l = MaterialLocalizations.of(context);
  return '${l.formatMediumDate(date)} · ${l.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
}

class TutorProfileEditor extends StatefulWidget {
  const TutorProfileEditor({
    super.key,
    required this.repository,
    required this.profile,
  });
  final TutorRepository repository;
  final TutorProfile profile;
  @override
  State<TutorProfileEditor> createState() => _TutorProfileEditorState();
}

class _TutorProfileEditorState extends State<TutorProfileEditor> {
  final form = GlobalKey<FormState>();
  final expertiseCategories = [
    for (final category in contentCategories)
      if (category != 'Other') category,
  ];
  final expertise = <int, ({String? category, String? level})>{};
  int nextExpertiseId = 0;
  final credential = TextEditingController(),
      meetLink = TextEditingController();
  bool busy = false, dirty = false;
  String? error;
  late List<WeeklyAvailability> availability;
  late int utcOffsetMinutes;
  @override
  void initState() {
    super.initState();
    final offering = RegExp(r'^(.+?)\s*[-–—:]\s*(\w+)$');
    for (final entry in widget.profile.expertise.split(RegExp(r'[\n;]+'))) {
      final match = offering.firstMatch(entry.trim());
      if (match == null) continue;
      final category = expertiseCategories
          .where(
            (value) => value.toLowerCase() == match[1]!.trim().toLowerCase(),
          )
          .firstOrNull;
      final level = contentLevels
          .where((value) => value.toLowerCase() == match[2]!.toLowerCase())
          .firstOrNull;
      if (category == null || level == null) continue;
      if (expertise.values.any((entry) => entry.category == category)) continue;
      expertise[nextExpertiseId++] = (category: category, level: level);
    }
    if (expertise.isEmpty) {
      expertise[nextExpertiseId++] = (category: null, level: null);
    }
    credential.text = widget.profile.credentialUrl;
    meetLink.text = widget.profile.meetUrl;
    availability = List.of(widget.profile.availability);
    utcOffsetMinutes =
        widget.profile.utcOffsetMinutes ??
        DateTime.now().timeZoneOffset.inMinutes;
  }

  @override
  void dispose() {
    for (final c in [credential, meetLink]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> save(bool submit) async {
    if (busy) return;
    if (!form.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.repository.publishWithSchedule(
        headline: expertise.values.first.category!,
        expertise: expertise.values
            .where((entry) => entry.category != null)
            .map((entry) => '${entry.category} - ${entry.level}')
            .join('\n'),
        experience: widget.profile.experience.trim(),
        credentialUrl: credential.text.trim(),
        meetUrl: meetLink.text.trim(),
        preferences: '',
        availability: availability,
        utcOffsetMinutes: utcOffsetMinutes,
      );
      if (!mounted) return;
      setState(() => dirty = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context, true);
      });
    } catch (e) {
      if (mounted) setState(() => error = tutorError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> leave() async {
    if (busy) return;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard unsaved changes?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) {
      setState(() => dirty = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context);
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !dirty && !busy,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop) leave();
    },
    child: Scaffold(
      appBar: AppBar(title: const Text('Mentor profile')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Form(
              key: form,
              onChanged: () {
                if (!dirty) setState(() => dirty = true);
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Share your expertise',
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Choose the areas you teach and the level for each. Students can see your expertise in Explore. No qualification upload or administrator approval is required.',
                  ),
                  const SizedBox(height: 20),
                  if (error != null) Notice(error!, error: true),
                  for (final entry in expertise.entries)
                    Padding(
                      key: ValueKey(entry.key),
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          categoryDropdown(
                            context: context,
                            label: 'Areas of expertise',
                            value: entry.value.category,
                            options: [
                              for (final category in expertiseCategories)
                                if (category == entry.value.category ||
                                    !expertise.values.any(
                                      (value) => value.category == category,
                                    ))
                                  category,
                            ],
                            validator: (value) =>
                                value == null &&
                                    (entry.key == expertise.keys.first ||
                                        entry.value.level != null)
                                ? 'Select an area of expertise.'
                                : null,
                            onChanged: busy
                                ? null
                                : (value) => setState(() {
                                    expertise[entry.key] = (
                                      category: value,
                                      level: entry.value.level,
                                    );
                                    dirty = true;
                                  }),
                          ),
                          const SizedBox(height: 8),
                          categoryDropdown(
                            context: context,
                            label: 'Expertise level',
                            value: entry.value.level,
                            options: contentLevels,
                            validator: (value) =>
                                value == null && entry.value.category != null
                                ? 'Select an expertise level.'
                                : null,
                            onChanged: busy
                                ? null
                                : (value) => setState(() {
                                    expertise[entry.key] = (
                                      category: entry.value.category,
                                      level: value,
                                    );
                                    dirty = true;
                                  }),
                          ),
                          if (entry.key != expertise.keys.first)
                            TextButton.icon(
                              onPressed: busy
                                  ? null
                                  : () => setState(() {
                                      expertise.remove(entry.key);
                                      dirty = true;
                                    }),
                              icon: const Icon(Icons.remove_circle_outline),
                              label: const Text('Remove area'),
                            ),
                        ],
                      ),
                    ),
                  OutlinedButton.icon(
                    onPressed:
                        busy || expertise.length == expertiseCategories.length
                        ? null
                        : () => setState(() {
                            expertise[nextExpertiseId++] = (
                              category: null,
                              level: null,
                            );
                            dirty = true;
                          }),
                    icon: const Icon(Icons.add),
                    label: const Text('Add expertise area'),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: credential,
                    enabled: !busy,
                    maxLength: 2000,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'Portfolio link (optional)',
                      helperText: 'Use an HTTPS portfolio link.',
                    ),
                    validator: (v) => contentLink(v, required: false),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: meetLink,
                    enabled: !busy,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'Google Meet link',
                      helperText:
                          'Visible to learners with confirmed, paid sessions.',
                      helperMaxLines: 2,
                    ),
                    validator: (value) {
                      final url = value?.trim() ?? '';
                      if (url.isEmpty ||
                          RegExp(
                            r'^https://meet\.google\.com/[a-z]{3}-[a-z]{4}-[a-z]{3}$',
                          ).hasMatch(url)) {
                        return null;
                      }
                      return 'Enter a Google Meet link like https://meet.google.com/abc-defg-hij.';
                    },
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Weekly availability',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Select your free days and times. Students choose a session of up to one hour within your free times for the next four weeks. Existing session requests are kept when you change your schedule.',
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Schedule time zone: UTC${utcOffsetMinutes < 0 ? '-' : '+'}${(utcOffsetMinutes.abs() ~/ 60).toString().padLeft(2, '0')}:${(utcOffsetMinutes.abs() % 60).toString().padLeft(2, '0')} (fixed offset)',
                  ),
                  const SizedBox(height: 12),
                  WeeklyAvailabilityField(
                    initial: availability,
                    enabled: !busy,
                    onChanged: (value) => setState(() {
                      availability = value;
                      dirty = true;
                    }),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: busy ? null : () => save(true),
                    child: Text(
                      busy ? 'Publishing…' : 'Publish profile to Explore',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class SlotDialog extends StatefulWidget {
  const SlotDialog({super.key, this.slot});
  final MentorSlot? slot;
  @override
  State<SlotDialog> createState() => _SlotDialogState();
}

class _SlotDialogState extends State<SlotDialog> {
  DateTime? start;
  int minutes = 60;
  String? error;
  @override
  void initState() {
    super.initState();
    start = widget.slot?.start;
    minutes = widget.slot?.end.difference(widget.slot!.start).inMinutes ?? 60;
  }

  Future<void> pick() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: start != null && start!.isAfter(now) ? start! : now,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 2),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(start ?? now),
    );
    if (time == null || !mounted) return;
    setState(
      () => start = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.slot == null ? 'Add availability' : 'Edit availability'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Times use your device’s local time zone.'),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: pick,
            child: Text(
              start == null
                  ? 'Choose date and time'
                  : sessionTime(context, start!),
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: minutes,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Duration'),
            items:
                ({
                      ...[30, 60, 90, 120, 180, 240, 480],
                      minutes,
                    }.toList()..sort())
                    .map(
                      (n) =>
                          DropdownMenuItem(value: n, child: Text('$n minutes')),
                    )
                    .toList(),
            onChanged: (v) => setState(() => minutes = v!),
          ),
          if (error != null)
            Text(error!, style: const TextStyle(color: Colors.red)),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (start == null || !start!.isAfter(DateTime.now())) {
            setState(() => error = 'Choose a future date and time.');
            return;
          }
          Navigator.pop(context, (
            start: start!,
            end: start!.add(Duration(minutes: minutes)),
          ));
        },
        child: const Text('Save slot'),
      ),
    ],
  );
}

class MentorshipMessageDialog extends StatefulWidget {
  const MentorshipMessageDialog({super.key, this.review = false});
  final bool review;
  @override
  State<MentorshipMessageDialog> createState() =>
      _MentorshipMessageDialogState();
}

class _MentorshipMessageDialogState extends State<MentorshipMessageDialog> {
  final form = GlobalKey<FormState>();
  final text = TextEditingController();
  int? rating;
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.review ? 'Review your mentor' : 'Request mentorship'),
    content: SingleChildScrollView(
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.review) ...[
              FormField<int>(
                validator: (value) =>
                    value == null ? 'Choose a star rating.' : null,
                builder: (field) => InputDecorator(
                  decoration: InputDecoration(
                    labelText: 'Star rating',
                    errorText: field.errorText,
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                  ),
                  child: Row(
                    children: [
                      for (var stars = 1; stars <= 5; stars++)
                        Expanded(
                          child: Semantics(
                            selected: stars == field.value,
                            child: IconButton(
                              tooltip: stars == 1 ? '1 star' : '$stars stars',
                              color: Theme.of(context).colorScheme.primary,
                              icon: Icon(
                                stars <= (field.value ?? 0)
                                    ? Icons.star_rounded
                                    : Icons.star_outline_rounded,
                              ),
                              onPressed: () {
                                rating = stars;
                                field.didChange(stars);
                              },
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            TextFormField(
              controller: text,
              maxLines: 4,
              maxLength: 1000,
              decoration: InputDecoration(
                labelText: widget.review
                    ? 'Your feedback'
                    : 'What would you like to learn?',
              ),
              validator: (v) => contentText(
                v,
                widget.review ? 'Feedback' : 'Message',
                10,
                1000,
              ),
            ),
            if (widget.review)
              const Text(
                'Your rating and feedback will be visible to other learners.',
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
        onPressed: () {
          if (form.currentState!.validate()) {
            Navigator.pop(context, (
              text: text.text.trim(),
              rating: rating ?? 5,
            ));
          }
        },
        child: Text(widget.review ? 'Submit review' : 'Submit'),
      ),
    ],
  );
}
