alter table public.mentor_reviews
  drop constraint mentor_reviews_pkey,
  alter column request_id drop not null,
  add column id uuid not null default gen_random_uuid() primary key,
  add column materials_payment_id uuid unique
    references public.mentor_payments(id) on delete cascade,
  add constraint mentor_reviews_request_key unique (request_id),
  add constraint mentor_reviews_one_source
    check (num_nonnulls(request_id, materials_payment_id) = 1);

create unique index mentor_reviews_one_materials_review
  on public.mentor_reviews (mentor_id, learner_id)
  where materials_payment_id is not null;

create or replace function public.mentor_payment_access(p_mentor uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.is_student_account() then raise exception 'Student account required.'; end if;
  return jsonb_build_object(
    'materials', public.has_mentor_library_access(p_mentor, auth.uid()),
    'credits', (select count(*) from public.mentor_payments p
      where p.mentor_id = p_mentor and p.learner_id = auth.uid()
        and p.status = 'paid' and p.purchase_kind = 'legacy'
        and not exists (select 1 from public.mentorship_requests r
          where r.payment_order_id = p.id and r.status in ('pending','accepted','completed'))),
    'purchased_materials', exists (
      select 1 from public.mentor_payments p
      where p.mentor_id = p_mentor and p.learner_id = auth.uid()
        and p.status = 'paid' and p.purchase_kind in ('materials', 'legacy')),
    'reviewed_materials', exists (
      select 1 from public.mentor_reviews r
      where r.mentor_id = p_mentor and r.learner_id = auth.uid()
        and r.materials_payment_id is not null)
  );
end;
$$;

create function public.review_mentor_materials(p_mentor uuid, p_rating integer, p_review text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare payment_id uuid;
begin
  if not public.is_student_account() then raise exception 'Student account required.'; end if;
  select p.id into payment_id
  from public.mentor_payments p
  where p.mentor_id = p_mentor and p.learner_id = auth.uid()
    and p.status = 'paid' and p.purchase_kind in ('materials', 'legacy')
  order by p.paid_at desc nulls last, p.created_at desc, p.id
  limit 1 for update;
  if not found then
    raise exception 'Buy this mentor’s learning materials before leaving a review.';
  end if;

  insert into public.mentor_reviews(materials_payment_id, mentor_id, learner_id, rating, review)
  values(payment_id, p_mentor, auth.uid(), p_rating, trim(p_review))
  on conflict (mentor_id, learner_id) where materials_payment_id is not null
  do nothing;
end;
$$;

revoke execute on function public.review_mentor(uuid, integer, text) from authenticated;
revoke all on function public.review_mentor_materials(uuid, integer, text) from public;
grant execute on function public.review_mentor_materials(uuid, integer, text) to authenticated;
