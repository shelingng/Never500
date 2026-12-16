-- SCRUM-32: private photo proof for refunds paid back by hand.
-- Run in Supabase > SQL Editor BEFORE using "Record refund" in the app.
-- Safe to run again. Needs the existing public.is_admin() function.
--
-- Admins add a photo. Admins and the student who owns the booking can see it.
-- The app has no way to replace or delete a photo, so it stays as evidence.

begin;

alter table public.refunds add column if not exists proof_path text;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('refund-proofs', 'refund-proofs', false, 5242880,
        array['image/jpeg', 'image/png'])
on conflict (id) do update set public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists refund_proof_add on storage.objects;
create policy refund_proof_add on storage.objects for insert to authenticated
  with check (bucket_id = 'refund-proofs' and public.is_admin());

drop policy if exists refund_proof_read on storage.objects;
create policy refund_proof_read on storage.objects for select to authenticated
  using (bucket_id = 'refund-proofs' and (
    public.is_admin()
    or exists (
      select 1 from public.refunds r
        join public.bookings b on b.id = r.booking_id
       where r.proof_path = objects.name and b.user_id = auth.uid())));

-- An older, wider storage policy must not open this bucket. Other buckets are
-- not affected.
drop policy if exists refund_proof_read_limit on storage.objects;
create policy refund_proof_read_limit on storage.objects as restrictive
  for select to authenticated
  using (bucket_id <> 'refund-proofs'
    or public.is_admin()
    or exists (
      select 1 from public.refunds r
        join public.bookings b on b.id = r.booking_id
       where r.proof_path = objects.name and b.user_id = auth.uid()));

drop policy if exists refund_proof_add_limit on storage.objects;
create policy refund_proof_add_limit on storage.objects as restrictive
  for insert to authenticated
  with check (bucket_id <> 'refund-proofs' or public.is_admin());

drop policy if exists refund_proof_no_change on storage.objects;
create policy refund_proof_no_change on storage.objects as restrictive
  for update to authenticated
  using (bucket_id <> 'refund-proofs') with check (bucket_id <> 'refund-proofs');

drop policy if exists refund_proof_no_delete on storage.objects;
create policy refund_proof_no_delete on storage.objects as restrictive
  for delete to authenticated using (bucket_id <> 'refund-proofs');

drop policy if exists refund_proof_no_anon on storage.objects;
create policy refund_proof_no_anon on storage.objects as restrictive
  for all to anon
  using (bucket_id <> 'refund-proofs') with check (bucket_id <> 'refund-proofs');

commit;
