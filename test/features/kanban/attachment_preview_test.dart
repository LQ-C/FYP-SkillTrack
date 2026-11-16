import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:skilltrack/features/kanban/repositories/kanban_repository.dart';
import 'package:skilltrack/features/kanban/models/task_attachment.dart';
import 'package:skilltrack/features/kanban/viewmodels/kanban_view_model.dart';
import 'package:skilltrack/features/kanban/viewmodels/attachment_image_view_model.dart';
import 'fake_repository.dart';

class PreviewRepository extends FakeKanbanRepository
    implements TaskAttachmentPreviewRepository {
  final changes = StreamController<String?>.broadcast(sync: true);
  Completer<Uint8List>? response;
  bool failDownload = false;
  int downloads = 0;
  @override
  Stream<String?> get attachmentUserChanges => changes.stream;
  @override
  Future<Uint8List> downloadAttachment(TaskAttachment attachment) async {
    downloads++;
    if (failDownload) throw StateError('denied');
    return response != null ? response!.future : Uint8List.fromList([1, 2, 3]);
  }
}

void main() {
  const attachment = TaskAttachment(
    id: 'one',
    taskId: 'task',
    fileName: 'image.png',
    storagePath: 'owner/task/image.png',
  );
  test('image retry reauthorizes and duplicate loads are ignored', () async {
    final repo = PreviewRepository();
    final board = KanbanViewModel(repo);
    final model = AttachmentImageViewModel(board, attachment);
    repo.failDownload = true;
    await model.load();
    expect(model.error, isNotNull);
    repo.failDownload = false;
    repo.response = Completer();
    final pending = model.load();
    await model.load();
    expect(repo.downloads, 2);
    repo.response!.complete(Uint8List.fromList([1]));
    await pending;
    expect(model.bytes, isNotNull);
    expect(model.error, isNull);
    model.dispose();
    board.dispose();
    await repo.changes.close();
  });
  test('account change and disposal reject late image bytes', () async {
    for (final dispose in [false, true]) {
      final repo = PreviewRepository()..response = Completer();
      final board = KanbanViewModel(repo);
      final model = AttachmentImageViewModel(board, attachment);
      final pending = model.load();
      if (dispose) {
        model.dispose();
      } else {
        repo.changes.add('another-user');
      }
      repo.response!.complete(Uint8List.fromList([1]));
      await pending;
      expect(model.bytes, isNull);
      if (!dispose) model.dispose();
      board.dispose();
      await repo.changes.close();
    }
  });
}
