import 'dart:typed_data';

import '../../../core/constants/app_constants.dart';
import '../../../core/errors/app_exception.dart';

Future<Uint8List> readTaskAttachment(
  Stream<List<int>>? stream, {
  required int declaredSize,
}) async {
  const limit = AppLimits.maxAttachmentBytes;
  const tooLarge = AppException(AppErrorMessages.attachmentTooLarge);
  if (declaredSize > limit) throw tooLarge;
  if (stream == null) throw StateError('File data unavailable');

  final buffer = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (chunk.length > limit - buffer.length) throw tooLarge;
    buffer.add(chunk);
  }
  return buffer.takeBytes();
}

/// Validate both the selected extension and file signature before uploading.
String taskAttachmentMimeType(String name, Uint8List bytes) {
  if (bytes.isEmpty) throw const AppException('The selected file is empty.');
  if (bytes.length > AppLimits.maxAttachmentBytes) {
    throw const AppException(AppErrorMessages.attachmentTooLarge);
  }
  final extension = name.split('.').last.toLowerCase();
  if (!name.contains('.') ||
      !['pdf', 'png', 'jpg', 'jpeg'].contains(extension)) {
    throw const AppException('Choose a PDF, PNG or JPEG attachment.');
  }
  bool starts(List<int> signature) =>
      bytes.length >= signature.length &&
      List.generate(
        signature.length,
        (i) => bytes[i] == signature[i],
      ).every((v) => v);
  final detected = starts([0x25, 0x50, 0x44, 0x46, 0x2d])
      ? 'application/pdf'
      : starts([137, 80, 78, 71, 13, 10, 26, 10])
      ? 'image/png'
      : starts([255, 216, 255])
      ? 'image/jpeg'
      : null;
  final expected = extension == 'pdf'
      ? 'application/pdf'
      : extension == 'png'
      ? 'image/png'
      : 'image/jpeg';
  if (detected != expected) {
    throw const AppException(
      'The file content does not match its PDF, PNG or JPEG extension.',
    );
  }
  return expected;
}
