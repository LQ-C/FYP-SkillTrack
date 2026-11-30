begin;

create table public.mentor_meet_settings (
  mentor_id uuid primary key references public.tutor_profiles(user_id) on delete cascade,
  meet_url text not null check (
    meet_url ~ '^https://meet[.]google[.]com/[a-z]{3}-[a-z]{4}-[a-z]{3}$'
  )
);
alter table public.mentor_meet_settings enable row level security;
revoke all on public.mentor_meet_settings from public, anon, authenticated;

create function public.my_mentor_meet_link()
returns text language sql stable security definer set search_path = '' as $$
  select meet_url from public.mentor_meet_settings where mentor_id = auth.uid();
$$;

create function public.publish_mentor_schedule_with_meet(
  p_headline text, p_expertise text, p_experience text, p_credential_url text,
  p_preferences text, p_availability jsonb, p_session_minutes integer,
  p_utc_offset integer, p_meet_url text
) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform public.publish_mentor_schedule(
    p_headline, p_expertise, p_experience, p_credential_url, p_preferences,
    p_availability, p_session_minutes, p_utc_offset
  );
  if p_meet_url is null or p_meet_url = '' then
    delete from public.mentor_meet_settings where mentor_id = auth.uid();
  else
    insert into public.mentor_meet_settings (mentor_id, meet_url)
    values (auth.uid(), p_meet_url)
    on conflict (mentor_id) do update set meet_url = excluded.meet_url;
  end if;
end;
$$;

create function public.my_paid_mentorship_meetings(p_request uuid default null)
returns table (
  request_id uuid, mentor_name text, starts_at timestamptz, meet_url text
)
language sql stable security definer set search_path = '' as $$
  select r.id, m.full_name, s.starts_at,
         case when p_request is not null then settings.meet_url end
  from public.mentorship_requests r
  join public.mentor_slots s on s.id = r.slot_id and s.mentor_id = r.mentor_id
  join public.mentor_payments p on p.id = r.payment_order_id
    and p.mentor_id = r.mentor_id and p.learner_id = r.learner_id
    and (p.purchase_kind = 'legacy'
         or (p.purchase_kind = 'session' and p.session_slot_id = s.id))
  join public.mentor_meet_settings settings on settings.mentor_id = r.mentor_id
  join public.profiles m on m.id = r.mentor_id
  where r.learner_id = auth.uid() and r.status = 'accepted' and p.status = 'paid'
    and (p_request is null or r.id = p_request)
  order by s.starts_at;
$$;

revoke all on function public.my_mentor_meet_link() from public, anon;
revoke all on function public.publish_mentor_schedule_with_meet(
  text, text, text, text, text, jsonb, integer, integer, text
) from public, anon;
revoke all on function public.my_paid_mentorship_meetings(uuid) from public, anon;
grant execute on function public.my_mentor_meet_link() to authenticated;
grant execute on function public.publish_mentor_schedule_with_meet(
  text, text, text, text, text, jsonb, integer, integer, text
) to authenticated;
grant execute on function public.my_paid_mentorship_meetings(uuid) to authenticated;

commit;
