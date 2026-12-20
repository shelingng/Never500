// SCRUM-56: runs report_review.sql + report_submit.sql in an in-memory
// PostgreSQL (PGlite). No real project is used.
//   cd database/tests && npm install && npm run test:report-submit
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { after, before, beforeEach, test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';

const A = '00000000-0000-0000-0000-000000000001';
const B = '00000000-0000-0000-0000-000000000002';
const ADMIN = '00000000-0000-0000-0000-000000000009';
const BOOK_A = '30000000-0000-0000-0000-00000000000a';
const BOOK_B = '30000000-0000-0000-0000-00000000000b';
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
    alter table public.bookings enable row level security;
    create policy own on public.bookings for select to authenticated using (user_id = auth.uid());
    create table public.reports(
      id uuid primary key default gen_random_uuid(), user_id uuid references public.profiles,
      report_reference text not null, category text, related_booking_id uuid,
      is_refund_request boolean default false,
      subject text, description text, status text default 'submitted',
      created_at timestamptz default now());
    create table public.report_attachments(
      id uuid primary key default gen_random_uuid(), report_id uuid references public.reports,
      storage_path text);
    create table storage.objects(id int primary key, bucket_id text, name text);
    alter table public.reports enable row level security;
    -- An older wide rule, like the live project's: the new file must still block.
    create policy old_open on public.reports for all to authenticated using (true) with check (true);
    grant usage on schema public, auth, storage to anon, authenticated;
    grant all on all tables in schema public, storage to anon, authenticated;
    insert into public.profiles values ('${A}','student'), ('${B}','student'), ('${ADMIN}','admin');
    insert into public.bookings values ('${BOOK_A}', '${A}'), ('${BOOK_B}', '${B}');
  `);
  await db.exec(await read('report_review.sql'));
  const submit = await read('report_submit.sql');
  await db.exec(submit);
  await db.exec(submit); // safe to run again
});
after(() => db.close());
beforeEach(() => db.exec('reset role; delete from public.report_attachments; delete from public.reports;'));

async function as(user, query, params = []) {
  await db.exec(`set role ${user ? 'authenticated' : 'anon'}`);
  await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [user ?? '']);
  try {
    return (await db.query(query, params)).rows;
  } finally {
    await db.exec('reset role');
  }
}
const send = (user, r = {}) => as(user,
  `insert into public.reports(user_id, report_reference, category, related_booking_id, subject, description)
   values ($1, $2, $3, $4, $5, $6) returning id, report_reference, subject, description, status`,
  [r.owner ?? user, r.ref ?? 'REP-FROMAPP', r.category ?? 'facility_problem', r.booking ?? null,
    r.subject ?? '  Broken net  ', r.description ?? 'The net on court 1 is torn.']);

test('a valid report is saved as Submitted with a server reference', async () => {
  const [row] = await send(A, { booking: BOOK_A });
  assert.match(row.report_reference, /^REP-[0-9A-F]{8}$/);
  assert.notEqual(row.report_reference, 'REP-FROMAPP');
  assert.equal(row.subject, 'Broken net');
  assert.equal(row.status, 'submitted');
});

test('references are unique', async () => {
  const refs = new Set();
  for (let i = 0; i < 25; i++) refs.add((await send(A))[0].report_reference);
  assert.equal(refs.size, 25);
});

test('a student cannot link another student\'s booking', async () => {
  await assert.rejects(send(A, { booking: BOOK_B }), /REPORT_BOOKING_NOT_OWNED/);
  await assert.rejects(send(A, { booking: '30000000-0000-0000-0000-0000000000ff' }), /REPORT_BOOKING_NOT_OWNED/);
  assert.equal((await db.query('select count(*)::int n from public.reports')).rows[0].n, 0);
});

test('the server checks category, title and description', async () => {
  await assert.rejects(send(A, { category: 'refund_now' }), /REPORT_CATEGORY_INVALID/);
  await assert.rejects(send(A, { subject: ' a ' }), /REPORT_TITLE_INVALID/);
  await assert.rejects(send(A, { subject: 'x'.repeat(121) }), /REPORT_TITLE_INVALID/);
  await assert.rejects(send(A, { description: 'short' }), /REPORT_DESCRIPTION_INVALID/);
  await assert.rejects(send(A, { description: 'x'.repeat(2001) }), /REPORT_DESCRIPTION_INVALID/);
});

test('the report stays saved and the admin sees it; other students do not', async () => {
  await send(A);
  assert.equal((await as(A, 'select id from public.reports')).length, 1);
  assert.equal((await as(ADMIN, 'select id from public.reports')).length, 1);
  assert.equal((await as(B, 'select id from public.reports')).length, 0);
});

test('a student still cannot send a report as someone else, or pre-reviewed', async () => {
  await assert.rejects(send(B, { owner: A }), /row-level security/);
  await assert.rejects(as(A, `insert into public.reports(user_id, report_reference, category, subject, description, status)
    values ($1, 'x', 'other', 'Title', 'Long enough text', 'resolved')`, [A]), /row-level security/);
});
