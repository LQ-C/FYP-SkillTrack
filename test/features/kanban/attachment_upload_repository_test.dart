import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:skilltrack/features/kanban/repositories/supabase_kanban_repository.dart';

class AttachmentRepository extends SupabaseKanbanRepository {
  AttachmentRepository(super.client);
  @override
  String get currentUserId => 'owner';
}

void main() {
  for (final lost in [false, true]) {
    test(
      'upload uses detected MIME and preserves committed metadata lost=$lost',
      () async {
        String? path;
        final calls = <String>[];
        final transport = MockClient((request) async {
          calls.add('${request.method} ${request.url.path}');
          if (request.url.path.startsWith('/storage/v1/object/') &&
              request.method == 'POST') {
            expect(request.body, contains('application/pdf'));
            return http.Response('{"Key":"saved"}', 200);
          }
          Map<String, dynamic> row() => {
            'id': 'attachment',
            'task_id': 'task',
            'file_name': 'example.pdf',
            'storage_path': path,
            'mime_type': 'application/pdf',
            'file_size_bytes': 5,
            'created_at': '2026-11-16T00:00:00Z',
          };
          if (request.url.path.endsWith('/register_task_attachment')) {
            final body = jsonDecode(request.body) as Map;
            expect(body['p_mime_type'], 'application/pdf');
            path = body['p_storage_path'] as String;
            if (lost) {
              return http.Response(
                '{"message":"lost response","code":"XX000"}',
                500,
              );
            }
            return http.Response(
              jsonEncode(row()),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          if (request.url.path.endsWith('/task_attachments')) {
            return http.Response(
              jsonEncode(row()),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          fail('Unexpected request: ${request.method} ${request.url.path}');
        });
        final client = SupabaseClient(
          'https://test.supabase.co',
          'test-key',
          httpClient: transport,
        );
        final repo = AttachmentRepository(client);
        final saved = await repo.uploadAttachment(
          'task',
          'example.pdf',
          Uint8List.fromList([37, 80, 68, 70, 45]),
          'application/octet-stream',
        );
        expect(saved.id, 'attachment');
        expect(path, startsWith('owner/task/'));
        expect(calls.any((c) => c.startsWith('DELETE')), isFalse);
        expect(
          calls.where((c) => c.contains('/task_attachments')).length,
          lost ? 1 : 0,
        );
        await client.dispose();
      },
    );
  }
}
