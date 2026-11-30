-- After 022 and the integrated marketplace/notification schema.
-- Metadata only: full learning_resources and Storage RLS remain unchanged.
begin;
create function public.recommendation_discovery(p_task_id uuid)
returns table(id uuid,title text,summary text,kind text,updated_at timestamptz,
 mentor_id uuid,mentor_name text,has_access boolean)
language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not public.owns_bookmark_task(p_task_id) then
  raise exception 'Task access denied' using errcode='42501'; end if;
 if not public.is_verified_account() or not (public.is_student_account() or public.can_author_content()) then
  raise exception 'Verified account required' using errcode='42501'; end if;
 return query select r.id,r.title::text,left(coalesce(r.summary,''),500),r.kind::text,r.updated_at,
  r.author_id,r.author_name::text,coalesce(public.can_read_mentor_resource(r.author_id,r.status,r.moderation_hidden),false)
 from public.learning_resources r
 join public.recommendation_index_sources src on src.resource_id=r.id
 join public.resource_embeddings e on e.resource_id=r.id and e.indexed_version=src.source_version
 where r.status='published' and not r.moderation_hidden
  and public.is_content_publisher(r.author_id)
  and (r.author_id=auth.uid() or exists(select 1 from public.tutor_profiles t where t.user_id=r.author_id and t.is_listed))
  and e.status='ready' and e.model_id='gte-small' and e.text_version='skilltrack-v1-chunk400-mean-l2'
 order by r.id;
end $$;

-- Backend-only recipient context, restored on both success and failure.
create function public.recommendation_previews_for_recipient(p_task_id uuid,p_user_id uuid,p_ids uuid[] default null)
returns table(id uuid,title text,summary text,kind text,updated_at timestamptz,
 mentor_id uuid,mentor_name text,has_access boolean)
language plpgsql security definer set search_path='' as $$
declare previous_claims text:=current_setting('request.jwt.claims',true);
 previous_sub text:=current_setting('request.jwt.claim.sub',true);
 previous_role text:=current_setting('request.jwt.claim.role',true); claims jsonb;
begin
 select jsonb_build_object('sub',u.id,'role','authenticated','aud','authenticated','aal','aal1','email',u.email,
  'app_metadata',coalesce(u.raw_app_meta_data,'{}'::jsonb),'user_metadata',coalesce(u.raw_user_meta_data,'{}'::jsonb)) into claims
 from auth.users u where u.id=p_user_id;
 if claims is null then return; end if;
 perform set_config('request.jwt.claims',claims::text,true);
 perform set_config('request.jwt.claim.sub',p_user_id::text,true);
 perform set_config('request.jwt.claim.role','authenticated',true);
 return query select d.* from public.recommendation_discovery(p_task_id) d
 where p_ids is null or d.id=any(p_ids) order by d.id;
 perform set_config('request.jwt.claims',coalesce(previous_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(previous_sub,''),true);
 perform set_config('request.jwt.claim.role',coalesce(previous_role,''),true);
exception when others then
 perform set_config('request.jwt.claims',coalesce(previous_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(previous_sub,''),true);
 perform set_config('request.jwt.claim.role',coalesce(previous_role,''),true);
 raise;
end $$;

create or replace function public.match_resource_embeddings(
  p_task_id uuid,p_user_id uuid,p_mode text,p_task_version text,p_visible_ids uuid[],
  p_embedding extensions.vector(384),p_model_id text,p_text_version text,
  p_keywords text[],p_topic_tags text[],p_frameworks text[],p_domains text[],
  p_min_similarity double precision default 0.65,p_min_score double precision default 0.5,
  p_semantic_weight double precision default 0.75,p_keyword_weight double precision default 0.7)
returns table(resource_id uuid,similarity double precision,score double precision,
  lexical_score double precision,source_version text,title text,summary text,resource_type text,resource_updated_at timestamptz)
language plpgsql stable security invoker set search_path='' as $$
declare query_focus jsonb;
begin
  if p_embedding is null or extensions.vector_dims(p_embedding) <> 384
    or extensions.vector_norm(p_embedding) <= 0 or p_model_id is distinct from 'gte-small'
    or p_text_version is distinct from 'skilltrack-v1-chunk400-mean-l2'
    or p_keywords is null or p_topic_tags is null or p_frameworks is null or p_domains is null
    or p_min_similarity is null or p_min_score is null or p_semantic_weight is null or p_keyword_weight is null
    or not (p_min_similarity between 0 and 1 and p_min_score between 0 and 1
      and p_semantic_weight between 0 and 1 and p_keyword_weight between 0 and 1) then
    raise exception 'Invalid search configuration or vector' using errcode='22023';
  end if;
  select public.recommendation_focus(concat_ws(' ',t.title,t.description)) into query_focus
  from public.recommendation_load_owned_task(p_task_id,p_user_id,p_mode) t
  where (p_mode='manual' or t.is_stalled) and t.source_version=p_task_version;
  if not found then return; end if;
  return query
  -- Exact search over the eligible set is deliberate at the initial marketplace
  -- scale. ANN oversampling followed by filtering could starve the top three.
  with discovery as materialized (
    select id from public.recommendation_previews_for_recipient(p_task_id,p_user_id,p_visible_ids)
  ), eligible as materialized (
    select e.*,r.title,r.summary,r.resource_type,r.resource_updated_at from public.resource_embeddings e join public.recommendation_index_sources r
      on r.resource_id=e.resource_id and r.source_version=e.indexed_version
    join discovery d on d.id=e.resource_id
    where e.status='ready' and e.resource_id=any(p_visible_ids) and e.model_id=p_model_id and e.text_version=p_text_version
      and (cardinality(p_domains)=0 or cardinality(e.domains)=0 or e.domains && p_domains)
      and (cardinality(p_frameworks)=0 or cardinality(e.frameworks)=0 or e.frameworks && p_frameworks)
  -- Materialize once so filtering, ordering and output do not repeat parsing.
  ), measured as materialized (
    select e.resource_id,e.source_version,e.title,e.summary,e.resource_type,e.resource_updated_at,e.frameworks,
      greatest(-1.0,least(1.0,1-(e.embedding operator(extensions.<=>) p_embedding)))::double precision sim,
      public.recommendation_focus_score(query_focus,e.title,e.summary,e.keywords,p_keyword_weight) lex
    from eligible e
  ), ranked as (
    select m.*,p_semantic_weight*m.sim+(1-p_semantic_weight)*m.lex rank_score from measured m
    where m.sim>=p_min_similarity and m.lex is not null
  )
  select r.resource_id,r.sim,r.rank_score,r.lex,r.source_version,r.title,r.summary,r.resource_type,r.resource_updated_at from ranked r
  where r.rank_score>=p_min_score order by r.rank_score desc,r.sim desc,r.resource_id limit 3;
end $$;
create or replace function public.read_task_recommendations(p_task_id uuid,p_user_id uuid)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare s public.task_recommendation_sets%rowtype; task public.kanban_tasks%rowtype; items jsonb; sources jsonb;
begin
 select t.* into task from public.kanban_tasks t join public.kanban_boards b on b.id=t.board_id
 join public.projects p on p.id=b.project_id where t.id=p_task_id and p.owner_id=p_user_id;
 if not found then raise exception 'Task access denied' using errcode='42501'; end if;
 select * into s from public.task_recommendation_sets where task_id=p_task_id;
 select coalesce(jsonb_agg(jsonb_build_object('resource_id',r.id,'title',r.title,'summary',coalesce(r.summary,''),'type',r.kind,'mentor_id',r.mentor_id,'mentor_name',r.mentor_name,'has_access',r.has_access) order by i.position),'[]'),
 coalesce(jsonb_agg(jsonb_build_object('resource_id',r.id,'source_version',i.source_version) order by i.position),'[]') into items,sources
 from public.task_recommendation_items i join public.recommendation_previews_for_recipient(p_task_id,p_user_id,
   array(select resource_id from public.task_recommendation_items where task_id=p_task_id)) r on r.id=i.resource_id
 where i.task_id=p_task_id;
 return jsonb_build_object('generated',s.generation_id is not null,'generation_id',s.generation_id,'generated_at',s.generated_at,
 'stalled_at',s.stalled_at,'task_version',s.task_version,'sources',sources,'recommendations',items,
 'status',case when jsonb_array_length(items)>0 then 'ok' else 'empty' end);
end $$;

create or replace function public.complete_task_recommendations(p_task_id uuid,p_user_id uuid,p_token uuid,p_sources jsonb,p_model_id text,p_text_version text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare t public.kanban_tasks%rowtype; s public.task_recommendation_sets%rowtype; version text; item jsonb; position integer:=0;
begin
 select task.* into t from public.kanban_tasks task join public.kanban_boards b on b.id=task.board_id
 join public.projects p on p.id=b.project_id where task.id=p_task_id and p.owner_id=p_user_id
 and p.status='active' and not b.is_archived and not task.is_archived and task.status<>'completed' for update of task for share of b,p;
 if not found then raise exception 'Task ineligible' using errcode='42501'; end if;
 select * into s from public.task_recommendation_sets where task_id=p_task_id for update;
 if s.generation_id=p_token then return public.read_task_recommendations(p_task_id,p_user_id); end if;
 version:=encode(sha256(convert_to(jsonb_build_array(t.title,t.description,t.status,t.is_stalled,t.stalled_at,to_jsonb(t)->'updated_at')::text,'UTF8')),'hex');
 if p_token is null or s.claim_token is distinct from p_token or s.lease_expires_at<=clock_timestamp()
 or s.claim_version is distinct from version or (s.claim_mode='automatic' and not t.is_stalled) then
 raise exception 'Stale recommendation generation' using errcode='40001'; end if;
 if p_sources is null or jsonb_typeof(p_sources)<>'array' or jsonb_array_length(p_sources)>3
 or p_model_id is distinct from 'gte-small' or p_text_version is distinct from 'skilltrack-v1-chunk400-mean-l2' then
 raise exception 'Invalid recommendations' using errcode='22023'; end if;
 for item in select value from jsonb_array_elements(p_sources) loop
  perform 1 from public.learning_resources where id=(item->>'resource_id')::uuid for share;
  perform 1 from public.resource_embeddings where resource_id=(item->>'resource_id')::uuid for share;
  perform 1 from public.resource_index where resource_id=(item->>'resource_id')::uuid for share;
  perform 1 from storage.objects o join public.resource_extractions e on o.id::text=e.source_file_id
   where e.resource_id=item->>'resource_id' for share of o;
  if not exists(select 1 from public.recommendation_index_sources src join public.resource_embeddings e on e.resource_id=src.resource_id
    where src.resource_id=(item->>'resource_id')::uuid and src.source_version=item->>'source_version'
    and e.status='ready' and e.indexed_version=src.source_version
    and exists(select 1 from public.recommendation_previews_for_recipient(p_task_id,p_user_id,array[src.resource_id]))) then
    raise exception 'Resource changed or unavailable' using errcode='40001'; end if;
 end loop;
 delete from public.task_recommendation_items where task_id=p_task_id;
 for item in select value from jsonb_array_elements(p_sources) loop
  insert into public.task_recommendation_items values(p_task_id,(item->>'resource_id')::uuid,position,item->>'source_version');position:=position+1;
 end loop;
 update public.task_recommendation_sets set generation_id=p_token,generated_at=clock_timestamp(),stalled_at=t.stalled_at,
 task_version=(select source_version from public.recommendation_load_owned_task(p_task_id,p_user_id,'manual')),
 model_id=p_model_id,text_version=p_text_version,claim_token=null,claim_version=null,claim_mode=null,lease_expires_at=null
 where task_id=p_task_id;
 return public.read_task_recommendations(p_task_id,p_user_id);
end $$;

-- Only the authenticated owner can load saved previews. No internal provenance.
create or replace function public.task_recommendations(p_task_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null or not public.owns_bookmark_task(p_task_id) then
  raise exception 'Task access denied' using errcode='42501'; end if;
 result:=public.read_task_recommendations(p_task_id,auth.uid());
 return jsonb_build_object('generated',result->'generated','generation_id',result->'generation_id',
  'generated_at',result->'generated_at','stalled_at',result->'stalled_at','recommendations',result->'recommendations');
end $$;

create or replace function public.enqueue_stalled_period_alert(
  p_task_id uuid,p_user_id uuid,p_stalled_at timestamptz,
  p_resource_id uuid default null,p_resource_version text default null,p_task_version text default null)
returns boolean language plpgsql security invoker set search_path='' set timezone='UTC' as $$
declare ctx record; prefs record; resource record; category text; episode text;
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
    select s.* into resource from public.recommendation_index_sources s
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
    'message',case when use_recommendation then format('“%s” may help with “%s”.',left(resource.title,150),left(ctx.title,150))
      else format('“%s” has a stagnation score of %s/100.',ctx.title,ctx.stagnation_score) end,
    'unique_key',lower(category)||':'||p_task_id::text||':'||episode,
    'action_data',case when use_recommendation then jsonb_build_object('section','learning_resources','resource_id',p_resource_id,'stalled_at',episode)
      else jsonb_build_object('stalled_at',episode) end);
  return public.enqueue_app_notification(payload);
end $$;


revoke all on function public.recommendation_discovery(uuid) from public,anon,authenticated,service_role;
revoke all on function public.recommendation_previews_for_recipient(uuid,uuid,uuid[]) from public,anon,authenticated;
grant execute on function public.recommendation_previews_for_recipient(uuid,uuid,uuid[]) to service_role;
-- Existing backend-only grants are preserved; notification taps still open Task Details.
revoke all on function public.task_recommendations(uuid) from public,anon;
grant execute on function public.task_recommendations(uuid) to authenticated;
notify pgrst,'reload schema';
commit;
