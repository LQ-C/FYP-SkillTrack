-- After 023. Ranking-only replacements retain existing grants.
begin;
create or replace function public.recommendation_focus_rules() returns jsonb
language sql immutable security invoker set search_path='' as $rules$
 select $json${"aliases":[["reactjs|react js","react"],["reactnative","react native"],["nodejs|node js","node"],["postgres","postgresql"],["js","javascript"],["ts","typescript"]],"technologies":["react native","react","flutter","dart","supabase","firebase","firestore","postgresql","mysql","sqlite","mongodb","angular","vue","node","express","django","flask","laravel","spring boot","asp net","javascript","typescript","python","java","php","cplusplus","csharp","html","css","git","docker","kubernetes"],"objectives":{"setup":"setup|set up|initializ[a-z]*|initialis[a-z]*|configur[a-z]*|install[a-z]*|bootstrap[a-z]*|scaffold[a-z]*","authentication":"authentication|auth|login|log in|sign in|signin[a-z]*|sign up|signup|registration|register|oauth|password reset","state management":"state management|stateful|setstate|usestate|useeffect|redux|riverpod|bloc|change notifier|provider","schema":"schema|data model[a-z]*|relational model[a-z]*|create table|foreign key[a-z]*|database design|database setup|database migration[a-z]*","queries":"quer(y|ies|ying)|crud|sql select|join|joins|group by|order by","layout":"layout[a-z]*|flexbox|gridview|listview|row|column|spacing|responsive|widget layout","interface design":"ui ux|ux|user experience|user interface design|wirefram[a-z]*|prototype[a-z]*|prototyping|figma","navigation":"navigation|routing|routes|navigator[a-z]*|react router","testing":"testing|unit tests?|integration tests?|pytest|assertions|test cases?","authorization":"authorization|authorisation|row level security|rls|access control|permissions","deployment":"deploy[a-z]*|continuous integration|continuous delivery|ci cd","version control":"version control|branch[a-z]*|merge|pull requests?|git commits?"},"stopwords":["a","an","the","and","or","of","to","for","from","in","on","with","by","as","at","is","are","be","this","that","these","those","it","its","your","our","my","into","using","use","uses","used","learn","learning","understand","understanding","implement","implementing","implementation","build","building","create","creating","develop","developing","development","programming","software","application","applications","app","apps","project","projects","task","tasks","feature","features","code","coding","tutorial","tutorials","course","courses","beginner","beginners","introduction","introductory","basic","basics","general","overview","fundamentals","guide","guides","web","mobile","frontend","backend","technology","technologies","framework","frameworks","library","libraries","sdk","client","structure","connect","connecting","integration","system","systems","resource","resources","how","what","new","add","adding","support","supported","manage","management","data","database","databases","content","information","user","users","example","examples","integrate","integrating"],"transferable":"concepts?|principles?|mental models?|platform independent|framework agnostic"}$json$::jsonb;
$rules$;

create or replace function public.recommendation_focus(p_text text) returns jsonb
language plpgsql immutable security invoker set search_path='' as $$
declare rules jsonb:=public.recommendation_focus_rules(); item jsonb; entry record;
 text_value text:=trim(regexp_replace(lower(normalize(left(coalesce(p_text,''),6000),NFKC)),'[^a-z0-9]+',' ','g'));
 subject text; tech text[]:='{}'; objectives text[]:='{}'; tokens text[]; ignored text[];
begin
 for item in select value from jsonb_array_elements(rules->'aliases') loop
  text_value:=regexp_replace(text_value,'(^| )('||(item->>0)||')(?= |$)', E'\\1'||(item->>1),'g');
 end loop;
 for entry in select value term from jsonb_array_elements_text(rules->'technologies') loop
  if (case when entry.term='react' then replace(text_value,'react native','') else text_value end)
    ~ ('(^| )('||entry.term||')(?= |$)') then tech:=array_append(tech,entry.term); end if;
 end loop;
 subject:=text_value;
 for entry in select key,value from jsonb_each_text(rules->'objectives') order by key collate "C" loop
  if text_value ~ ('(^| )('||entry.value||')(?= |$)') then
   objectives:=array_append(objectives,entry.key);
   subject:=regexp_replace(subject,'(^| )('||entry.value||')(?= |$)',' ','g');
  end if;
 end loop;
 select array_agg(value) into ignored from jsonb_array_elements_text(rules->'stopwords');
 ignored:=ignored||string_to_array(array_to_string(tech,' '),' ');
 select coalesce(array_agg(word order by word),'{}') into tokens from (
  select distinct word from unnest(string_to_array(subject,' ')) word
  where length(word)>=3 and not(word=any(ignored)) order by word limit 96
 ) limited;
 return jsonb_build_object('technologies',(select coalesce(jsonb_agg(t order by t),'[]') from unnest(tech) t),
   'objectives',(select coalesce(jsonb_agg(o order by o),'[]') from unnest(objectives) o),'tokens',tokens,'transferable',text_value ~ ('(^| )('||(rules->>'transferable')||')(?= |$)'));
end $$;

create or replace function public.recommendation_focus_score(p_query jsonb,p_title text,p_summary text,p_keywords text[],p_weight double precision)
returns double precision language plpgsql immutable security invoker set search_path='' as $$
declare
 title_signal jsonb:=public.recommendation_focus(p_title);
 prim jsonb:=public.recommendation_focus(concat_ws(' ',p_title,p_summary));
 combined jsonb:=public.recommendation_focus(concat_ws(' ',p_title,p_summary,array_to_string(p_keywords,' ')));
 tech jsonb:=p_query->'technologies'; pt jsonb:=prim->'technologies';
 objectives text[]:=array(select jsonb_array_elements_text(p_query->'objectives'));
 dominant jsonb; tech_match boolean; conflict boolean; general_intent boolean;
 hits integer; total integer:=jsonb_array_length(p_query->'tokens'); subject double precision; intent double precision;
begin
 tech_match:=(combined->'technologies') ?| array(select jsonb_array_elements_text(tech));
 if not (title_signal->>'transferable')::boolean and
    ((tech ? 'react' and not tech ? 'react native' and pt ? 'react native' and not pt ? 'react') or
     (tech ? 'react native' and not tech ? 'react' and pt ? 'react' and not pt ? 'react native')) then return null; end if;
 dominant:=case when jsonb_array_length(title_signal->'objectives')>0 then title_signal->'objectives' else prim->'objectives' end;
 conflict:=cardinality(objectives)>0 and jsonb_array_length(dominant)>0 and not dominant ?| objectives;
 select count(*) into hits from jsonb_array_elements_text(p_query->'tokens') q where (prim->'tokens') ? q;
 subject:=coalesce(hits::double precision/nullif(total,0),0);
 general_intent:=(jsonb_array_length(pt)=0 or (title_signal->>'transferable')::boolean) and (prim->'objectives') ?| array_remove(objectives,'setup');
 if not conflict and (combined->'objectives') ?| objectives and (tech_match or hits>0 or general_intent) then
   select p_weight*(count(*) filter(where (prim->'objectives') ? q)::double precision/count(*))
    +(1-p_weight)*(count(*) filter(where (combined->'objectives') ? q)::double precision/count(*))
   into intent from unnest(objectives) q;
   return intent*case when tech_match or hits>0 then 1 else 0.75 end;
 end if;
 if hits>=2 or (not conflict and hits=1 and (tech_match or subject=1)) then
   return subject*case when conflict then 0.5 when tech_match then 1 else 0.8 end;
 end if;
 return null;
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
commit;
