import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import test from 'node:test';
import { PGlite } from '@electric-sql/pglite';

const migration = await readFile(new URL('../migrations/009_automatic_project_status.sql', import.meta.url), 'utf8');
const setup = `
  create role authenticated; create role anon;
  create table projects(id uuid primary key, status text not null);
  create table kanban_boards(id uuid primary key, project_id uuid not null references projects on delete cascade, is_archived boolean not null default false);
  create table kanban_tasks(id uuid primary key, board_id uuid not null references kanban_boards on delete cascade, status text not null, is_archived boolean not null default false);
`;
const [p,q,a,b,t,u] = Array.from({length:6}, () => randomUUID());
const seed = `
  insert into projects values ('${p}','completed'),('${q}','archived');
  insert into kanban_boards values ('${a}','${p}',false),('${b}','${q}',false);
`;
const status = async (db,id=p) => (await db.query('select status from projects where id=$1',[id])).rows[0].status;

test('backfill, eligibility, archive/restore, bulk changes, moves and cascades', async () => {
  const db = new PGlite();
  try {
    const prior = randomUUID(), priorBoard = randomUUID();
    await db.exec(setup + seed + `
      insert into projects values ('${prior}','active');
      insert into kanban_boards values ('${priorBoard}','${prior}',false);
      insert into kanban_tasks values (gen_random_uuid(),'${priorBoard}','completed',false);
    `);
    await db.exec(migration);
    assert.equal(await status(db,prior),'completed');
    await db.query('delete from projects where id=$1',[prior]);
    const exec = sql => db.exec(sql);
    const verify = async (expected, other) => {
      assert.equal(await status(db),expected);
      if (other) assert.equal(await status(db,q),other);
    };
    await verify('active','archived');
    await exec(`update projects set status='completed' where id='${p}';
      insert into kanban_tasks values ('${t}','${a}','completed',false),('${u}','${a}','todo',false)`);
    await verify('active');
    await exec("update kanban_tasks set status='completed'");
    await verify('completed');
    await exec(`update projects set status='active' where id='${p}'`);
    await verify('completed');
    await exec(`update kanban_tasks set status='in_progress' where id='${t}'`);
    await verify('active');
    await exec(`update kanban_tasks set is_archived=true where id='${t}'`);
    await verify('completed');
    await exec(`update kanban_tasks set is_archived=false where id='${t}'`);
    await verify('active');
    await exec(`update kanban_tasks set board_id='${b}' where id='${t}'`);
    await verify('completed','archived');
    await exec(`update projects set status='active' where id='${q}'`);
    await verify('completed','active');
    await exec(`update kanban_boards set project_id='${p}' where id='${b}'`);
    await verify('active','active');
    await exec(`update kanban_boards set is_archived=true where id='${b}'`);
    await verify('completed');
    await exec(`update kanban_boards set is_archived=false where id='${b}'`);
    await verify('active');
    await exec(`delete from kanban_tasks where id='${t}'`);
    await verify('completed');
    await exec(`update projects set status='archived' where id='${p}';
      update kanban_tasks set status='todo'; update kanban_tasks set status='completed'`);
    await verify('archived');
    await exec(`update projects set status='active' where id='${p}'`);
    await verify('completed');
    await exec(`insert into kanban_tasks values ('${t}','${a}','todo',false)`);
    await verify('active');
    await exec(`delete from kanban_boards where id='${a}'`);
    await verify('active');
    await exec('delete from projects');
    assert.equal((await db.query('select * from kanban_tasks')).rows.length,0);
  } finally { await db.close(); }
});

// Optional native runner creates its own temporary cluster; it accepts no DB URL.
test('independent PostgreSQL sessions serialize completion and roll back a contended move', {
  skip: !process.env.SKILLTRACK_EMBEDDED_PG_MODULE,
}, async () => {
  const {default: EmbeddedPostgres} = await import(process.env.SKILLTRACK_EMBEDDED_PG_MODULE);
  const socket = createServer();
  await new Promise(resolve => socket.listen(0,'127.0.0.1',resolve));
  const port = socket.address().port;
  await new Promise(resolve => socket.close(resolve));
  const fixtureDir = await mkdtemp(join(resolve(tmpdir()),'skilltrack-status-'));
  const pgCtl = process.env.SKILLTRACK_TEST_PG_CTL || 'pg_ctl';
  const server = new EmbeddedPostgres({
    databaseDir: fixtureDir, port, persistent:true, password:randomUUID(),
    onLog:()=>{},
  });
  await server.initialise();
  // pg_ctl performs a graceful shutdown, including all child processes on Windows.
  const ctl = (...args) => execFileSync(pgCtl, ['-D',fixtureDir,'-w',...args], {windowsHide:true,stdio:'ignore',timeout:30000});
  ctl('start','-l',join(fixtureDir,'fixture.log'),'-o',`-p ${port} -c listen_addresses=127.0.0.1`);
  const first=server.getPgClient(), second=server.getPgClient();
  try {
    await Promise.all([first.connect(),second.connect()]);
    await first.query(setup + seed + migration);
    await first.query(`update kanban_boards set project_id='${p}' where id='${b}';
      insert into kanban_tasks values ('${t}','${a}','todo',false),('${u}','${b}','todo',false)`);
    await first.query('begin');
    await first.query("update kanban_tasks set status='completed' where id=$1",[t]);
    const completion = second.query("update kanban_tasks set status='completed' where id=$1",[u]);
    const waiting = () => first.query('select cardinality(pg_blocking_pids($1)) as n',[second.processID]);
    while (!(await waiting()).rows[0].n) {
      await Promise.race([completion.then(() => assert.fail('Expected the second writer to wait')),
        new Promise(resolve => setTimeout(resolve, 2))]);
    }
    await first.query('commit');
    await completion;
    assert.equal(await status(first),'completed');
    await first.query("update kanban_tasks set status='todo'");
    await first.query('begin isolation level repeatable read');
    assert.equal(await status(first),'active');
    await second.query("update kanban_tasks set status='completed' where id=$1",[u]);
    await assert.rejects(first.query("update kanban_tasks set status='completed' where id=$1",[t]),{code:'40001'});
    await first.query('rollback');
    await first.query("update kanban_tasks set status='completed' where id=$1",[t]);
    assert.equal(await status(first),'completed');
    await first.query('begin');
    await first.query('select id from projects where id=$1 for no key update',[p]);
    await assert.rejects(second.query('update kanban_boards set project_id=$1 where id=$2',[q,b]), {code:'40001'});
    await first.query('commit');
    assert.equal((await first.query('select project_id from kanban_boards where id=$1',[b])).rows[0].project_id,p);
    await second.query('update kanban_boards set project_id=$1 where id=$2',[q,b]);
    assert.equal(await status(second,q),'archived');
    await second.query('update projects set status=$1 where id=$2',['active',q]);
    assert.equal(await status(second,q),'completed');
  } finally {
    await Promise.allSettled([first.end(),second.end()]);
    ctl('stop','-m','fast');
    assert.equal(dirname(fixtureDir),resolve(tmpdir()));
    await rm(fixtureDir,{recursive:true,force:true});
  }
});
