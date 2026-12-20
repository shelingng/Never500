-- SCRUM-56: save a student's problem report safely.
-- Run in Supabase > SQL Editor AFTER report_review.sql. Safe to run again.
--
-- What it adds:
--   1. The server makes the report reference (REP-XXXXXXXX), unique.
--   2. The server checks the content: category, title 3-120, description 10-2000.
--   3. A student can only link their OWN booking. This is a restrictive rule, so
--      an older, wider insert rule (e.g. report_create) cannot bypass it.
-- Existing reports are not changed.

begin;

alter table public.reports add column if not exists report_reference text;
alter table public.reports add column if not exists category text;
alter table public.reports add column if not exists related_booking_id uuid;

create or replace function public.report_before_insert()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_ref text;
begin
  new.subject := btrim(coalesce(new.subject, ''));
  new.description := btrim(coalesce(new.description, ''));
  new.category := lower(btrim(coalesce(new.category, 'other')));

  if new.category not in
     ('booking_issue', 'payment_issue', 'facility_problem', 'account_issue', 'other') then
    raise exception 'REPORT_CATEGORY_INVALID' using errcode = '22023';
  end if;
  if length(new.subject) < 3 or length(new.subject) > 120 then
    raise exception 'REPORT_TITLE_INVALID' using errcode = '22023';
  end if;
  if length(new.description) < 10 or length(new.description) > 2000 then
    raise exception 'REPORT_DESCRIPTION_INVALID' using errcode = '22023';
  end if;
  -- Checked here too, so the message is clear (the policy below also blocks it).
  if new.related_booking_id is not null and not exists (
       select 1 from public.bookings b
        where b.id = new.related_booking_id and b.user_id = new.user_id) then
    raise exception 'REPORT_BOOKING_NOT_OWNED' using errcode = '42501';
  end if;

  -- Never trust a reference from the app.
  loop
    v_ref := 'REP-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
    exit when not exists (select 1 from public.reports where report_reference = v_ref);
  end loop;
  new.report_reference := v_ref;
  return new;
end;
$$;
revoke all on function public.report_before_insert() from public, anon, authenticated;

drop trigger if exists report_before_insert on public.reports;
create trigger report_before_insert before insert on public.reports
  for each row execute function public.report_before_insert();

drop policy if exists report_booking_owner_limit on public.reports;
create policy report_booking_owner_limit on public.reports as restrictive
  for insert to authenticated
  with check (related_booking_id is null or exists (
    select 1 from public.bookings b
     where b.id = related_booking_id and b.user_id = auth.uid()));

create index if not exists reports_user_created_idx
  on public.reports (user_id, created_at desc);

commit;
