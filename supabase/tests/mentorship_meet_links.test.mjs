import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { PGlite } from '@electric-sql/pglite';

test('only the learner of a confirmed paid session can fetch its Meet URL', async () => {
  const db = new PGlite();
  const id = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
  const [mentor, learner, stranger, slot, payment, request] = [1, 2, 3, 4, 5, 6].map(id);
  const link = 'https://meet.google.com/abc-defg-hij';
  try {
    await db.exec(`
      create role anon;
      create role authenticated;
      create schema auth;
      create function auth.uid() returns uuid language sql as
        $$ select current_setting('request.jwt.claim.sub', true)::uuid $$;
      create table tutor_profiles(user_id uuid primary key);
      create table profiles(id uuid primary key, full_name text);
      create table mentor_slots(id uuid primary key, mentor_id uuid, starts_at timestamptz);
      create table mentor_payments(id uuid primary key, mentor_id uuid, learner_id uuid,
        purchase_kind text, session_slot_id uuid, status text);
      create table mentorship_requests(id uuid primary key, mentor_id uuid, learner_id uuid,
        slot_id uuid, payment_order_id uuid, status text);
      create function publish_mentor_schedule(text, text, text, text, text, jsonb, integer, integer)
        returns void language plpgsql as $$
        begin
          if auth.uid() <> '${mentor}' then raise exception 'Only mentors can publish'; end if;
        end;
        $$;
      insert into tutor_profiles values ('${mentor}');
      insert into profiles values ('${mentor}', 'Mentor');
      insert into mentor_slots values ('${slot}', '${mentor}', now());
      insert into mentor_payments values ('${payment}', '${mentor}', '${learner}',
        'session', '${slot}', 'pending');
      insert into mentorship_requests values ('${request}', '${mentor}', '${learner}',
        '${slot}', '${payment}', 'accepted');
    `);
    await db.exec(await readFile(new URL('../migrations/012_mentorship_meet_links.sql', import.meta.url), 'utf8'));
    const asUser = async (user, query) => {
      await db.exec(`select set_config('request.jwt.claim.sub', '${user}', false); set role authenticated;`);
      try {
        return (await db.query(query)).rows;
      } finally {
        await db.exec('reset role');
      }
    };
    const save = (url) => `select publish_mentor_schedule_with_meet('', '', '', '', '', '[]', 60, 480, '${url}')`;
    const lookup = `select meet_url from my_paid_mentorship_meetings('${request}')`;
    await assert.rejects(asUser(learner, save(link)), /Only mentors/);
    await assert.rejects(asUser(mentor, save('https://example.com/room')), /check constraint/);
    await asUser(mentor, save(link));
    await assert.rejects(asUser(learner, 'select * from mentor_meet_settings'), /permission denied/);
    assert.deepEqual(await asUser(mentor, 'select my_mentor_meet_link() as url'), [{ url: link }]);
    assert.deepEqual(await asUser(learner, 'select my_mentor_meet_link() as url'), [{ url: null }]);
    assert.deepEqual(await asUser(learner, lookup), []);
    await db.exec("update mentor_payments set status = 'paid', purchase_kind = 'materials'");
    assert.deepEqual(await asUser(learner, lookup), []);
    await db.exec("update mentor_payments set purchase_kind = 'session'; update mentorship_requests set status = 'pending'");
    assert.deepEqual(await asUser(learner, lookup), []);
    await db.exec("update mentorship_requests set status = 'accepted'");
    assert.deepEqual(await asUser(learner, 'select request_id, meet_url from my_paid_mentorship_meetings()'), [
      { request_id: request, meet_url: null },
    ]);
    assert.deepEqual(await asUser(stranger, lookup), []);
    assert.deepEqual(await asUser(learner, lookup), [{ meet_url: link }]);
    await db.exec("update mentorship_requests set status = 'completed'");
    assert.deepEqual(await asUser(learner, lookup), []);
    await db.exec("update mentorship_requests set status = 'accepted'; update mentor_payments set status = 'cancelled'");
    assert.deepEqual(await asUser(learner, lookup), []);
    await asUser(mentor, save(''));
    assert.deepEqual(await asUser(mentor, 'select my_mentor_meet_link() as url'), [{ url: null }]);
  } finally {
    await db.close();
  }
});
