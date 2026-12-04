alter table public.mentor_payments add column materials_expertise text;

create function public.prepare_materials_checkout(
  p_mentor uuid,
  p_expertise text default null
) returns public.mentor_payments
language plpgsql security definer set search_path = ''
as $$
declare
  order_row public.mentor_payments;
  offerings text[];
  picked text;
begin
  order_row := public.prepare_mentor_checkout(p_mentor);
  if order_row.materials_expertise is not null then return order_row; end if;

  select array_agg(distinct btrim(entry)) into offerings
  from public.tutor_profiles as tutor
  cross join lateral regexp_split_to_table(tutor.expertise, E'[\r\n;]+') as parts(entry)
  where tutor.user_id = p_mentor
    and btrim(entry) ~* '^.{2,100}?[[:space:]]*[-–—:][[:space:]]*(beginner|intermediate|advanced)$';

  if p_expertise is not null then
    select entry into picked from unnest(offerings) as options(entry)
    where entry = p_expertise;
    if picked is null then
      raise exception 'This expertise area is no longer available. Reopen the mentor profile and try again.';
    end if;
  elsif cardinality(offerings) = 1 then
    picked := offerings[1];
  elsif cardinality(offerings) > 1 then
    raise exception 'Choose an expertise area before checkout.';
  end if;

  update public.mentor_payments set materials_expertise = picked
  where id = order_row.id and status = 'pending'
  returning * into order_row;
  if not found then raise exception 'This checkout is no longer pending.'; end if;
  return order_row;
end;
$$;

revoke all on function public.prepare_materials_checkout(uuid, text) from public;
grant execute on function public.prepare_materials_checkout(uuid, text) to authenticated;
