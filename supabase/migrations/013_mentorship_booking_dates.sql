begin;

-- Show every available slot generated within the existing four-week schedule.
create or replace function public.available_mentor_slots(p_mentor uuid)
returns table(id uuid, starts_at timestamptz, ends_at timestamptz)
language plpgsql volatile security definer set search_path = '' as $$
begin
 if not public.is_student_account() or not public.is_approved_tutor(p_mentor) then return; end if;
 perform public.generate_weekly_mentor_slots(p_mentor);
 return query
 select s.id,s.starts_at,s.ends_at
   from public.mentor_slots s join public.tutor_profiles t on t.user_id=s.mentor_id
   where s.mentor_id=p_mentor and s.starts_at>now()
   and (jsonb_array_length(t.weekly_availability)=0 or exists(
     select 1 from jsonb_array_elements(t.weekly_availability) w
     where (w->>'day')::integer = extract(isodow from s.starts_at at time zone 'UTC' + make_interval(mins=>t.utc_offset_minutes))::integer
       and (s.starts_at at time zone 'UTC' + make_interval(mins=>t.utc_offset_minutes))::time >= make_time((w->>'start')::integer/60,(w->>'start')::integer%60,0)
       and mod(
         extract(epoch from ((s.starts_at at time zone 'UTC' + make_interval(mins=>t.utc_offset_minutes))::time
           - make_time((w->>'start')::integer/60,(w->>'start')::integer%60,0)))::integer,
         3600
       ) = 0
       and s.ends_at = least(s.starts_at + interval '1 hour', ((s.starts_at at time zone 'UTC' + make_interval(mins=>t.utc_offset_minutes))::date::timestamp + make_interval(mins=>(w->>'end')::integer-t.utc_offset_minutes)) at time zone 'UTC')))
   and not exists (
     select 1 from public.mentorship_requests booking
     join public.mentor_slots occupied on occupied.id = booking.slot_id
     where occupied.mentor_id = p_mentor and occupied.id <> s.id
       and occupied.starts_at < s.ends_at and occupied.ends_at > s.starts_at
       and booking.status in ('accepted','completed')
   )
   and not exists(select 1 from public.mentorship_requests r where r.slot_id=s.id
     and (r.status in ('accepted','completed') or (r.learner_id=auth.uid() and r.status='pending')))
   order by s.starts_at, s.ends_at, s.id;
end;
$$;

commit;
