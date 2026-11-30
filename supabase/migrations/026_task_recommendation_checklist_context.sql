-- Checklist-aware recommendation context. Apply after 025.
begin;

-- Backend only. Read the eligible task and its ordered checklist in one snapshot.
create function public.recommendation_task_context(p_task_id uuid,p_user_id uuid,p_mode text)
returns table(title text,description text,is_stalled boolean,source_version text,checklist_text text)
language plpgsql stable security invoker set search_path='' as $$
begin
 if p_mode is null or p_mode not in ('automatic','manual') then
   raise exception 'Invalid recommendation mode' using errcode='22023';
 end if;
 return query
 with owned as materialized (
   select t.title,t.description,t.is_stalled,t.status,
     (p_mode='manual' or t.is_stalled) and t.status<>'completed' as eligible
   from public.kanban_tasks t join public.kanban_boards b on b.id=t.board_id
   join public.projects p on p.id=b.project_id
   where t.id=p_task_id and p.owner_id=p_user_id and p.status='active'
     and not b.is_archived and not t.is_archived and (p_mode='automatic' or t.status<>'completed')
 )
 select case when t.eligible then t.title::text end,
   case when t.eligible then coalesce(t.description,'')::text end,
   t.is_stalled and t.status<>'completed',
   encode(sha256(convert_to((jsonb_build_array(t.title,t.description,t.is_stalled,t.status)
     || case when c.signature is null then '[]'::jsonb else jsonb_build_array(c.signature) end)::text,'UTF8')),'hex'),
   case when t.eligible then coalesce(c.excerpt,'') end
 from owned t left join lateral (
   -- Only the excerpt reaches inference. Edits beyond it also invalidate a claim.
   -- Preserve the previous source version for an empty list.
   select string_agg(left(i.title,80),E'\n' order by i.n) filter(where i.n<=10) excerpt,
     encode(sha256(convert_to(string_agg(i.item_hash,'' order by i.n),'UTF8')),'hex') signature
   from (
     select btrim(ci.title) title,row_number() over(order by ci.position,ci.id) n,
       encode(sha256(convert_to(jsonb_build_array(ci.id,btrim(ci.title))::text,'UTF8')),'hex') item_hash
     from public.task_checklist_items ci where t.eligible and ci.task_id=p_task_id
   ) i
 ) c on true;
end $$;

revoke all on function public.recommendation_task_context(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.recommendation_task_context(uuid,uuid,text) to service_role;

-- The two-argument automatic overload already delegates to this legacy signature.
create or replace function public.recommendation_load_owned_task(p_task_id uuid,p_user_id uuid,p_mode text)
returns table(title text,description text,is_stalled boolean,source_version text)
language sql stable security invoker set search_path='' as $$
 select c.title,c.description,c.is_stalled,c.source_version
 from public.recommendation_task_context(p_task_id,p_user_id,p_mode) c;
$$;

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
  select public.recommendation_focus(concat_ws(' ',t.title,t.description,t.checklist_text)) into query_focus
  from public.recommendation_task_context(p_task_id,p_user_id,p_mode) t
  where (p_mode='manual' or t.is_stalled) and t.source_version=p_task_version;
  if not found then return; end if;
  return query
  -- Exact search over the eligible set is deliberate at the initial marketplace
  -- scale. ANN oversampling followed by filtering could starve the top three.
  with discovery as materialized (
    select id from public.recommendation_previews_for_recipient(p_task_id,p_user_id,p_visible_ids)
  ), eligible as materialized (
    select e.resource_id,e.source_version,e.keywords,r.title,r.summary,r.resource_type,r.resource_updated_at,
      greatest(-1.0,least(1.0,1-(e.embedding operator(extensions.<=>) p_embedding)))::double precision sim
    from public.resource_embeddings e join public.recommendation_index_sources r
      on r.resource_id=e.resource_id and r.source_version=e.indexed_version
    join discovery d on d.id=e.resource_id
    where e.status='ready' and e.resource_id=any(p_visible_ids) and e.model_id=p_model_id and e.text_version=p_text_version
  -- Parse descriptive evidence only for eligible vectors above the semantic floor.
  ), measured as materialized (
    select e.*,
      public.recommendation_focus_score(query_focus,e.title,e.summary,e.keywords,p_keyword_weight) lex
    from eligible e where e.sim>=p_min_similarity
  ), ranked as (
    select m.*,p_semantic_weight*m.sim+(1-p_semantic_weight)*m.lex rank_score from measured m
    where m.lex is not null
  )
  select r.resource_id,r.sim,r.rank_score,r.lex,r.source_version,r.title,r.summary,r.resource_type,r.resource_updated_at from ranked r
  where r.rank_score>=p_min_score order by r.rank_score desc,r.sim desc,r.resource_id limit 3;
end $$;

create or replace function public.begin_task_recommendations(p_task_id uuid,p_user_id uuid,p_mode text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare t public.kanban_tasks%rowtype; s public.task_recommendation_sets%rowtype; version text; context_version text; token uuid;
begin
 if p_mode is null or p_mode not in ('manual','automatic') then raise exception 'Invalid mode'; end if;
 select task.* into t from public.kanban_tasks task join public.kanban_boards b on b.id=task.board_id
 join public.projects p on p.id=b.project_id where task.id=p_task_id and p.owner_id=p_user_id
 and p.status='active' and not b.is_archived and not task.is_archived and task.status<>'completed' for update of task;
 if not found then raise exception 'Task ineligible' using errcode='42501'; end if;
 if p_mode='automatic' and not t.is_stalled then return jsonb_build_object('cached',true,'result',public.read_task_recommendations(p_task_id,p_user_id)); end if;
 insert into public.task_recommendation_sets(task_id) values(p_task_id) on conflict do nothing;
 select * into s from public.task_recommendation_sets where task_id=p_task_id for update;
 if p_mode='automatic' and s.generation_id is not null and s.stalled_at is not distinct from t.stalled_at then
  return jsonb_build_object('cached',true,'result',public.read_task_recommendations(p_task_id,p_user_id)); end if;
 if s.lease_expires_at>clock_timestamp() then raise exception 'Recommendation generation busy' using errcode='55P03'; end if;
 select c.source_version into strict context_version from public.recommendation_load_owned_task(p_task_id,p_user_id,'manual') c;
 version:=encode(sha256(convert_to(jsonb_build_array(context_version,t.stalled_at,to_jsonb(t)->'updated_at')::text,'UTF8')),'hex');
 token:=gen_random_uuid();
 update public.task_recommendation_sets set claim_token=token,claim_version=version,claim_mode=p_mode,
 lease_expires_at=clock_timestamp()+interval '90 seconds' where task_id=p_task_id;
 return jsonb_build_object('cached',false,'token',token,'task_version',context_version);
end $$;

create or replace function public.complete_task_recommendations(p_task_id uuid,p_user_id uuid,p_token uuid,p_sources jsonb,p_model_id text,p_text_version text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare t public.kanban_tasks%rowtype; s public.task_recommendation_sets%rowtype; version text; context_version text; item jsonb; position integer:=0;
begin
 select task.* into t from public.kanban_tasks task join public.kanban_boards b on b.id=task.board_id
 join public.projects p on p.id=b.project_id where task.id=p_task_id and p.owner_id=p_user_id
 and p.status='active' and not b.is_archived and not task.is_archived and task.status<>'completed' for update of task for share of b,p;
 if not found then raise exception 'Task ineligible' using errcode='42501'; end if;
 select * into s from public.task_recommendation_sets where task_id=p_task_id for update;
 if s.generation_id=p_token then return public.read_task_recommendations(p_task_id,p_user_id); end if;
 select c.source_version into strict context_version from public.recommendation_load_owned_task(p_task_id,p_user_id,'manual') c;
 version:=encode(sha256(convert_to(jsonb_build_array(context_version,t.stalled_at,to_jsonb(t)->'updated_at')::text,'UTF8')),'hex');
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
 task_version=context_version,
 model_id=p_model_id,text_version=p_text_version,claim_token=null,claim_version=null,claim_mode=null,lease_expires_at=null
 where task_id=p_task_id;
 return public.read_task_recommendations(p_task_id,p_user_id);
end $$;

notify pgrst,'reload schema';
commit;
