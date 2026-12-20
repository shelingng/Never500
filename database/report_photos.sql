-- SCRUM-57: private report photos with safe retries.
-- Run in Supabase > SQL Editor AFTER report_review.sql and report_submit.sql.
-- Safe to run again. Needs the existing public.is_admin() function.
--
-- Rules:
--   * Bucket "report-attachments" is private: JPG/PNG only, 5 MB each.
--   * A student uploads only into <their id>/<their own report id>/...
--   * At most 3 photos per report, checked by the server.
--   * The student who sent the report and admins can open the photos.
--     Nobody else can, and nobody can replace or delete them (evidence).
--   * A retry after a failed upload reuses the same report (client_request_id),
--     so it never makes a duplicate report.

begin;

-- 1. Retry without a duplicate report -------------------------------------
alter table public.reports add column if not exists client_request_id uuid;
create unique index if not exists reports_user_request_key
  on public.reports (user_id, client_request_id)
  where client_request_id is not null;

-- 2. Attachment records -------------------------------------------------------
alter table public.report_attachments add column if not exists file_name text;
alter table public.report_attachments add column if not exists mime_type text;
alter table public.report_attachments add column if not exists file_size_bytes bigint;
create unique index if not exists report_attachments_path_key
  on public.report_attachments (report_id, storage_path);

create or replace function public.report_attachment_before_insert()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  new.mime_type := lower(btrim(coalesce(new.mime_type, '')));
  if new.mime_type not in ('image/jpeg', 'image/png') then
    raise exception 'REPORT_PHOTO_TYPE' using errcode = '22023';
  end if;
  if new.file_size_bytes is null or new.file_size_bytes <= 0
     or new.file_size_bytes > 5242880 then
    raise exception 'REPORT_PHOTO_TOO_LARGE' using errcode = '22023';
  end if;
  -- Lock the report so two uploads at once cannot both be the 3rd photo.
  perform 1 from public.reports where id = new.report_id for update;
  if (select count(*) from public.report_attachments
       where report_id = new.report_id) >= 3 then
    raise exception 'REPORT_PHOTO_LIMIT' using errcode = '22023';
  end if;
  return new;
end;
$$;
revoke all on function public.report_attachment_before_insert() from public, anon, authenticated;

drop trigger if exists report_attachment_before_insert on public.report_attachments;
create trigger report_attachment_before_insert before insert on public.report_attachments
  for each row execute function public.report_attachment_before_insert();

-- 3. Private bucket -----------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('report-attachments', 'report-attachments', false, 5242880,
        array['image/jpeg', 'image/png'])
on conflict (id) do update set public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- True when the file sits in <auth user>/<that user's report>/...
create or replace function public.owns_report_photo_path(p_name text)
returns boolean language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null
     and split_part(p_name, '/', 1) = auth.uid()::text
     and exists (
       select 1 from public.reports r
        where r.id::text = split_part(p_name, '/', 2)
          and r.user_id = auth.uid())
$$;
revoke all on function public.owns_report_photo_path(text) from public, anon;
grant execute on function public.owns_report_photo_path(text) to authenticated;

-- Permissive (allow) + restrictive (nothing wider gets past), as in
-- refund_proof.sql. Other buckets are not affected.
drop policy if exists report_photo_owner_add on storage.objects;
create policy report_photo_owner_add on storage.objects for insert to authenticated
  with check (bucket_id = 'report-attachments' and public.owns_report_photo_path(name));

drop policy if exists report_photo_owner_read on storage.objects;
create policy report_photo_owner_read on storage.objects for select to authenticated
  using (bucket_id = 'report-attachments' and public.owns_report_photo_path(name));
-- Admin read: report_photo_admin_read in report_review.sql.

drop policy if exists report_photo_read_limit on storage.objects;
create policy report_photo_read_limit on storage.objects as restrictive
  for select to authenticated
  using (bucket_id <> 'report-attachments'
    or public.is_admin() or public.owns_report_photo_path(name));

drop policy if exists report_photo_add_limit on storage.objects;
create policy report_photo_add_limit on storage.objects as restrictive
  for insert to authenticated
  with check (bucket_id <> 'report-attachments' or public.owns_report_photo_path(name));

drop policy if exists report_photo_no_change on storage.objects;
create policy report_photo_no_change on storage.objects as restrictive
  for update to authenticated
  using (bucket_id <> 'report-attachments') with check (bucket_id <> 'report-attachments');

drop policy if exists report_photo_no_delete on storage.objects;
create policy report_photo_no_delete on storage.objects as restrictive
  for delete to authenticated using (bucket_id <> 'report-attachments');

drop policy if exists report_photo_no_anon on storage.objects;
create policy report_photo_no_anon on storage.objects as restrictive
  for all to anon
  using (bucket_id <> 'report-attachments') with check (bucket_id <> 'report-attachments');

commit;
