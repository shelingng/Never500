-- SCRUM-75: admin report review (read reports and photos, save response).
-- Run in Supabase > SQL Editor BEFORE using the new admin Reports screen.
-- Safe to run again. Needs the existing public.is_admin() function.
--
-- Status flow: submitted -> under_review -> resolved | rejected (final).
-- Only review_report() can change a report. It takes the reviewer and the time
-- from the server, never from the app. It does not touch bookings, payments or
-- refunds: resolving a report never moves money.

begin;

alter table public.reports add column if not exists admin_response text;
alter table public.reports add column if not exists reviewed_by uuid;
alter table public.reports add column if not exists reviewed_at timestamptz;

-- ---------------------------------------------------------------------------
-- 1. Who can read and write
-- ---------------------------------------------------------------------------
-- Permissive policies are combined with OR, so an older, wider policy could
-- still let too much through. Each rule is therefore added twice: permissive
-- (allows it) and restrictive (nothing wider gets past it).
alter table public.reports enable row level security;
alter table public.report_attachments enable row level security;

revoke all on public.reports, public.report_attachments from anon;
revoke update, delete, truncate on public.reports, public.report_attachments
  from authenticated;
grant select, insert on public.reports, public.report_attachments to authenticated;

drop policy if exists report_read on public.reports;
drop policy if exists report_read_limit on public.reports;
create policy report_read on public.reports for select to authenticated
  using (user_id = auth.uid() or public.is_admin());
create policy report_read_limit on public.reports as restrictive for select
  to authenticated using (user_id = auth.uid() or public.is_admin());

-- A student cannot create a report that already looks reviewed.
drop policy if exists report_create on public.reports;
drop policy if exists report_create_limit on public.reports;
create policy report_create on public.reports for insert to authenticated
  with check (user_id = auth.uid() and status = 'submitted'
    and admin_response is null and reviewed_by is null and reviewed_at is null);
create policy report_create_limit on public.reports as restrictive for insert
  to authenticated
  with check (user_id = auth.uid() and status = 'submitted'
    and admin_response is null and reviewed_by is null and reviewed_at is null);

-- The subquery is filtered by the report policies above, so an attachment is
-- visible exactly when its report is.
drop policy if exists report_photo_read on public.report_attachments;
drop policy if exists report_photo_read_limit on public.report_attachments;
create policy report_photo_read on public.report_attachments for select
  to authenticated
  using (exists (select 1 from public.reports r where r.id = report_id));
create policy report_photo_read_limit on public.report_attachments
  as restrictive for select to authenticated
  using (exists (select 1 from public.reports r where r.id = report_id));

-- Photos can only be added to your own report, under its own folder.
drop policy if exists report_photo_create on public.report_attachments;
drop policy if exists report_photo_create_limit on public.report_attachments;
create policy report_photo_create on public.report_attachments for insert
  to authenticated
  with check (
    exists (select 1 from public.reports r
            where r.id = report_id and r.user_id = auth.uid())
    and starts_with(storage_path, auth.uid()::text || '/' || report_id::text || '/'));
create policy report_photo_create_limit on public.report_attachments
  as restrictive for insert to authenticated
  with check (
    exists (select 1 from public.reports r
            where r.id = report_id and r.user_id = auth.uid())
    and starts_with(storage_path, auth.uid()::text || '/' || report_id::text || '/'));

-- Admins need read access to the files to create short-lived signed links.
-- Student upload rules and bucket privacy belong to SCRUM-57.
drop policy if exists report_photo_admin_read on storage.objects;
create policy report_photo_admin_read on storage.objects for select
  to authenticated
  using (bucket_id = 'report-attachments' and public.is_admin());

-- ---------------------------------------------------------------------------
-- 2. Save a review
-- ---------------------------------------------------------------------------
-- p_seen_reviewed_at is the reviewed_at the admin was looking at (null if never
-- reviewed). If another admin saved in between, nothing is overwritten.
create or replace function public.review_report(
  p_report_id uuid,
  p_new_status text,
  p_response text,
  p_seen_reviewed_at timestamptz default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_report public.reports%rowtype;
  v_from text;
  v_response text := nullif(btrim(coalesce(p_response, '')), '');
begin
  if auth.uid() is null or public.is_admin() is not true then
    raise exception 'REPORT_ACCESS_DENIED' using errcode = '42501';
  end if;

  select * into v_report from public.reports where id = p_report_id for update;
  if not found then
    raise exception 'REPORT_NOT_FOUND' using errcode = 'P0002';
  end if;
  if v_report.reviewed_at is distinct from p_seen_reviewed_at then
    raise exception 'REPORT_CHANGED' using errcode = 'P0001';
  end if;

  v_from := replace(lower(btrim(coalesce(v_report.status, 'submitted'))), ' ', '_');
  -- under_review -> under_review saves a progress message.
  if p_new_status is null or not (
    (v_from = 'submitted' and p_new_status = 'under_review')
    or (v_from = 'under_review'
        and p_new_status in ('under_review', 'resolved', 'rejected'))
  ) then
    raise exception 'REPORT_INVALID_TRANSITION' using errcode = 'P0001';
  end if;
  if p_new_status in ('resolved', 'rejected') and v_response is null then
    raise exception 'REPORT_RESPONSE_REQUIRED' using errcode = 'P0001';
  end if;
  if length(v_response) > 2000 then
    raise exception 'REPORT_RESPONSE_TOO_LONG' using errcode = 'P0001';
  end if;

  update public.reports
     set status = p_new_status,
         admin_response = v_response,
         reviewed_by = auth.uid(),
         reviewed_at = clock_timestamp()
   where id = p_report_id
   returning * into v_report;

  return jsonb_build_object(
    'id', v_report.id, 'status', v_report.status,
    'admin_response', v_report.admin_response,
    'reviewed_by', v_report.reviewed_by, 'reviewed_at', v_report.reviewed_at);
end;
$$;

revoke all on function public.review_report(uuid, text, text, timestamptz)
  from public, anon;
grant execute on function public.review_report(uuid, text, text, timestamptz)
  to authenticated;

commit;
