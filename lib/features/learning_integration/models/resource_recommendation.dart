class ResourceRecommendation {
  const ResourceRecommendation({
    required this.resourceId,
    required this.title,
    required this.summary,
    required this.type,
    this.mentorId,
    this.mentorName,
    this.hasAccess = true,
  });
  final String resourceId;
  final String title;
  final String summary;
  final String type;
  final String? mentorId, mentorName;
  final bool hasAccess;

  factory ResourceRecommendation.fromMap(
    Map<String, dynamic> map, {
    bool requireAccess = false,
  }) {
    final id = map['resource_id'];
    final title = map['title'];
    final summary = map['summary'];
    final type = map['type'];
    if (requireAccess &&
        (map['has_access'] is! bool ||
            map['mentor_id'] is! String ||
            map['mentor_name'] is! String ||
            (map['mentor_id'] as String).isEmpty)) {
      throw const FormatException('Invalid recommendation access');
    }
    if (id is! String ||
        id.isEmpty ||
        title is! String ||
        title.trim().isEmpty ||
        summary is! String ||
        type is! String) {
      throw const FormatException('Invalid recommendation');
    }
    return ResourceRecommendation(
      resourceId: id,
      title: title,
      summary: summary,
      type: type,
      mentorId: map['mentor_id'] as String?,
      mentorName: map['mentor_name'] as String?,
      hasAccess: map['has_access'] is bool
          ? map['has_access'] as bool
          : !requireAccess,
    );
  }
}

class SavedTaskRecommendations {
  const SavedTaskRecommendations({
    required this.generated,
    required this.items,
    this.stalledAt,
  });
  final bool generated;
  final List<ResourceRecommendation> items;
  final DateTime? stalledAt;
  factory SavedTaskRecommendations.fromMap(Map<String, dynamic> map) {
    if (map['generated'] is! bool || map['recommendations'] is! List) {
      throw const FormatException('Invalid saved recommendations');
    }
    return SavedTaskRecommendations(
      generated: map['generated'] as bool,
      stalledAt: DateTime.tryParse(map['stalled_at']?.toString() ?? ''),
      items: List.unmodifiable(
        (map['recommendations'] as List).map(
          (row) => ResourceRecommendation.fromMap(
            Map<String, dynamic>.from(row as Map),
            requireAccess: true,
          ),
        ),
      ),
    );
  }
}
