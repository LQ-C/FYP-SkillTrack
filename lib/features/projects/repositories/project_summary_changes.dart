import 'dart:async';

/// Shared by repositories using the same signed-in app client. Events carry
/// only the owner ID; dashboards always reload authoritative project data.
class ProjectSummaryChanges {
  final _changes = StreamController<String>.broadcast(sync: true);
  Stream<String> get projectChanges => _changes.stream;

  Future<T> track<T>(String? owner, Future<T> Function() write) async {
    final result = await write();
    if (owner != null) _changes.add(owner);
    return result;
  }
}

abstract interface class ProjectSummarySource {
  Stream<String> get projectChanges;
}
