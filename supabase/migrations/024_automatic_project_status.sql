-- Apply once after the integrated project/task schema. No task rows are written.
begin;
-- Acquire all migration write locks up front, or abort before installing anything.
lock table public.kanban_boards, public.kanban_tasks, public.projects
  in share row exclusive mode nowait;

-- The trigger runs after the project row is locked. A volatile function uses a
-- fresh READ COMMITTED snapshot, including earlier statements in the same RPC.
create function public.derive_project_status() returns trigger
language plpgsql security definer set search_path = pg_catalog as $$
begin
  if new.status = 'archived' then return new; end if;
  with eligible as not materialized (
    select t.status from public.kanban_boards b join public.kanban_tasks t on t.board_id = b.id
    where b.project_id = new.id and not b.is_archived and not t.is_archived
  )
  select case when exists (select from eligible where status <> 'completed') then 'active'
              when exists (select from eligible) then 'completed'
              else 'active' end into new.status;
  return new;
end $$;

create trigger derive_project_status before insert or update of status on public.projects
for each row execute function public.derive_project_status();

-- Transition relations handle a whole statement, including both sides of moves.
-- Lock boards before resolving their project (a board can be reparented), then
-- lock affected projects in UUID order. A bounded wait breaks lock inversions
-- with an existing RPC that already holds a row. Retry the whole transaction.
create function public.refresh_task_project_status() returns trigger
language plpgsql security definer set search_path = pg_catalog set lock_timeout = '250ms' as $$
declare
  boards uuid[];
  projects_changed uuid[];
begin
  if tg_table_name = 'kanban_tasks' then
    if tg_op = 'INSERT' then
      select array_agg(distinct board_id) into boards from new_rows where not is_archived;
    elsif tg_op = 'DELETE' then
      select array_agg(distinct board_id) into boards from old_rows where not is_archived;
    else
      with changed as (
        select o.board_id as before_board, n.board_id as after_board
        from old_rows o full join new_rows n using (id)
        where (o.board_id, o.is_archived, o.status = 'completed') is distinct from
              (n.board_id, n.is_archived, n.status = 'completed')
          and (not o.is_archived or not n.is_archived)
      )
      select array(select before_board from changed union select after_board from changed)
        into boards;
    end if;
    if coalesce(cardinality(boards), 0) = 0 then return null; end if;
    select array_agg(distinct project_id) into projects_changed from (
      select b.project_id from public.kanban_boards b where b.id = any(boards)
      order by b.id for share
    ) locked;
  elsif tg_op = 'DELETE' then
    select array_agg(distinct project_id) into projects_changed from old_rows where not is_archived;
  elsif tg_op = 'INSERT' then
    select array_agg(distinct project_id) into projects_changed from new_rows where not is_archived;
  else
    with changed as (
      select o.project_id as before_project, n.project_id as after_project
      from old_rows o full join new_rows n using (id)
      where (o.project_id, o.is_archived) is distinct from (n.project_id, n.is_archived)
    )
    select array(select before_project from changed union select after_project from changed)
      into projects_changed;
  end if;
  if coalesce(cardinality(projects_changed), 0) = 0 then return null; end if;
  perform p.id from public.projects p where p.id = any(projects_changed)
    order by p.id for no key update;
  -- Also advance the row version if the result is the same. This prevents write
  -- skew for REPEATABLE READ writers, including a concurrent archive restore.
  update public.projects p set status = p.status where p.id = any(projects_changed);
  return null;
exception when lock_not_available then
  raise exception 'Concurrent project change; retry the transaction' using errcode = '40001';
end $$;

revoke all on function public.derive_project_status(), public.refresh_task_project_status()
  from public, anon, authenticated;

do $$
declare relation_name text;
begin
  foreach relation_name in array array['kanban_tasks', 'kanban_boards'] loop
    execute format('create trigger derive_status_insert after insert on public.%I
      referencing new table as new_rows for each statement execute function public.refresh_task_project_status()', relation_name);
    execute format('create trigger derive_status_update after update on public.%I
      referencing old table as old_rows new table as new_rows for each statement execute function public.refresh_task_project_status()', relation_name);
    execute format('create trigger derive_status_delete after delete on public.%I
      referencing old table as old_rows for each statement execute function public.refresh_task_project_status()', relation_name);
  end loop;
end $$;

-- Reconcile existing rows using the same rule, including formerly manual completions.
update public.projects set status = status where status <> 'archived';
commit;
