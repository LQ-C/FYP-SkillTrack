import 'dart:async';
import 'dart:typed_data';
import '../../../core/utils/view_model.dart';
import '../models/task_attachment.dart';
import 'kanban_view_model.dart';

class AttachmentImageViewModel extends ViewModel {
  AttachmentImageViewModel(this.board, this.attachment)
    : owner = board.attachmentUserId {
    session = board.attachmentUserChanges.listen((id) {
      if (id != owner) {
        version++;
        update(() {
          bytes = null;
          loading = false;
          error = 'Your account changed. Reopen the attachment.';
        });
      }
    });
  }
  final KanbanViewModel board;
  final TaskAttachment attachment;
  final String? owner;
  StreamSubscription<String?>? session;
  Uint8List? bytes;
  String? error;
  bool loading = false;
  int version = 0;
  Future<void> load() async {
    if (loading || board.attachmentUserId != owner || owner == null) return;
    final request = ++version;
    bool valid() =>
        isActive && request == version && board.attachmentUserId == owner;
    update(() {
      loading = true;
      error = null;
      bytes = null;
    });
    try {
      final data = await board.downloadAttachment(attachment);
      if (valid()) update(() => bytes = data);
    } catch (_) {
      if (valid()) {
        update(
          () => error =
              'Could not load image. Check your access and connection, then retry.',
        );
      }
    } finally {
      if (valid()) update(() => loading = false);
    }
  }

  @override
  void dispose() {
    version++;
    bytes = null;
    session?.cancel();
    super.dispose();
  }
}
