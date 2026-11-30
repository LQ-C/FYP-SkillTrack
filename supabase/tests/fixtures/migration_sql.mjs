import { execFileSync } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';

// These tests deliberately construct pre-baseline database states. Keep the original
// inputs immutable and out of deployable migrations. Requires local Git history.
const oldCommit = 'db8b6ab3f3cbdfe23d932c214c3cef1ae5c17a0d';
const root = fileURLToPath(new URL('../../../', import.meta.url));
const historical = new Set([
  '001_video_transcription.sql',
  '002_video_transcription_discovery.sql',
  '003_consolidate_video_transcripts.sql',
  '004_simplify_video_transcripts.sql',
  '005_save_resource_analysis.sql',
  '006_resource_analysis_queue.sql',
  '007_resource_analysis_scheduler.sql',
  '008_automatic_resource_analysis.sql',
  '009_semantic_resource_recommendations.sql',
  '010_manual_task_recommendations.sql',
  '011_stalled_resource_notifications.sql',
  '012_task_resource_bookmarks.sql',
  '013_resource_extractions.sql',
  '014_resource_image_analysis.sql',
  '015_persistent_task_recommendations.sql',
  '016_replace_generated_task_list.sql',
  'atomic_kanban_writes.sql',
  'atomic_project_and_task_actions.sql',
  'atomic_task_tag_deletion.sql',
  'in_app_notifications.sql',
  'manual_project_milestones.sql',
  'notification_realtime_delete_filter.sql',
  'project_milestones.sql',
  'project_notification_generator.sql',
  'project_notification_stagnation.sql',
  'project_push_notifications.sql',
  'task_deadline_timezone.sql',
  'task_generated_deadline_malaysia.sql',
  'task_meaningful_progress.sql',
  'task_time_tracking.sql',
  'task_write_consistency.sql',
]);
const cache = new Map();

export function migrationSql(file) {
  if (!historical.has(file)) {
    return readFile(new URL('../../migrations/' + file, import.meta.url), 'utf8');
  }
  if (!cache.has(file)) {
    cache.set(file, execFileSync('git', ['show', oldCommit + ':supabase/migrations/' + file],
      { cwd: root, encoding: 'utf8' }));
  }
  return cache.get(file);
}
