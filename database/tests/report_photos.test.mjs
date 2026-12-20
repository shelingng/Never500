// SCRUM-57: runs report_review.sql + report_submit.sql + report_photos.sql in
// an in-memory PostgreSQL (PGlite). No real project is used.
//   cd database/tests && npm install && npm run test:report-photos
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { after, before, beforeEach, test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';

const A = '00000000-0000-0000-0000-000000000001';
const B = '00000000-0000-0000-0000-000000000002';
const ADMIN = '00000000-0000-0000-0000-000000000009';
const R = '20000000-0000-0000-0000-000000000001'; // A's report
const REQ = '40000000-0000-0000-0000-000000000001';
const MB = 1024 * 1024;
const read = (f) => readFile(new URL(`../${f}`, import.meta.url), 'utf8');
let db;

before(async () => {
  db = new PGlite();
  await db.exec(`
    create role anon; create role authenticated;
    create schema auth; create schema storage;
    create function auth.uid() returns uuid language sql stable as
      $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    create table public.profiles(id uuid primary key, role text);
    create function public.is_admin() returns boolean language sql stable security definer as
      $$ select exists(select 1 from public.profiles where id = auth.uid() and role = 'admin') $$;
    create table public.bookings(id uuid primary key, user_id uuid);
    create table public.reports(
      id uuid primary key default gen_random_uuid(), user_id uuid references public.profiles,
      report_reference text, category text, related_booking_id uuid,
      subject text, description text, status text default 'submitted',
      created_at timestamptz default now());
    create table public.report_attachments(
      id uuid primary key default gen_random_uuid(), report_id uuid references public.reports,
      storage_path text, created_at timestamptz default now());
    create table storage.buckets(id text primary key, name text, public boolean,
      file_size_limit bigint, allowed_mime_types text[]);
    create table storage.objects(id serial primary key, bucket_id text, name text);
    alter table storage.objects enable row level security;
    alter table public.reports enable row level security;
    -- Too open on purpose, like an unknown older setup.
    insert into storage.buckets values ('report-attachments', 'report-attachments', true, null, null);
    create policy old_open_files on storage.objects for all to authenticated using (true) with check (true);
    grant usage on schema public, auth, storage to anon, authenticated;
    grant all on all tables in schema public, storage to anon, authenticated;
    grant all on all sequences in schema storage to anon, authenticated;
    insert into public.profiles values ('${A}','student'), ('${B}','student'), ('${ADMIN}','admin');
  `);
  for (const f of ['report_review.sql', 'report_submit.sql']) await db.exec(await read(f));
  const photos = await read('report_photos.sql');
  await db.exec(photos);
  await db.exec(photos); // safe to run again
});
after(() => db.close());

beforeEach(async () => {
  await db.exec(`reset role; delete from storage.objects;
    delete from public.report_attachments; delete from public.reports;
    insert into public.reports(id, user_id, category, subject, description)
      values ('${R}', '${A}', 'other', 'Broken net', 'The net on court 1 is torn.');`);
});

async function as(user, query, params = []) {
  await db.exec(`set role ${user ? 'authenticated' : 'anon'}`);
  await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [user ?? '']);
  try {
    return (await db.query(query, params)).rows;
  } finally {
    await db.exec('reset role');
  }
}
const upload = (user, name, bucket = 'report-attachments') =>
  as(user, 'insert into storage.objects(bucket_id, name) values ($1, $2)', [bucket, name]);
const attach = (user, path, mime = 'image/jpeg', size = MB, report = R) => as(user,
  `insert into public.report_attachments(report_id, storage_path, file_name, mime_type, file_size_bytes)
   values ($1, $2, 'p', $3, $4)`, [report, path, mime, size]);

test('the bucket is private, JPG/PNG only, 5 MB', async () => {
  const [b] = (await db.query(`select * from storage.buckets where id = 'report-attachments'`)).rows;
  assert.equal(b.public, false);
  assert.equal(Number(b.file_size_limit), 5 * MB);
  assert.deepEqual(b.allowed_mime_types, ['image/jpeg', 'image/png']);
});

test('the owner uploads only into their own report folder', async () => {
  await upload(A, `${A}/${R}/0.jpg`);
  await assert.rejects(upload(B, `${B}/${R}/0.jpg`), /row-level security/); // not B's report
  await assert.rejects(upload(B, `${A}/${R}/0.jpg`), /row-level security/); // A's folder
  await assert.rejects(upload(A, `${A}/someone-else/0.jpg`), /row-level security/);
  await assert.rejects(upload(null, `${A}/${R}/0.jpg`), /row-level security/);
});

test('owner and admin can open the photo; other students and visitors cannot', async () => {
  await upload(A, `${A}/${R}/0.jpg`);
  assert.equal((await as(A, 'select id from storage.objects')).length, 1);
  assert.equal((await as(ADMIN, 'select id from storage.objects')).length, 1);
  assert.equal((await as(B, 'select id from storage.objects')).length, 0);
  assert.equal((await as(null, 'select id from storage.objects')).length, 0);
});

test('nobody can replace or delete a report photo', async () => {
  await upload(A, `${A}/${R}/0.jpg`);
  for (const user of [A, ADMIN]) {
    assert.equal((await as(user, `update storage.objects set name = 'x' returning id`)).length, 0);
    assert.equal((await as(user, 'delete from storage.objects returning id')).length, 0);
  }
});

test('the server enforces type, size and at most 3 photos', async () => {
  await assert.rejects(attach(A, `${A}/${R}/0.gif`, 'image/gif'), /REPORT_PHOTO_TYPE/);
  await assert.rejects(attach(A, `${A}/${R}/0.jpg`, 'image/jpeg', 5 * MB + 1), /REPORT_PHOTO_TOO_LARGE/);
  await assert.rejects(attach(A, `${A}/${R}/0.jpg`, 'image/jpeg', 0), /REPORT_PHOTO_TOO_LARGE/);
  for (let i = 0; i < 3; i++) await attach(A, `${A}/${R}/${i}.png`, 'image/png');
  await assert.rejects(attach(A, `${A}/${R}/3.png`, 'image/png'), /REPORT_PHOTO_LIMIT/);
});

test('the same photo record cannot be saved twice', async () => {
  await attach(A, `${A}/${R}/0.jpg`);
  await assert.rejects(attach(A, `${A}/${R}/0.jpg`), /duplicate key/);
});

test('a retry with the same request id cannot create a second report', async () => {
  const send = () => as(A, `insert into public.reports(user_id, client_request_id, category, subject, description)
    values ($1, $2, 'other', 'Broken net', 'The net on court 1 is torn.')`, [A, REQ]);
  await send();
  await assert.rejects(send(), /duplicate key/);
  // Another student may use the same random id without a clash.
  await as(B, `insert into public.reports(user_id, client_request_id, category, subject, description)
    values ($1, $2, 'other', 'Light out', 'The light above court 2 is off.')`, [B, REQ]);
});

test('other buckets are not affected', async () => {
  await upload(B, 'anything.jpg', 'other-bucket');
  assert.equal((await as(B, `select id from storage.objects where bucket_id = 'other-bucket'`)).length, 1);
});
