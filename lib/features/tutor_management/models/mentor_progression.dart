class MentorProgression {
  MentorProgression.fromJson(Map<String, dynamic> row)
    : status = row['status'] as String,
      skill = row['skill'] as String?,
      previousLevel = row['previousLevel'] as String?,
      targetLevel = row['targetLevel'] as String?,
      matches = {
        for (final item in (row['matches'] as List? ?? const []))
          item['mentorId'] as String: item['skill'] as String,
      };

  final String status;
  final String? skill, previousLevel, targetLevel;
  final Map<String, String> matches;
}
