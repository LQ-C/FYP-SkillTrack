import { migrationSql } from './fixtures/migration_sql.mjs';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {test} from 'node:test';
import {buildTaskText,querySignals,signals,scoreCandidate,jaccard} from '../functions/_shared/recommendations/semantic.js';
import {focusedSignals,focusedScore,RELEVANCE_RULES} from '../functions/_shared/recommendations/relevance.js';
import relevanceCases from './fixtures/recommendation_relevance_cases.json' with {type:'json'};
const {PGlite}=await import(process.env.PGLITE_MODULE || '@electric-sql/pglite');
const {vector}=await import(process.env.PGVECTOR_MODULE || '@electric-sql/pglite-pgvector');
const names=['001_video_transcription','002_video_transcription_discovery','003_consolidate_video_transcripts','004_simplify_video_transcripts','005_save_resource_analysis','006_resource_analysis_queue','008_automatic_resource_analysis','009_semantic_resource_recommendations','010_manual_task_recommendations','007_focused_recommendation_relevance'];
const migrations=await Promise.all(names.map(name=>migrationSql(`${name}.sql`)));
const owner='10000000-0000-0000-0000-000000000001', stranger='10000000-0000-0000-0000-000000000002';
const task='20000000-0000-0000-0000-000000000001', project='30000000-0000-0000-0000-000000000001', board='40000000-0000-0000-0000-000000000001';
const relevant='50000000-0000-0000-0000-000000000001',unrelated='50000000-0000-0000-0000-000000000002';
const vec=(cosine=1)=>JSON.stringify([cosine,Math.sqrt(1-cosine*cosine),...Array(382).fill(0)]);
async function setup(t){
 const db=new PGlite({extensions:{vector}});t.after(()=>db.close());
 await db.exec(`create role anon;create role authenticated;create role service_role bypassrls;create schema storage;
 create table storage.objects(id uuid primary key,bucket_id text,name text,version text,metadata jsonb,updated_at timestamptz default now());
 create table learning_resources(id uuid primary key,author_id uuid,title text,summary text,category text,body text,tags text[],kind text,external_url text,status text,moderation_hidden boolean,created_at timestamptz default now(),updated_at timestamptz default now());
 create table resource_index(resource_id uuid primary key references learning_resources(id),keywords text[] not null,topic_tags text[] not null,analysed_at timestamptz not null);
 create table projects(id uuid primary key,owner_id uuid,status text);
 create table kanban_boards(id uuid primary key,project_id uuid references projects(id),is_archived boolean default false);
 create table kanban_tasks(id uuid primary key,board_id uuid references kanban_boards(id),title text,description text,is_stalled boolean,status text,is_archived boolean default false);
 alter table learning_resources enable row level security;alter table resource_index enable row level security;
 grant usage on schema public,storage to service_role;grant select,insert,update on all tables in schema public,storage to service_role;
 grant select on learning_resources to authenticated;
 insert into projects values('${project}','${owner}','active');insert into kanban_boards(id,project_id) values('${board}','${project}');
 insert into kanban_tasks(id,board_id,title,description,is_stalled,status) values('${task}','${board}','Flutter row layout','Use Flutter Row widgets',true,'in_progress');`);
 for(const sql of migrations)await db.exec(sql);
 return db;
}
async function source(db,id=relevant,title='Flutter row layout',keywords=['flutter','row']){
 await db.query(`insert into learning_resources(id,author_id,title,summary,category,body,tags,kind,external_url,status,moderation_hidden)
 values($1,$2,$3,'Learn layouts','Mobile development','Flutter Row widgets',array['flutter'],'Article','','published',false)`,[id,owner,title]);
 await analyse(db,id,keywords);
}
async function analyse(db,id=relevant,keywords=['flutter','row']){
 const job=(await db.query('select claim_resource_analysis_job($1) job',[id])).rows[0].job;
 assert.ok(job);
 const resource=(await db.query('select to_jsonb(r) data from learning_resources r where id=$1',[id])).rows[0].data;
 await db.query("select complete_resource_analysis_job($1,$2,$3,null,$4,array['mobile development'])",[job.id,job.claim_token,resource,keywords]);
}
async function claim(db){return (await db.query('select claim_resource_embedding() job')).rows[0].job;}
async function save(db,job,cosine=1){
 return (await db.query("select complete_resource_embedding($1,$2,$3,$4,$5,$6,array['mobile'],array['flutter']) ok",[job.resource_id,job.claim_token,job.source.source_version,vec(cosine),job.source.keywords,job.source.topic_tags])).rows[0].ok;
}
async function match(db,ids=[relevant,unrelated],user=owner){
 const context=(await db.query('select * from recommendation_load_owned_task($1,$2)',[task,owner])).rows[0];
 return (await db.query("select * from match_resource_embeddings($1,$2,$3,$4,$5,'gte-small','skilltrack-v1-chunk400-mean-l2',array['flutter','row'],array['mobile development'],array['flutter'],array['mobile'])",[task,user,context?.source_version ?? '',ids,vec()])).rows;
}

test('real analysis completion queues embeddings; duplicate discovery and lost-response completion do not duplicate vectors',async t=>{
 const db=await setup(t);await source(db);
 assert.equal((await db.query('select count(*)::int n from resource_embeddings')).rows[0].n,1);
 assert.equal((await db.query('select backfill_resource_embeddings() n')).rows[0].n,0);
 const job=await claim(db);assert.ok(await save(db,job));assert.equal(await save(db,job),false);
 assert.equal(await claim(db),null);assert.equal((await db.query('select backfill_resource_embeddings() n')).rows[0].n,0);
 assert.equal((await db.query('select attempt_count from resource_embeddings')).rows[0].attempt_count,1);
});
test('one relevant and one unrelated vector: hiding relevant removes it; user visibility applies before limit',async t=>{
 const db=await setup(t);await source(db);await source(db,unrelated,'Unrelated lesson',['cooking']);
 let job=await claim(db);await save(db,job,job.resource_id===relevant?1:0);
 job=await claim(db);await save(db,job,job.resource_id===relevant?1:0);
 assert.deepEqual((await match(db)).map(r=>r.resource_id),[relevant]);
 assert.deepEqual(await match(db,[unrelated]),[]);
 await db.exec(`update learning_resources set moderation_hidden=true where id='${relevant}'`);
 assert.deepEqual(await match(db),[]);
});
test('current RLS denies resources until a real read policy exists; clients cannot read vectors or call backend RPCs',async t=>{
 const db=await setup(t);await source(db);await save(db,await claim(db));
 await db.exec('set role authenticated');assert.equal((await db.query('select id from learning_resources')).rows.length,0);
 await assert.rejects(db.query('select * from resource_embeddings'),/permission denied/);
 await assert.rejects(db.query('select claim_resource_embedding()'),/permission denied/);
 await db.exec(`reset role;create policy fixture_reader on learning_resources for select to authenticated using(status='published' and not moderation_hidden);set role authenticated`);
 const ids=(await db.query('select id from learning_resources')).rows.map(x=>x.id);
 await db.exec('reset role');assert.equal((await match(db,ids)).length,1);
});
test('task ownership, stalled state and archived project/board/task are rechecked by SQL',async t=>{
 const db=await setup(t);await source(db);await save(db,await claim(db));
 assert.deepEqual((await db.query('select * from recommendation_load_owned_task($1,$2)',[task,stranger])).rows,[]);
 assert.deepEqual(await match(db,[relevant],stranger),[]);
 for(const [table,change,reset] of [['kanban_tasks','is_stalled=false','is_stalled=true'],['kanban_tasks',"status='completed'","status='in_progress'"],['kanban_tasks','is_archived=true','is_archived=false'],['kanban_boards','is_archived=true','is_archived=false'],['projects',"status='archived'","status='active'"]]){
  await db.exec(`update ${table} set ${change}`);assert.deepEqual(await match(db),[]);await db.exec(`update ${table} set ${reset}`);
 }
});
test('metadata changes immediately exclude stale vectors until new analysis/indexing completes',async t=>{
 const db=await setup(t);await source(db);await save(db,await claim(db));
 await db.exec(`update learning_resources set body='Flutter Row and Column new lesson' where id='${relevant}'`);
 assert.deepEqual(await match(db),[]);
 assert.equal((await db.query('select backfill_resource_embeddings() n')).rows[0].n,0);
 await analyse(db);const changed=await claim(db);assert.ok(changed);await save(db,changed);
 assert.equal((await match(db)).length,1);
});
test('draft and archived resources never match, even with a previously ready vector',async t=>{
 const db=await setup(t);await source(db);await save(db,await claim(db));
 for(const state of ['draft','archived']){await db.query('update learning_resources set status=$1',[state]);assert.deepEqual(await match(db),[]);}
});
test('leases, duplicate claims, stale completion and three-attempt retries remain safe',async t=>{
 const db=await setup(t);await source(db);
 const old=await claim(db);assert.equal(await claim(db),null);
 await db.exec("update resource_embeddings set lease_expires_at=now()-interval '1 second'");
 const newer=await claim(db);assert.notEqual(old.claim_token,newer.claim_token);assert.equal(await save(db,old),false);
 await db.query("select fail_resource_embedding($1,$2,'embedding_unavailable')",[newer.resource_id,newer.claim_token]);
 assert.equal(await claim(db),null);
 await db.exec("update resource_embeddings set next_attempt_at=now()-interval '1 second'");const final=await claim(db);
 await db.query("select fail_resource_embedding($1,$2,'embedding_unavailable')",[final.resource_id,final.claim_token]);
 assert.equal((await db.query('select status from resource_embeddings')).rows[0].status,'failed');
 assert.equal((await db.query('select backfill_resource_embeddings() n')).rows[0].n,0);
 assert.equal(await claim(db),null);
});
test('source change during embedding rejects old claim and preserves current analysis',async t=>{
 const db=await setup(t);await source(db);const old=await claim(db);
 await db.exec("update learning_resources set body='Changed lesson'");await analyse(db);
 assert.equal(await save(db,old),false);await save(db,await claim(db));
 assert.equal((await db.query('select count(*)::int n from resource_index')).rows[0].n,1);
});
test('index save failure rolls back vector and ready state together',async t=>{
 const db=await setup(t);await source(db);const job=await claim(db);
 await db.exec("alter table resource_embeddings add constraint no_ready check(status<>'ready')");
 await assert.rejects(save(db,job),/no_ready/);
 assert.deepEqual((await db.query('select status,embedding from resource_embeddings')).rows,[{status:'processing',embedding:null}]);
});
test('existing analysed resources backfill without retranscription or reanalysis',async t=>{
 const db=await setup(t);await db.exec('drop trigger resource_analysis_ready_embedding on resource_analysis_jobs');await source(db);
 assert.equal(await claim(db),null);assert.equal((await db.query('select backfill_resource_embeddings() n')).rows[0].n,1);
 await save(db,await claim(db));assert.equal((await match(db)).length,1);
});


test('video replacement excludes old embedding until current transcript and analysis are ready',async t=>{
 const db=await setup(t);
 const object='60000000-0000-0000-0000-000000000001';
 await db.query(`insert into learning_resources(id,author_id,title,summary,category,body,tags,kind,external_url,status,moderation_hidden)
 values($1,$2,'Flutter Row','Layouts','Mobile','','{}','Video','https://example.supabase.co/storage/v1/object/public/videos/a.mp4','published',false)`,[relevant,owner]);
 await db.query("insert into storage.objects(id,bucket_id,name,version,metadata) values($1,'videos','a.mp4','v1','{}')",[object]);
 async function transcribeAndAnalyse(version){
  await db.query('update storage.objects set version=$1',[version]);
  await db.query("select enqueue_video_transcription($1,$2,$3,'videos','a.mp4')",[relevant,object,version]);
  const work=(await db.query('select claim_video_transcript() job')).rows[0].job;
  await db.query("select complete_video_transcript($1,$2,'Flutter Row layouts','en','[]')",[work.id,work.claim_token]);
  const job=(await db.query('select claim_resource_analysis_job($1) job',[relevant])).rows[0].job;
  const resource=(await db.query('select to_jsonb(r) data from learning_resources r')).rows[0].data;
  const transcript=(await db.query('select to_jsonb(t) data from video_transcripts t where id=$1',[work.id])).rows[0].data;
  await db.query("select complete_resource_analysis_job($1,$2,$3,$4,array['flutter','row'],array['mobile development'])",[job.id,job.claim_token,resource,transcript]);
 }
 await transcribeAndAnalyse('v1');await save(db,await claim(db));assert.equal((await match(db)).length,1);
 await db.exec("update storage.objects set version='v2'");assert.deepEqual(await match(db),[]);
 await transcribeAndAnalyse('v2');await save(db,await claim(db));assert.equal((await match(db)).length,1);
 assert.equal((await db.query('select count(*)::int n from resource_embeddings')).rows[0].n,1);
});
test('top-three limit and cosine/hybrid scores follow prototype weights',async t=>{
 const db=await setup(t);const ids=[];
 for(let i=1;i<=4;i++){
  const id=`50000000-0000-0000-0000-${String(i).padStart(12,'0')}`;ids.push(id);
  await source(db,id);await save(db,await claim(db),1-(i-1)*.05);
 }
 const rows=await match(db,ids);assert.equal(rows.length,3);assert.deepEqual(rows.map(r=>r.resource_id),ids.slice(0,3));
 assert.ok(Math.abs(rows[0].score-1)<1e-6);assert.ok(Math.abs(rows[1].score-(.75*.95+.25))<1e-5);
});


test('manual mode accepts active non-stalled tasks without changing task state; legacy stays stalled-only',async t=>{
 const db=await setup(t);await source(db);await save(db,await claim(db));
 await db.exec('update kanban_tasks set is_stalled=false');
 const before=(await db.query('select * from kanban_tasks')).rows;
 const context=(await db.query("select * from recommendation_load_owned_task($1,$2,'manual')",[task,owner])).rows[0];
 assert.equal(context.title,'Flutter row layout');assert.equal(context.is_stalled,false);
 const args=[task,owner,context.source_version,[relevant],vec()];
 const sql="select * from match_resource_embeddings($1,$2,'manual',$3,$4,$5,'gte-small','skilltrack-v1-chunk400-mean-l2',array['flutter','row'],array['mobile development'],array['flutter'],array['mobile'])";
 assert.equal((await db.query(sql,args)).rows.length,1);
 assert.deepEqual(await match(db),[]);
 assert.deepEqual((await db.query('select * from kanban_tasks')).rows,before);
 args[1]=stranger;assert.deepEqual((await db.query(sql,args)).rows,[]);args[1]=owner;
 args[2]='stale';assert.deepEqual((await db.query(sql,args)).rows,[]);args[2]=context.source_version;
 args[3]=[];assert.deepEqual((await db.query(sql,args)).rows,[]);args[3]=[relevant];
 for(const [table,change,reset] of [['kanban_tasks',"status='completed'","status='in_progress'"],['kanban_tasks','is_archived=true','is_archived=false'],['kanban_boards','is_archived=true','is_archived=false'],['projects',"status='archived'","status='active'"]]){
  await db.exec(`update ${table} set ${change}`);
  assert.deepEqual((await db.query("select * from recommendation_load_owned_task($1,$2,'manual')",[task,owner])).rows,[]);
  assert.deepEqual((await db.query(sql,args)).rows,[]);
  await db.exec(`update ${table} set ${reset}`);
 }
 await db.exec('update learning_resources set moderation_hidden=true');
 assert.deepEqual((await db.query(sql,args)).rows,[]);
});
test('manual RPC overloads reject invalid mode and remain backend only',async t=>{
 const db=await setup(t);
 await assert.rejects(db.query("select * from recommendation_load_owned_task($1,$2,'unknown')",[task,owner]),/Invalid recommendation mode/);
 assert.deepEqual((await db.query("select * from recommendation_load_owned_task($1,$2,'manual')",[task,stranger])).rows,[]);
 await db.exec('set role authenticated');
 await assert.rejects(db.query("select * from recommendation_load_owned_task($1,$2,'manual')",[task,owner]),/permission denied/);
 await db.exec('reset role');
 const permissions=(await db.query("select has_function_privilege('authenticated',p.oid,'EXECUTE') allowed from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('recommendation_load_owned_task','match_resource_embeddings')")).rows;
 assert.equal(permissions.length,4);assert.ok(permissions.every(p=>!p.allowed));
});


async function notificationSetup(t) {
 const db=await setup(t);
 await db.exec(`create schema auth;
 create table auth.users(id uuid primary key,email text,raw_app_meta_data jsonb,raw_user_meta_data jsonb);
 create table profiles(id uuid primary key);
 create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
 grant usage on schema auth,public to authenticated,service_role;
 insert into auth.users values('${owner}','owner@example.test','{}','{}'),('${stranger}','other@example.test','{}','{}');
 insert into profiles values('${owner}'),('${stranger}');
 alter table kanban_tasks add column stalled_at timestamptz default now(), add column stagnation_score integer default 70;`);
 await db.exec(await migrationSql('in_app_notifications.sql'));
 const generator=await migrationSql('project_notification_generator.sql');
 await db.exec(generator.slice(generator.indexOf('create or replace function public.enqueue_app_notification('),generator.indexOf('revoke all on function public.notification_project_candidates')));
 await db.exec(await migrationSql('011_stalled_resource_notifications.sql'));
 await source(db);await save(db,await claim(db));
 const episode=(await db.query('select stalled_at from kanban_tasks')).rows[0].stalled_at;
 const ctx=(await db.query('select * from recommendation_load_owned_task($1,$2)',[task,owner])).rows[0];
 const version=(await db.query('select source_version from resource_embeddings')).rows[0].source_version;
 const commit=(resource=relevant,user=owner,period=episode)=>db.query('select enqueue_stalled_period_alert($1,$2,$3,$4,$5,$6) ok',[task,user,period,resource,version,ctx.source_version]);
 return {db,episode,commit,version,ctx};
}
async function readerPolicy(db){await db.exec(`create policy fixture_owner_read on learning_resources for select to authenticated using(author_id=auth.uid());`);}
test('scheduled visibility executes actual recipient RLS, restores claims and cannot be spoofed by clients',async t=>{
 const {db}=await notificationSetup(t);
 assert.deepEqual((await db.query('select * from recommendation_resources_for_recipient($1)',[owner])).rows,[]);
 await readerPolicy(db);
 assert.equal((await db.query('select * from recommendation_resources_for_recipient($1)',[owner])).rows.length,1);
 assert.deepEqual((await db.query('select * from recommendation_resources_for_recipient($1)',[stranger])).rows,[]);
 await db.query("select set_config('request.jwt.claim.sub',$1,false)",[stranger]);
 await db.query('select * from recommendation_resources_for_recipient($1)',[owner]);
 assert.equal((await db.query("select current_setting('request.jwt.claim.sub') id")).rows[0].id,stranger);
 await db.exec('set role authenticated');
 await assert.rejects(db.query('select * from recommendation_resources_for_recipient($1)',[owner]),/permission denied/);
 assert.deepEqual((await db.query('select * from recommendation_rls_resources()')).rows,[]);
 await assert.rejects(db.query('select enqueue_stalled_period_alert($1,$2,now())',[task,owner]),/permission denied/);
});
test('recommendation enqueue is atomic, retry-safe, per recipient/episode, and suppresses the generic fallback',async t=>{
 const {db,episode,commit}=await notificationSetup(t);await readerPolicy(db);
 const [one,two]=await Promise.all([commit(),commit()]);
 assert.equal([one,two].filter(x=>x.rows[0].ok).length,1);
 assert.equal((await commit(null)).rows[0].ok,false);
 const rows=(await db.query('select * from notifications')).rows;
 assert.equal(rows.length,1);assert.equal(rows[0].type,'LEARNING_RESOURCE_RECOMMENDATION');
 assert.equal(rows[0].context_type,'RECOMMENDATION');assert.equal(rows[0].user_id,owner);
 assert.equal(rows[0].action_data.section,'learning_resources');assert.equal(rows[0].action_data.resource_id,relevant);
 assert.ok(rows[0].message.includes('Flutter row layout'));assert.ok(!JSON.stringify(rows[0].action_data).includes('storage'));
 assert.equal((await commit(relevant,stranger)).rows[0].ok,false);
 await db.exec('update kanban_tasks set is_stalled=false,stalled_at=null');
 assert.equal((await commit()).rows[0].ok,false);
 await db.exec('update kanban_tasks set is_stalled=true,stalled_at=clock_timestamp()');
 const later=(await db.query('select stalled_at from kanban_tasks')).rows[0].stalled_at;
 assert.notEqual(later,episode);assert.equal((await commit(relevant,owner,later)).rows[0].ok,true);
 assert.equal((await db.query('select count(*)::int n from notifications')).rows[0].n,2);
});
test('preferences are independent; hidden/stale resources fall back and ineligible tasks never enqueue',async t=>{
 const {db,commit,episode}=await notificationSetup(t);await readerPolicy(db);
 await db.query('insert into notification_preferences(user_id,stalled_task_enabled,recommendation_enabled) values($1,false,true)',[owner]);
 assert.equal((await commit()).rows[0].ok,true);
 await db.exec('delete from notifications;update notification_preferences set stalled_task_enabled=true,recommendation_enabled=false');
 assert.equal((await commit()).rows[0].ok,true);
 assert.equal((await db.query('select type from notifications')).rows[0].type,'STALLED_TASK');
 await db.exec('delete from notifications;update notification_preferences set recommendation_enabled=true;update learning_resources set moderation_hidden=true');
 assert.equal((await commit()).rows[0].ok,true);
 assert.equal((await db.query('select type from notifications')).rows[0].type,'STALLED_TASK');
 await db.exec("delete from notifications;update learning_resources set moderation_hidden=false;update resource_embeddings set status='pending'");
 assert.equal((await commit()).rows[0].ok,true);
 assert.equal((await db.query('select type from notifications')).rows[0].type,'STALLED_TASK');
 await db.exec('delete from notifications;update notification_preferences set stalled_task_enabled=false,recommendation_enabled=false');
 assert.equal((await commit()).rows[0].ok,false);
 await db.exec('update notification_preferences set stalled_task_enabled=true,recommendation_enabled=true');
 for(const [table,change,reset] of [['kanban_tasks',"status='completed'","status='in_progress'"],['kanban_tasks','is_archived=true','is_archived=false'],['kanban_boards','is_archived=true','is_archived=false'],['projects',"status='archived'","status='active'"]]){
  await db.exec(`update ${table} set ${change}`);assert.equal((await commit()).rows[0].ok,false);await db.exec(`update ${table} set ${reset}`);
 }
 await db.exec('delete from kanban_tasks');assert.equal((await commit()).rows[0].ok,false);
});


test('failed notification insert rolls back and the same episode retries once; changed task text uses fallback',async t=>{
 const {db,commit}=await notificationSetup(t);await readerPolicy(db);
 await db.exec("alter table notifications add constraint force_late_failure check(type<>'LEARNING_RESOURCE_RECOMMENDATION')");
 await assert.rejects(commit(),/force_late_failure/);
 assert.equal((await db.query('select count(*)::int n from notifications')).rows[0].n,0);
 await db.exec('alter table notifications drop constraint force_late_failure');
 assert.equal((await commit()).rows[0].ok,true);assert.equal((await commit()).rows[0].ok,false);
 await db.exec("delete from notifications;update kanban_tasks set title='Changed after matching'");
 assert.equal((await commit()).rows[0].ok,true);
 const row=(await db.query('select type,message from notifications')).rows[0];
 assert.equal(row.type,'STALLED_TASK');assert.ok(row.message.includes('Changed after matching'));
});

async function persistentSetup(t) {
 const f=await notificationSetup(t);const {db}=f;
 for(const name of ['012_task_resource_bookmarks','013_resource_extractions','014_resource_image_analysis','015_persistent_task_recommendations'])
  await db.exec(await migrationSql(`${name}.sql`));
 await readerPolicy(db);
 const begin=async(mode='manual',user=owner)=>(await db.query('select begin_task_recommendations($1,$2,$3) result',[task,user,mode])).rows[0].result;
 const complete=async(token,sources=[{resource_id:relevant,source_version:f.version}],user=owner)=>(await db.query("select complete_task_recommendations($1,$2,$3,$4,'gte-small','skilltrack-v1-chunk400-mean-l2') result",[task,user,token,JSON.stringify(sources)])).rows[0].result;
 const read=async(user=owner)=>(await db.query('select read_task_recommendations($1,$2) result',[task,user])).rows[0].result;
 return {...f,begin,complete,read};
}
test('saved sets include empty generations, reuse a stalled period and regenerate a new period',async t=>{
 const {db,begin,complete,read}=await persistentSetup(t);
 const first=await begin('automatic');const saved=await complete(first.token);
 assert.equal(saved.recommendations.length,1);assert.equal((await complete(first.token)).generation_id,saved.generation_id);
 assert.equal((await begin('automatic')).cached,true);
 const refresh=await begin();await complete(refresh.token,[]);
 assert.equal((await read()).generated,true);assert.deepEqual((await read()).recommendations,[]);
 assert.equal((await begin('automatic')).cached,true);
 await db.exec('update kanban_tasks set is_stalled=false,stalled_at=null');
 assert.equal((await read()).generated,true);
 await db.exec("update kanban_tasks set is_stalled=true,stalled_at=clock_timestamp()+interval '1 second'");
 assert.equal((await begin('automatic')).cached,false);
});
test('replacement is atomic on a late insert failure and does not change bookmarks',async t=>{
 const {db,begin,complete,read,version}=await persistentSetup(t);
 await complete((await begin()).token);const original=await read();
 await db.query("select set_config('request.jwt.claim.sub',$1,false)",[owner]);
 await db.exec(`insert into task_resource_bookmarks(task_id,resource_id) values('${task}','${relevant}')`);
 const next=await begin();const item={resource_id:relevant,source_version:version};
 await assert.rejects(complete(next.token,[item,item]),/duplicate key/);
 assert.equal((await read()).generation_id,original.generation_id);assert.equal((await read()).recommendations.length,1);
 await complete(next.token,[]);
 assert.equal((await db.query('select count(*)::int n from task_resource_bookmarks')).rows[0].n,1);
});
test('duplicate claims, stale workers, task edits/resume and cross-user writes are rejected',async t=>{
 const {db,begin,complete}=await persistentSetup(t);
 await assert.rejects(begin('manual',stranger),/ineligible/);
 const results=await Promise.allSettled([begin(),begin()]);assert.equal(results.filter(x=>x.status==='fulfilled').length,1);
 const old=results.find(x=>x.status==='fulfilled').value;
 await db.exec("update task_recommendation_sets set lease_expires_at=now()-interval '1 second'");
 const next=await begin();await assert.rejects(complete(old.token),/Stale/);
 await db.exec("update kanban_tasks set title='Changed title'");await assert.rejects(complete(next.token),/Stale/);
 await db.query('select fail_task_recommendations($1,$2,$3)',[task,owner,next.token]);
 const auto=await begin('automatic');await db.exec('update kanban_tasks set is_stalled=false,stalled_at=null');
 await assert.rejects(complete(auto.token),/Stale/);await assert.rejects(complete(auto.token,[],stranger),/ineligible/);
});
test('saved reads enforce current visibility and ownership, and backend writes are not client callable',async t=>{
 const {db,begin,complete,read}=await persistentSetup(t);await complete((await begin()).token);
 await db.exec(`update learning_resources set title='Current title'`);assert.equal((await read()).recommendations[0].title,'Current title');
 await db.exec('update learning_resources set moderation_hidden=true');assert.deepEqual((await read()).recommendations,[]);
 await assert.rejects(read(stranger),/access denied/);
 await db.query("select set_config('request.jwt.claim.sub',$1,false)",[owner]);await db.exec('set role authenticated');
 assert.deepEqual((await db.query('select task_recommendations($1) r',[task])).rows[0].r.recommendations,[]);
 await assert.rejects(begin(),/permission denied/);await db.exec('reset role');
 await db.query("select set_config('request.jwt.claim.sub',$1,false)",[stranger]);await db.exec('set role authenticated');
 await assert.rejects(db.query('select task_recommendations($1)',[task]),/access denied/);
});


test('focused evidence: SQL rules and normalization exactly mirror shared helpers',async t=>{
 const {db}=await lockedSetup(t);
 assert.deepEqual((await db.query('select recommendation_focus_rules() rules')).rows[0].rules,RELEVANCE_RULES);
 for(const text of [...relevanceCases.flatMap(c=>[c.task.title,c.task.description,c.resource.title,c.resource.summary,c.resource.keywords.join(' ')]),
  'React.js React Native JS TS Node.js postgres', 'Ｆｌｕｔｔｅｒ initialize', 'x '.repeat(4000)]) {
  assert.deepEqual((await db.query('select recommendation_focus($1) signal',[text])).rows[0].signal,focusedSignals(text),text.slice(0,80));
 }
});

test('calibrated positive/negative cases agree in shared scoring and real vector RPC',async t=>{
 const {db,mentor}=await lockedSetup(t);
 for(const c of relevanceCases){
  await db.exec('delete from resource_index; delete from learning_resources');
  await db.query('update kanban_tasks set title=$1,description=$2',[c.task.title,c.task.description]);
  await db.query(`insert into learning_resources(id,author_id,title,summary,category,body,tags,kind,external_url,status,moderation_hidden)
   values($1,$2,$3,$4,'Programming','Fixture source text','{}','Article','','published',false)`,[relevant,mentor,c.resource.title,c.resource.summary]);
  await analyse(db,relevant,c.resource.keywords);
  const job=await claim(db);
  const resource={...c.resource,...signals([c.resource.title,c.resource.summary,...c.resource.keywords,...c.resource.topic_tags].join(' '))};
  await db.query('select complete_resource_embedding($1,$2,$3,$4,$5,$6,$7,$8)',
   [relevant,job.claim_token,job.source.source_version,vec(c.similarity),resource.keywords,resource.topic_tags,resource.domains,resource.frameworks]);
  const q=querySignals(c.task);
  const context=(await db.query("select * from recommendation_load_owned_task($1,$2,'manual')",[task,owner])).rows[0];
  const matches=(await db.query("select * from match_resource_embeddings($1,$2,'manual',$3,$4,$5,'gte-small','skilltrack-v1-chunk400-mean-l2',$6::text[],$7::text[],$8::text[],$9::text[])",
   [task,owner,context.source_version,[relevant],vec(),q.keywords,q.topic_tags,q.frameworks,q.domains])).rows;
  const js=scoreCandidate(q,resource,c.similarity);
  assert.equal(js!==null,c.expected,c.name+' shared');
  assert.equal(matches.length,c.expected?1:0,c.name+' SQL');
  if(js) {
   assert.ok(Math.abs(matches[0].score-js.score)<1e-6,c.name+' score');
   assert.ok(Math.abs(matches[0].lexical_score-js.lexical_score)<1e-6,c.name+' lexical');
  }
  for(const weight of [0,.3,.7,1]) {
   const sql=(await db.query('select recommendation_focus_score($1,$2,$3,$4,$5) score',
    [JSON.stringify(q.focus),resource.title,resource.summary,resource.keywords,weight])).rows[0].score;
   assert.equal(sql,focusedScore(q.focus,resource,weight),c.name+' weights');
  }
 }
});

test('reported broad topic gate reproduces old false positive; objective coverage favors useful specific lessons',()=>{
 const c=relevanceCases[0],q=querySignals(c.task);
 const oldLex=.7*jaccard(q.keywords,c.resource.keywords)+.3*jaccard(q.topic_tags,c.resource.topic_tags);
 assert.ok(Math.abs(oldLex-.3/7)<1e-12);
 assert.ok(.75*.66+.25*oldLex>=.5);
 assert.equal(focusedScore(q.focus,c.resource,.7),null);
 const login=querySignals({title:'Implement Supabase login',description:''});
 const score=(index)=>scoreCandidate(login,{...relevanceCases[index].resource,...signals('supabase')},.8).score;
 assert.ok(score(6)>score(7));
});

test('ranking upgrade retains saved set and bookmarks until explicit refresh, even when new match is empty',async t=>{
 const {db,begin,complete,read}=await persistentSetup(t);
 await complete((await begin()).token);
 const original=await read();
 await db.query("select set_config('request.jwt.claim.sub',$1,false)",[owner]);
 await db.exec(`insert into task_resource_bookmarks(task_id,resource_id) values('${task}','${relevant}')`);
 await db.exec("update kanban_tasks set title='Configure Supabase client',description='Initialize SDK'");
 assert.equal((await read()).generation_id,original.generation_id);
 assert.equal((await read()).recommendations.length,1);
 assert.equal((await begin('automatic')).cached,true);
 const refresh=await begin('manual');
 const context=(await db.query("select * from recommendation_load_owned_task($1,$2,'manual')",[task,owner])).rows[0];
 const q=querySignals(context);
 const matches=(await db.query("select * from match_resource_embeddings($1,$2,'manual',$3,$4,$5,'gte-small','skilltrack-v1-chunk400-mean-l2',$6::text[],$7::text[],$8::text[],$9::text[])",
  [task,owner,context.source_version,[relevant],vec(),q.keywords,q.topic_tags,q.frameworks,q.domains])).rows;
 assert.deepEqual(matches,[]);
 await complete(refresh.token,matches);
 assert.deepEqual((await read()).recommendations,[]);
 assert.equal((await db.query('select count(*)::int n from task_resource_bookmarks')).rows[0].n,1);
});


test('focused gate stays selective across similarity values without raising global thresholds',()=>{
 for(const c of relevanceCases.filter(c=>c.name!=='low semantic evidence still rejected')) {
  const q=querySignals(c.task);
  const resource={...c.resource,...signals([c.resource.title,c.resource.summary,...c.resource.keywords,...c.resource.topic_tags].join(' '))};
  for(const similarity of [.65,.66,.7,.8,.9,.99]) {
   assert.equal(scoreCandidate(q,resource,similarity)!==null,c.expected,`${c.name} at ${similarity}`);
  }
 }
});

test('recipient entitlements filter higher-scoring resources before the limit and revocation removes access',async t=>{
 const {db}=await notificationSetup(t);
 const ids=[relevant];
 for(let i=2;i<=5;i++) {
  const id=`50000000-0000-0000-0000-${String(i).padStart(12,'0')}`; ids.push(id);
  await source(db,id); await save(db,await claim(db));
 }
 await db.exec(`create table fixture_entitlements(user_id uuid,resource_id uuid);
 grant select on fixture_entitlements to authenticated;
 create policy fixture_paid_read on learning_resources for select to authenticated using(
  status='published' and not moderation_hidden and exists(select 1 from fixture_entitlements e
   where e.user_id=auth.uid() and e.resource_id=learning_resources.id));
 insert into fixture_entitlements values('${owner}','${relevant}');`);
 await db.query('update resource_embeddings set embedding=$1 where resource_id=$2',[vec(.8),relevant]);
 const visible=async()=>(await db.query('select id from recommendation_resources_for_recipient($1)',[owner])).rows.map(r=>r.id);
 assert.deepEqual(await visible(),[relevant]);
 assert.deepEqual((await match(db,await visible())).map(r=>r.resource_id),[relevant]);
 await db.exec('delete from fixture_entitlements');
 assert.deepEqual(await match(db,await visible()),[]);
 await db.exec('set role authenticated');
 await assert.rejects(db.query('select recommendation_focus_rules()'),/permission denied/);
 await db.exec('reset role');
});


async function lockedSetup(t) {
 const f=await persistentSetup(t), {db}=f;
 const mentor='10000000-0000-0000-0000-000000000003';
 await db.exec(`alter table auth.users add column email_confirmed_at timestamptz default now();
 alter table profiles add column role text default 'student';
 create table content_publishers(user_id uuid);
 create table tutor_profiles(user_id uuid,is_listed boolean);
 create table mentor_payments(mentor_id uuid,learner_id uuid,status text,purchase_kind text);
 alter table learning_resources add column author_name text default 'Mentor',add column attachment_path text default 'PRIVATE_PATH';
 insert into profiles values('${mentor}','mentor');insert into auth.users(id,email) values('${mentor}','mentor@example.test');
 insert into content_publishers values('${mentor}'); insert into tutor_profiles values('${mentor}',true);
 update learning_resources set author_id='${mentor}',body='PROTECTED_BODY',external_url='https://private.example/file';
 drop policy fixture_owner_read on learning_resources;`);
 const schema=await readFile(new URL('../migrations/001_initial_schema.sql',import.meta.url),'utf8');
 for(const name of ['is_verified_account','can_author_content','is_student_account','is_content_publisher','has_mentor_library_access','can_read_mentor_resource']) {
  const definition=schema.match(new RegExp(`CREATE OR REPLACE FUNCTION "public"\\."${name}"[\\s\\S]*?\\$\\$;`));
  assert.ok(definition,name); await db.exec(definition[0]);
 }
 await db.exec(`create policy actual_paid_access on learning_resources for select to authenticated using(can_read_mentor_resource(author_id,status,moderation_hidden));`);
 await analyse(db);await save(db,await claim(db));
 await db.exec(await readFile(new URL('../migrations/008_locked_task_recommendation_previews.sql',import.meta.url),'utf8'));
 await db.exec(await readFile(new URL('../migrations/010_recommendation_prerequisites.sql',import.meta.url),'utf8'));
 await db.exec('create table task_checklist_items(id uuid primary key default gen_random_uuid(),task_id uuid not null references kanban_tasks(id),title varchar(300) not null,position integer not null,is_completed boolean default false)');
 await db.exec(await readFile(new URL('../migrations/011_task_recommendation_checklist_context.sql',import.meta.url),'utf8'));
 await db.exec(await migrationSql('015_stalled_alert_optional_resource_title.sql'));
 const version=(await db.query('select source_version from resource_embeddings')).rows[0].source_version;
 const previews=(user=owner,ids=null)=>db.query('select * from recommendation_previews_for_recipient($1,$2,$3)',[task,user,ids]);
 const complete=(token,sources=[{resource_id:relevant,source_version:version}])=>db.query("select complete_task_recommendations($1,$2,$3,$4,'gte-small','skilltrack-v1-chunk400-mean-l2') result",[task,owner,token,JSON.stringify(sources)]);
 const asUser=async(sql,args=[],user=owner)=>{
  await db.query("select set_config('request.jwt.claim.sub',$1,false)",[user]); await db.exec('set role authenticated');
  try{return await db.query(sql,args);}finally{await db.exec('reset role');}
 };
 return {...f,mentor,version,previews,complete,asUser};
}

test('unpaid recommendation metadata ranks and persists without granting content, bookmark or payment access',async t=>{
 const {db,mentor,previews,begin,complete,asUser}=await lockedSetup(t);
 const rows=(await previews()).rows;
 assert.equal(rows.length,1); assert.equal(rows[0].has_access,false);assert.equal(rows[0].mentor_id,mentor);
 assert.deepEqual(Object.keys(rows[0]).sort(),['id','title','summary','kind','updated_at','mentor_id','mentor_name','has_access'].sort());
 assert.equal((await match(db,rows.map(r=>r.id))).length,1);
 assert.equal((await asUser('select * from learning_resources')).rows.length,0);
 await assert.rejects(asUser('select set_task_resource_bookmark($1,$2,true)',[task,relevant]),/row-level security/);
 assert.equal((await db.query('select count(*)::int n from mentor_payments')).rows[0].n,0);
 await complete((await begin()).token);
 const saved=(await asUser('select task_recommendations($1) result',[task])).rows[0].result;
 assert.equal(saved.recommendations[0].has_access,false);
 assert.equal(saved.recommendations[0].mentor_id,mentor);
 assert.deepEqual(Object.keys(saved.recommendations[0]).sort(),['resource_id','title','summary','type','mentor_id','mentor_name','has_access'].sort());
 assert.ok(!JSON.stringify(saved).includes('PROTECTED_BODY'));assert.ok(!JSON.stringify(saved).includes('PRIVATE_PATH'));assert.ok(!JSON.stringify(saved).includes('https://private'));
 assert.ok(!('sources' in saved));
 await assert.rejects(asUser('select task_recommendations($1)',[task],stranger),/Task access denied/);
 await assert.rejects(asUser('select * from recommendation_previews_for_recipient($1,$2)',[task,owner]),/permission denied/);
 await assert.rejects(asUser('select * from recommendation_discovery($1)',[task]),/permission denied/);
});

test('saved metadata refresh tracks confirmed payment, cancellation, failure and revocation without regenerating',async t=>{
 const {db,mentor,begin,complete,asUser}=await lockedSetup(t); await complete((await begin()).token);
 const read=async()=>(await asUser('select task_recommendations($1) result',[task])).rows[0].result;
 const first=await read();
 for(const state of ['pending','failed','cancelled','paid','cancelled']) {
  await db.exec('delete from mentor_payments');
  await db.query("insert into mentor_payments values($1,$2,$3,'materials')",[mentor,owner,state]);
  const next=await read();assert.equal(next.generation_id,first.generation_id);
  assert.equal(next.recommendations[0].has_access,state==='paid');
  assert.equal((await asUser('select * from learning_resources')).rows.length,state==='paid'?1:0);
  if(state==='paid') await asUser('select set_task_resource_bookmark($1,$2,true)',[task,relevant]);
 }
 assert.equal((await db.query('select count(*)::int n from task_resource_bookmarks')).rows[0].n,1);
});

test('preview discovery excludes hidden, draft, unlisted, nonpublisher and stale indices before ranking; saved sets survive',async t=>{
 const {db,previews,begin,complete,asUser}=await lockedSetup(t);await complete((await begin()).token);
 const generation=(await asUser('select task_recommendations($1) result',[task])).rows[0].result.generation_id;
 await db.exec('begin');
 for(const [table,change] of [['learning_resources','moderation_hidden=true'],['learning_resources',"status='draft'"],['tutor_profiles','is_listed=false'],['content_publishers','user_id=null'],['resource_embeddings',"indexed_version='stale',source_version='stale'"],['resource_embeddings',"status='pending'"]]) {
  await db.exec('savepoint before_change'); await db.exec(`update ${table} set ${change}`);
  assert.deepEqual((await previews()).rows,[]);
  assert.deepEqual(await match(db,[relevant]),[]); // forged/stale candidate IDs still fail eligibility
  const read=(await asUser('select task_recommendations($1) result',[task])).rows[0].result;
  assert.equal(read.generation_id,generation);assert.deepEqual(read.recommendations,[]);
  await db.exec('rollback to before_change');
 }
 await db.exec('commit');
 await db.exec("update kanban_tasks set title='Configure Flutter project',description='Initialize Supabase client SDK'");
 assert.deepEqual(await match(db,[relevant]),[]);
});

test('final stalled alert RPC handles optional recommendations and one notification per episode', async t => {
 const {db, episode, version} = await lockedSetup(t);
 const context = await checklistContext(db, 'automatic');
 const withoutResource = (recipient = owner) =>
   db.query('select public.enqueue_stalled_period_alert($1,$2,$3) as created', [task,recipient,episode]);
 const withResource = () =>
   db.query('select public.enqueue_stalled_period_alert($1,$2,$3,$4,$5,$6) as created',
     [task,owner,episode,relevant,version,context.source_version]);

 for (const scenario of [
   {name:'recommendations off without a resource', stalled:true, rec:false, expected:'STALLED_TASK'},
   {name:'recommendations off with a resource', stalled:true, rec:false, candidate:true, expected:'STALLED_TASK'},
   {name:'recommendations on without a match', stalled:true, rec:true, expected:'STALLED_TASK'},
   {name:'withdrawn match', stalled:true, rec:true, candidate:true, hidden:true, expected:'STALLED_TASK'},
   {name:'eligible recommendation', stalled:false, rec:true, candidate:true, expected:'LEARNING_RESOURCE_RECOMMENDATION'},
   {name:'both disabled', stalled:false, rec:false, candidate:true},
   {name:'not stalled', stalled:true, rec:true, ineligible:true},
 ]) {
   await t.test(scenario.name, async () => {
     await db.exec('begin');
     try {
       await db.query(`insert into notification_preferences(user_id,stalled_task_enabled,recommendation_enabled)
         values ($1,$2,$3) on conflict (user_id) do update set stalled_task_enabled=excluded.stalled_task_enabled,
         recommendation_enabled=excluded.recommendation_enabled`, [owner,scenario.stalled,scenario.rec]);
       if (scenario.hidden) await db.query('update learning_resources set moderation_hidden=true where id=$1',[relevant]);
       if (scenario.ineligible) await db.query('update kanban_tasks set is_stalled=false where id=$1',[task]);
       assert.equal((await withoutResource(stranger)).rows[0].created, false);
       const result = await (scenario.candidate ? withResource() : withoutResource());
       assert.equal(result.rows[0].created, Boolean(scenario.expected));
       assert.equal((await withoutResource()).rows[0].created, false);
       const {rows} = await db.query('select user_id,task_id,type,context_type,message,action_data from notifications');
       assert.deepEqual(rows.map(row => row.type), scenario.expected ? [scenario.expected] : []);
       if (rows.length) {
         const [row] = rows;
         assert.equal(row.user_id, owner);
         assert.equal(row.task_id, task);
         if (row.type === 'STALLED_TASK') {
           assert.equal(row.context_type, 'TASK');
           assert.match(row.message, /stagnation score of 70\/100/);
           assert.deepEqual(Object.keys(row.action_data), ['stalled_at']);
         } else {
           assert.equal(row.context_type, 'RECOMMENDATION');
           assert.equal(row.action_data.resource_id, relevant);
           assert.match(row.message, /Flutter row layout/);
         }
       }
     } finally {
       await db.exec('rollback');
     }
   });
 }
});

test('locked stalled notifications retain safe titles and task recommendation destination',async t=>{
 const {db,version,ctx,episode}=await lockedSetup(t);
 const result=await db.query('select enqueue_stalled_period_alert($1,$2,$3,$4,$5,$6) ok',[task,owner,episode,relevant,version,ctx.source_version]);
 assert.equal(result.rows[0].ok,true);
 const row=(await db.query('select type,action_data,message from notifications')).rows[0];
 assert.equal(row.type,'LEARNING_RESOURCE_RECOMMENDATION');assert.equal(row.action_data.section,'learning_resources');
 assert.ok(!JSON.stringify(row).includes('PROTECTED'));assert.ok(!JSON.stringify(row).includes('private.example'));
 assert.equal((await db.query('select count(*)::int n from mentor_payments')).rows[0].n,0);
});

async function checklistContext(db, mode='manual', user=owner) {
 return (await db.query('select * from recommendation_task_context($1,$2,$3)',[task,user,mode])).rows[0];
}

test('checklist context is ordered, bounded, owner-scoped and versioned independently of checkmarks',async t=>{
 const {db,asUser}=await lockedSetup(t);
 const read=()=>checklistContext(db);
 const empty=await read();
 assert.equal(empty.checklist_text,'');
 assert.equal(buildTaskText(empty),buildTaskText({...empty,checklist_text:undefined}));
 assert.equal(await checklistContext(db,'manual',stranger),undefined);
 await assert.rejects(asUser('select * from recommendation_task_context($1,$2,$3)',[task,owner,'manual']),/permission denied/);
 const insert=(id,title,position)=>db.query('insert into task_checklist_items(task_id,title,position) values($1,$2,$3)',[id,title,position]);
 const otherTask='20000000-0000-0000-0000-000000000002', otherBoard='40000000-0000-0000-0000-000000000002', otherProject='30000000-0000-0000-0000-000000000002';
 await db.query("insert into projects(id,owner_id,status) values($1,$2,'active')",[otherProject,stranger]);
 await db.query('insert into kanban_boards(id,project_id) values($1,$2)',[otherBoard,otherProject]);
 await db.query("insert into kanban_tasks(id,board_id,title,status,is_stalled) values($1,$2,'Different task','in_progress',false)",[otherTask,otherBoard]);
 await insert(otherTask,'Other task private text',1);
 assert.deepEqual((await db.query("select * from recommendation_task_context($1,$2,'manual')",[otherTask,owner])).rows,[]);
 assert.deepEqual(await read(),empty);
 await insert(task,'Second item',2);
 const second=await read();
 await insert(task,'First item',1);
 const both=await read();
 assert.equal(both.checklist_text,'First item\nSecond item');
 assert.notEqual(both.source_version,second.source_version);
 await db.exec('update task_checklist_items set is_completed=true');
 assert.deepEqual(await read(),both);
 await db.exec("update task_checklist_items set position=0 where title='Second item'");
 const reordered=await read();
 assert.equal(reordered.checklist_text,'Second item\nFirst item');
 assert.notEqual(reordered.source_version,both.source_version);
 await db.exec("delete from task_checklist_items where title='First item'");
 assert.equal((await read()).source_version,second.source_version);
 await db.exec("update task_checklist_items set title='Changed' where title='Second item'");
 assert.notEqual((await read()).source_version,second.source_version);
 await db.query("insert into task_checklist_items(task_id,title,position) select $1,repeat('x',300),n from generate_series(1,12) n",[task]);
 const long=await read();
 assert.equal(long.checklist_text.split('\n').length,10);
 assert.equal(long.checklist_text.split('\n')[9].length,80);
 await db.exec("update task_checklist_items set title='Beyond excerpt' where position=12");
 const changed=await read();
 assert.equal(changed.checklist_text,long.checklist_text);
 assert.notEqual(changed.source_version,long.source_version);
});

test('checklist-only evidence feeds the embedding and both ranking modes; stale generation leaves saved set intact',async t=>{
 const {db,mentor,previews,begin,complete,asUser,episode}=await lockedSetup(t);
 await db.exec("update kanban_tasks set title='Implement user registration and login',description=''");
 const lesson='50000000-0000-0000-0000-000000000099';
 await source(db,lesson,'Supabase authentication',['supabase','authentication']);
 await db.query('update learning_resources set author_id=$1 where id=$2',[mentor,lesson]);
 await analyse(db,lesson,['supabase','authentication']);
 const job=await claim(db);
 await save(db,job);
 const lessonVersion=job.source.source_version;
 const ids=(await previews()).rows.map(r=>r.id);
 const rank=async(ctx,mode)=>{
   const q=querySignals(ctx);
   return (await db.query("select resource_id,lexical_score from match_resource_embeddings($1,$2,$3,$4,$5,$6,'gte-small','skilltrack-v1-chunk400-mean-l2',$7::text[],$8::text[],$9::text[],$10::text[])",
     [task,owner,mode,ctx.source_version,ids,vec(),q.keywords,q.topic_tags,q.frameworks,q.domains])).rows;
 };
 assert.deepEqual(await rank(await checklistContext(db),'manual'),[]);
 await db.query("insert into task_checklist_items(task_id,title,position) values($1,'Integrate Supabase authentication client',0)",[task]);
 const ctx=await checklistContext(db);
 assert.match(buildTaskText(ctx),/Checklist: Integrate Supabase authentication client/);
 assert.ok(querySignals(ctx).focus.technologies.includes('supabase'));
 for(const mode of ['manual','automatic']){
   assert.deepEqual(await checklistContext(db,mode),ctx);
   const matches=await rank(ctx,mode);
   assert.deepEqual(matches.map(x=>x.resource_id),[lesson]);
   assert.equal(matches[0].lexical_score,scoreCandidate(querySignals(ctx),{title:'Supabase authentication',summary:'Learn layouts',keywords:['supabase','authentication']},1).lexical_score);
 }
 const initial=await begin('automatic');
 assert.equal(initial.task_version,ctx.source_version);
 await db.exec('update task_checklist_items set is_completed=true');
 await complete(initial.token,[{resource_id:lesson,source_version:lessonVersion}]);
 const saved=()=>asUser('select task_recommendations($1) result',[task]).then(r=>r.rows[0].result);
 assert.equal((await saved()).generation_id,initial.token);
 await db.query("insert into mentor_payments values($1,$2,'paid','materials')",[mentor,owner]);
 await asUser('select set_task_resource_bookmark($1,$2,true)',[task,lesson]);
 const refresh=await begin();
 await db.exec("update task_checklist_items set title='Configure Firebase auth'");
 assert.deepEqual(await rank(ctx,'manual'),[]);
 await assert.rejects(complete(refresh.token,[]),/Stale recommendation generation/);
 assert.equal((await saved()).generation_id,initial.token);
 assert.equal((await begin('automatic')).cached,true);
 await db.query('select enqueue_stalled_period_alert($1,$2,$3,$4,$5,$6) ok',[task,owner,episode,lesson,lessonVersion,ctx.source_version]);
 assert.deepEqual((await db.query('select type from notifications')).rows,[{type:'STALLED_TASK'}]);
 await db.query('select fail_task_recommendations($1,$2,$3)',[task,owner,refresh.token]);
 const next=await begin();
 assert.notEqual(next.task_version,ctx.source_version);
 await complete(next.token,[]);
 assert.deepEqual((await saved()).recommendations,[]);
 assert.deepEqual((await db.query('select resource_id from task_resource_bookmarks where task_id=$1',[task])).rows,[{resource_id:lesson}]);
});
