-- An ordinary stalled alert can have no recommendation to look up.
begin;

create or replace function public.enqueue_stalled_period_alert(
  p_task_id uuid,p_user_id uuid,p_stalled_at timestamptz,
  p_resource_id uuid default null,p_resource_version text default null,p_task_version text default null)
returns boolean language plpgsql security invoker set search_path='' set timezone='UTC' as $$
declare ctx record; prefs record; resource_title text; category text; episode text;
  use_recommendation boolean := false; payload jsonb;
begin
  select t.*,b.project_id,p.owner_id into ctx from public.kanban_tasks t
    join public.kanban_boards b on b.id=t.board_id join public.projects p on p.id=b.project_id
    where t.id=p_task_id and p.owner_id=p_user_id and p.status='active'
      and not b.is_archived and not t.is_archived and t.status<>'completed'
      and t.is_stalled and t.stalled_at=p_stalled_at
    for update of t for share of b,p;
  if not found or public.stalled_period_alert_state(p_task_id,p_user_id,p_stalled_at)<>'eligible' then return false; end if;
  select stalled_task_enabled,recommendation_enabled into prefs
    from public.notification_preferences where user_id=p_user_id for share;
  if p_resource_id is not null and coalesce(prefs.recommendation_enabled,true) then
    -- Locks prevent a concurrent hide/edit from racing the final check/insert.
    perform 1 from public.learning_resources where id=p_resource_id for share;
    perform 1 from public.resource_index where resource_id=p_resource_id for share;
    perform 1 from public.resource_embeddings where resource_id=p_resource_id for share;
    perform 1 from storage.objects o join public.video_transcripts t
      on o.id::text=t.source_file_id where t.resource_id=p_resource_id::text for share of o;
    select s.title into resource_title from public.recommendation_index_sources s
      join public.resource_embeddings e on e.resource_id=s.resource_id
      where s.resource_id=p_resource_id and s.source_version=p_resource_version
        and e.status='ready' and e.indexed_version=s.source_version
        and exists(select 1 from public.recommendation_previews_for_recipient(p_task_id,p_user_id,array[p_resource_id]))
        and exists(select 1 from public.recommendation_load_owned_task(p_task_id,p_user_id) t
          where t.is_stalled and t.source_version=p_task_version);
    use_recommendation := found;
  end if;
  if not use_recommendation and not coalesce(prefs.stalled_task_enabled,true) then return false; end if;
  category := case when use_recommendation then 'LEARNING_RESOURCE_RECOMMENDATION' else 'STALLED_TASK' end;
  episode := to_char(p_stalled_at at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"');
  payload := jsonb_build_object('user_id',p_user_id,'type',category,
    'context_type',case when use_recommendation then 'RECOMMENDATION' else 'TASK' end,
    'project_id',ctx.project_id,'board_id',ctx.board_id,'task_id',p_task_id,
    'title',case when use_recommendation then 'Resources to help you get unstuck' else 'Task may be stalled' end,
    'message',case when use_recommendation then format('“%s” may help with “%s”.',left(resource_title,150),left(ctx.title,150))
      else format('“%s” has a stagnation score of %s/100.',ctx.title,ctx.stagnation_score) end,
    'unique_key',lower(category)||':'||p_task_id::text||':'||episode,
    'action_data',case when use_recommendation then jsonb_build_object('section','learning_resources','resource_id',p_resource_id,'stalled_at',episode)
      else jsonb_build_object('stalled_at',episode) end);
  return public.enqueue_app_notification(payload);
end $$;

commit;
