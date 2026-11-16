import 'dart:async';
import 'package:flutter/material.dart';
import '../models/task_attachment.dart';
import '../viewmodels/kanban_view_model.dart';
import '../viewmodels/attachment_image_view_model.dart';

class AttachmentImageScreen extends StatefulWidget {
  const AttachmentImageScreen({
    super.key,
    required this.attachment,
    required this.board,
  });
  final TaskAttachment attachment;
  final KanbanViewModel board;
  @override
  State<AttachmentImageScreen> createState() => _AttachmentImageScreenState();
}

class _AttachmentImageScreenState extends State<AttachmentImageScreen> {
  late final model = AttachmentImageViewModel(widget.board, widget.attachment);
  final images = <ImageProvider>{};
  @override
  void initState() {
    super.initState();
    model.load();
  }

  @override
  void dispose() {
    model.dispose();
    for (final image in images) {
      unawaited(image.evict());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.attachment.fileName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    ),
    body: SafeArea(
      child: AnimatedBuilder(
        animation: model,
        builder: (context, _) {
          final bytes = model.bytes;
          if (model.loading) {
            return const Center(
              child: CircularProgressIndicator(semanticsLabel: 'Loading image'),
            );
          }
          if (bytes == null) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(model.error ?? 'Image unavailable.'),
                  ),
                  FilledButton(
                    onPressed: model.load,
                    child: const Text('Retry image'),
                  ),
                ],
              ),
            );
          }
          final provider = MemoryImage(bytes);
          images.add(provider);
          return InteractiveViewer(
            minScale: 1,
            maxScale: 5,
            child: SizedBox.expand(
              child: Image(
                image: provider,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('This image could not be displayed.'),
                      TextButton(
                        onPressed: model.load,
                        child: const Text('Retry image'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}
