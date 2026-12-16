// SCRUM-75: runs report_review.sql in an in-memory PostgreSQL (PGlite).
// Nothing is installed or hosted, and no real project is used.
//   cd database/tests && npm install && npm run test:reports
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { after, before, beforeEach, test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';

const A = '00000000-0000-0000-0000-000000000001';
const B = '00000000-0000-0000-0000-000000000002';
const ADMIN = '00000000-0000-0000-0000-000000000009';
const R = '20000000-0000-0000-0000-000000000001';
const sql = await readFile(new URL('../report_review.sql', import.meta.url), 'utf8');
let db;

before(async () => {
  db = new PGlite();
  // Deliberately too open, like an unknown older setup: the file must close it.
  await db.exec(`
    create role anon; create role authenticated;
    create schema auth; create schema storage;
    create function auth.uid() returns uuid language sql stable as
      $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    create table public.profiles(id uuid primary key, role text);
    create function public.is_admin() returns boolean language sql stable security definer as
      $$ select exists(select 1 from public.profiles where id = auth.uid() and role = 'admin') $$;
    create table public.reports(
      id uuid primary key default gen_random_uuid(), user_id uuid references public.profiles,
      subject text, description text, status text default 'submitted',
      created_at timestamptz default now());
    create table public.report_attachments(
      id uuid primary key default gen_random_uuid(), report_id uuid references public.reports,
      storage_path text);
    create table storage.objects(id int primary key, bucket_id text, name text);
    alter table storage.objects enable row level security;
    alter table public.reports enable row level security;
    create policy old_open on public.reports for all to authenticated using (true) with check (true);
    grant usage on schema public, auth, storage to anon, authenticated;
    grant all on all tables in schema public, storage to anon, authenticated;
    insert into public.profiles values ('${A}','student'), ('${B}','student'), ('${ADMIN}','admin');
    insert into storage.objects values (1,'report-attachments','p.jpg'), (2,'other','x.jpg');
  `);
  await db.exec(sql);
  await db.exec(sql); // safe to run again
});
after(() => db.close());

beforeEach(async () => {
  await db.exec(`reset role; delete from public.report_attachments; delete from public.reports;
    insert into public.reports(id, user_id, subject) values ('${R}', '${A}', 'Broken net');
    insert into public.report_attachments(report_id, storage_path) values ('${R}', '${A}/${R}/1.jpg');`);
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
const review = async (user, status, response = null, seen = null, id = R) =>
  (await as(user, 'select public.review_report($1,$2,$3,$4::timestamptz) r',
    [id, status, response, seen]))[0].r;
const row = async () => (await db.query('select * from public.reports where id = $1', [R])).rows[0];

test('owner and admin read the report and photo; others read nothing', async () => {
  for (const [user, n] of [[A, 1], [ADMIN, 1], [B, 0]]) {
    assert.equal((await as(user, 'select * from public.reports')).length, n);
    assert.equal((await as(user, 'select * from public.report_attachments')).length, n);
  }
  await assert.rejects(as(null, 'select * from public.reports'), /permission denied/);
  await assert.rejects(as(null, 'select * from public.report_attachments'), /permission denied/);
});

test('admin reads only report photos from storage; students get none here', async () => {
  assert.deepEqual((await as(ADMIN, 'select id from storage.objects')).map((r) => r.id), [1]);
  assert.equal((await as(B, 'select id from storage.objects')).length, 0);
});

test('nobody can update a report directly, not even an admin', async () => {
  for (const user of [A, ADMIN]) {
    await assert.rejects(as(user, `update public.reports set status = 'resolved'`), /permission denied/);
  }
});

test('review saves server reviewer and time, and the student sees the response', async () => {
  const first = await review(ADMIN, 'under_review', ' Checking it ');
  assert.equal(first.reviewed_by, ADMIN);
  assert.ok(first.reviewed_at);
  await review(ADMIN, 'resolved', 'Net replaced', first.reviewed_at);
  const [seen] = await as(A, 'select status, admin_response from public.reports');
  assert.deepEqual(seen, { status: 'resolved', admin_response: 'Net replaced' });
});

test('students and signed-out users cannot review', async () => {
  await assert.rejects(review(A, 'under_review'), /REPORT_ACCESS_DENIED/);
  await assert.rejects(review(null, 'under_review'), /permission denied/);
  assert.equal((await row()).status, 'submitted');
});

test('invalid transitions are refused and final reports stay final', async () => {
  for (const s of ['submitted', 'banana', null]) {
    await assert.rejects(review(ADMIN, s, 'x'), /REPORT_INVALID_TRANSITION/);
  }
  let r = await review(ADMIN, 'under_review');
  await assert.rejects(review(ADMIN, 'submitted', 'x', r.reviewed_at), /REPORT_INVALID_TRANSITION/);
  r = await review(ADMIN, 'under_review', 'Ordered a part', r.reviewed_at);
  r = await review(ADMIN, 'rejected', 'Duplicate', r.reviewed_at);
  for (const s of ['under_review', 'resolved', 'rejected']) {
    await assert.rejects(review(ADMIN, s, 'x', r.reviewed_at), /REPORT_INVALID_TRANSITION/);
  }
});

test('a submitted report can be resolved or rejected directly', async () => {
  for (const s of ['resolved', 'rejected']) {
    await db.query(`update public.reports set status = 'submitted', reviewed_at = null`);
    await assert.rejects(review(ADMIN, s), /REPORT_RESPONSE_REQUIRED/);
    assert.equal((await review(ADMIN, s, 'Done')).status, s);
  }
});

test('closing needs a response, and length is limited', async () => {
  const r = await review(ADMIN, 'under_review');
  await assert.rejects(review(ADMIN, 'resolved', '   ', r.reviewed_at), /REPORT_RESPONSE_REQUIRED/);
  await assert.rejects(review(ADMIN, 'resolved', 'x'.repeat(2001), r.reviewed_at), /REPORT_RESPONSE_TOO_LONG/);
});

test('a stale screen cannot overwrite another admin', async () => {
  const r = await review(ADMIN, 'under_review', 'First');
  await assert.rejects(review(ADMIN, 'under_review', 'Stale', null), /REPORT_CHANGED/);
  assert.equal((await row()).admin_response, 'First');
  await assert.rejects(review(ADMIN, 'under_review', 'x', r.reviewed_at, B), /REPORT_NOT_FOUND/);
});

test('students create only their own unreviewed reports and photos', async () => {
  const add = (user, owner, extra = {}) => as(user,
    `insert into public.reports(user_id, subject, status, admin_response)
     values ($1, 's', $2, $3) returning id`,
    [owner, extra.status ?? 'submitted', extra.response ?? null]);
  const [{ id }] = await add(B, B);
  await assert.rejects(add(B, A), /row-level security/);
  await assert.rejects(add(B, B, { status: 'resolved' }), /row-level security/);
  await assert.rejects(add(B, B, { response: 'fake' }), /row-level security/);

  const photo = (report, path) => as(B,
    'insert into public.report_attachments(report_id, storage_path) values ($1, $2)', [report, path]);
  await photo(id, `${B}/${id}/1.jpg`);
  await assert.rejects(photo(R, `${B}/${R}/1.jpg`), /row-level security/);
  await assert.rejects(photo(id, `${A}/${R}/1.jpg`), /row-level security/);
  await assert.rejects(photo(id, 'https://evil.example/p.jpg'), /row-level security/);
});
