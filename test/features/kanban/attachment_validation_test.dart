import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:skilltrack/features/kanban/services/attachment_reader.dart';
import 'package:skilltrack/core/constants/app_constants.dart';
import 'package:skilltrack/core/errors/app_exception.dart';

void main() {
  test('supported extensions require matching signatures and infer MIME', () {
    for (final entry in {
      'document.PDF': ([37, 80, 68, 70, 45], 'application/pdf'),
      'image.png': ([137, 80, 78, 71, 13, 10, 26, 10], 'image/png'),
      'image.jpg': ([255, 216, 255, 224], 'image/jpeg'),
      'image.jpeg': ([255, 216, 255, 225], 'image/jpeg'),
    }.entries) {
      expect(
        taskAttachmentMimeType(entry.key, Uint8List.fromList(entry.value.$1)),
        entry.value.$2,
      );
    }
  });
  test('empty, unsupported, spoofed and truncated files are rejected', () {
    for (final entry in {
      'empty.pdf': <int>[],
      'file.exe': [37, 80, 68, 70, 45],
      'fake.png': [37, 80, 68, 70, 45],
      'fake.pdf': [1, 2, 3],
      'short.jpg': [255, 216],
    }.entries) {
      expect(
        () =>
            taskAttachmentMimeType(entry.key, Uint8List.fromList(entry.value)),
        throwsA(isA<AppException>()),
      );
    }
  });
  test('stream and validation preserve exact size boundary', () async {
    final bytes = Uint8List(AppLimits.maxAttachmentBytes)
      ..setAll(0, [37, 80, 68, 70, 45]);
    expect(taskAttachmentMimeType('large.pdf', bytes), 'application/pdf');
    expect(
      await readTaskAttachment(Stream.value(bytes), declaredSize: bytes.length),
      hasLength(bytes.length),
    );
    expect(
      () => taskAttachmentMimeType('large.pdf', Uint8List(bytes.length + 1)),
      throwsA(isA<AppException>()),
    );
    await expectLater(
      readTaskAttachment(Stream.value([1]), declaredSize: bytes.length + 1),
      throwsA(isA<AppException>()),
    );
  });
}
