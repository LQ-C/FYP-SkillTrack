import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFile, readdir } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { vector } from '@electric-sql/pglite-pgvector';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { uuid_ossp } from '@electric-sql/pglite/contrib/uuid_ossp';
import { pg_stat_statements } from '@electric-sql/pglite/contrib/pg_stat_statements';

const root = fileURLToPath(new URL('../../', import.meta.url));
const directory = new URL('../migrations/', import.meta.url);
const migrations = (await readdir(directory)).sort();
const platform = await readFile(new URL('../marketplace_history/local_test_platform.sql', import.meta.url), 'utf8');
const local = 'db8b6ab', teammate = 'f7ebf2a';

function original(commit, path) {
  return execFileSync('git', ['show', commit + ':supabase/' + path], { cwd: root, encoding: 'utf8', maxBuffer: 4000000 });
}

async function run(db, sql, label) {
  // The embedded engine has no Vault, cron scheduler or outbound HTTP extensions.
  // Keep every application statement and execute the same file in a fresh session context.
  sql = sql.replace(/\r\n/g, '\n').replace(/^CREATE EXTENSION IF NOT EXISTS "(supabase_vault|pg_net|pg_cron)" WITH SCHEMA "\w+";/gm,'');
  try {
    await db.exec("reset search_path; reset check_function_bodies; reset row_security;");
    await db.exec(sql);
  } catch (e) { throw new Error(label + ': ' + e.message); }
}

async function schema(db) {
  const queries = [
    "select p.oid::regprocedure::text id, pg_get_functiondef(p.oid) definition, p.proacl::text acl, pg_get_userbyid(proowner) owner from pg_proc p where pronamespace='public'::regnamespace order by 1",
    "select n.nspname,c.relname,c.relkind,c.relrowsecurity,c.relreplident,c.relacl::text from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','storage') order by 1,2",
    "select * from pg_policies where schemaname in ('public','storage') order by schemaname,tablename,policyname",
    "select tgrelid::regclass::text, pg_get_triggerdef(oid) from pg_trigger where not tgisinternal order by 1,2",
    "select conrelid::regclass::text,conname,pg_get_constraintdef(oid) from pg_constraint where connamespace in ('public'::regnamespace,'storage'::regnamespace) order by 1,2",
    "select schemaname,tablename,indexname,indexdef from pg_indexes where schemaname in ('public','storage') order by 1,2,3",
    "select schemaname,viewname,definition from pg_views where schemaname in ('public','storage') order by 1,2",
    "select table_schema,table_name,column_name,data_type,is_nullable,column_default from information_schema.columns where table_schema in ('public','storage') order by 1,2,3",
    "select pubname,schemaname,tablename from pg_publication_tables order by 1,2,3",
    "select id,public,file_size_limit,allowed_mime_types from storage.buckets order by id"
  ];
  const snapshot = [];
  for (const q of queries) snapshot.push((await db.query(q)).rows);
  return snapshot;
}

const scenarios = [
  { name: 'fresh', pending: migrations },
  // Existing SQL Editor installs can have upstream 015/016 without the local stalled-alert fix.
  { name: 'purchase/review branch', canonicalUpstream: '4e4edac', pending: migrations.slice(14, 15) },
  { name: 'local', commit: local, pending: migrations.slice(11) },
  { name: 'teammate', commit: teammate, pending: [...migrations.slice(8, 11), ...migrations.slice(13)] },
  {
    name: 'teammate README without original 022 and 023',
    commit: teammate,
    omitted: ['022', '023'],
    pending: [...migrations.slice(6, 11), ...migrations.slice(13)],
  },
];

const learner = '00000000-0000-4000-a000-000000000073';
const mentor = '00000000-0000-4000-a000-000000000074';

async function account(db, id, role) {
  await db.query(`insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data)
    values ($1,$2,now(),jsonb_build_object('full_name','Test User','date_of_birth','2000-01-01','role',$3::text))`,
    [id, role + '@example.invalid', role]);
}

async function checkBookingDates(db) {
  await account(db, mentor, 'mentor');
  await db.query(`update tutor_profiles set weekly_availability = (
    select jsonb_agg(jsonb_build_object('day', day, 'start', 480, 'end', 1080))
    from generate_series(1, 7) day), utc_offset_minutes = 480 where user_id = $1`, [mentor]);
  await db.query("select set_config('request.jwt.claim.sub',$1,false)", [learner]);
  await db.exec('set role authenticated');
  const result = await db.query(`select count(distinct ((starts_at at time zone 'UTC') + interval '8 hours')::date)::int days,
    bool_and(starts_at > now() and ends_at > starts_at) valid
    from public.available_mentor_schedule($1)`, [mentor]);
  assert.ok(result.rows[0].days >= 27, 'the student can see the full four-week schedule');
  assert.equal(result.rows[0].valid, true);
  await db.exec('reset role');
}

async function checkMaterialsPurchase(db) {
  const skill = 'Databases - Beginner';
  await db.query("update tutor_profiles set is_listed=true, expertise=$2 where user_id=$1",
    [mentor, skill + ';Flutter - Intermediate']);
  await db.query('insert into mentor_payment_offers(mentor_id,amount) values ($1,1000) on conflict (mentor_id) do update set amount=excluded.amount', [mentor]);
  await db.exec('set role authenticated');
  const review = () => db.query("select review_mentor_materials($1,5,'Useful materials')", [mentor]);
  const access = async () => (await db.query('select mentor_payment_access($1) as state', [mentor])).rows[0].state;
  assert.equal((await access()).materials, false);
  await assert.rejects(review, /before leaving a review/);
  await assert.rejects(db.query('select prepare_materials_checkout($1,null)', [mentor]), /Choose an expertise/);
  await assert.rejects(db.query("select prepare_materials_checkout($1,'Missing')", [mentor]), /no longer available/);
  const order = (await db.query('select id,materials_expertise from prepare_materials_checkout($1,$2)', [mentor, skill])).rows[0];
  assert.equal(order.materials_expertise, skill);
  assert.equal((await access()).purchased_materials, false);
  await db.query("select complete_demo_mentor_payment($1,'success')", [order.id]);
  assert.equal((await access()).materials, true);
  await review();
  await review();
  assert.equal((await access()).reviewed_materials, true);
  await db.exec('reset role');
  const count = await db.query('select count(*)::int as n from mentor_reviews where materials_payment_id=$1', [order.id]);
  assert.equal(count.rows[0].n, 1);
}

test('fresh install and branch upgrades converge in isolated PostgreSQL', async () => {
  const versions = migrations.map(name => name.slice(0, 3));
  assert.deepEqual(versions, Array.from({ length: 17 }, (_, i) => String(i + 1).padStart(3, '0')));
  let expected;
  for (const scenario of scenarios) {
    const db = new PGlite({ extensions: { vector, pgcrypto, uuid_ossp, pg_stat_statements } });
    try {
      await db.exec(`create role anon; create role authenticated; create role service_role bypassrls;
        create schema auth; create schema storage; create schema extensions; create schema vault;
        create table auth.users(id uuid primary key,email text,raw_user_meta_data jsonb,created_at timestamptz default now());
        create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
        create publication supabase_realtime;`);
      await db.exec(platform);
      if (scenario.canonicalUpstream) {
        const ref = scenario.canonicalUpstream;
        const originals = [...migrations.slice(0, 14),
          '015_materials_purchase_expertise.sql', '016_mentor_materials_reviews.sql'];
        for (const file of originals) await run(db, original(ref, 'migrations/' + file), file);
      }
      if (scenario.commit) {
        const tree = execFileSync('git', ['ls-tree', '--name-only', scenario.commit + ':supabase/migrations'],
          { cwd: root, encoding: 'utf8' });
        const historical = tree.split(/\r?\n/).filter(name =>
          /^0(1[7-9]|2\d)_/.test(name) && !scenario.omitted?.includes(name.slice(0, 3))).sort();
        const files = ['marketplace_history/combined_schema_marketplace_profiles_v2.sql',
          'setup/marketplace_private_buckets.sql', ...historical.map(name => 'migrations/' + name)];
        for (const file of files) await run(db, original(scenario.commit, file), file);
        await account(db, learner, 'student');
      }
      for (const name of scenario.pending) {
        await run(db, await readFile(new URL(name, directory), 'utf8'), scenario.name + '/' + name);
      }
      await db.exec('reset search_path');
      if (scenario.commit) {
        assert.equal((await db.query('select id from profiles where id = $1', [learner])).rows[0]?.id, learner);
      } else {
        await account(db, learner, 'student');
      }
      await checkBookingDates(db);
      await checkMaterialsPurchase(db);
      const snapshot = await schema(db);
      if (expected) assert.deepEqual(snapshot, expected, scenario.name);
      else expected = snapshot;
    } finally {
      await db.close();
    }
  }
});
