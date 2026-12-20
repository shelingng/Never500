// SCRUM-36: runs profile_self_update.sql in an in-memory PostgreSQL (PGlite).
// No real project is used.
//   cd database/tests && npm install && node --test profile_self_update.test.mjs
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { after, before, beforeEach, test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';

const A = '00000000-0000-0000-0000-000000000001';
const B = '00000000-0000-0000-0000-000000000002';
const ADMIN = '00000000-0000-0000-0000-000000000009';
const sql = await readFile(new URL('../profile_self_update.sql', import.meta.url), 'utf8');
let db;

before(async () => {
  db = new PGlite();
  await db.exec(`
    create role anon; create role authenticated;
    create schema auth;
    create function auth.uid() returns uuid language sql stable as
      $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    create table public.profiles(id uuid primary key, role text, student_category text,
      full_name text, phone_number text, matric_number text);
    create function public.is_admin() returns boolean language sql stable security definer as
      $$ select exists(select 1 from public.profiles where id = auth.uid() and role = 'admin') $$;
    alter table public.profiles enable row level security;
    -- Too open on purpose, like an unknown older setup.
    create policy old_open on public.profiles for all to authenticated using (true) with check (true);
    grant usage on schema public, auth to anon, authenticated;
    grant all on all tables in schema public to anon, authenticated;
  `);
  await db.exec(sql);
  await db.exec(sql); // safe to run again
});
after(() => db.close());

beforeEach(() => db.exec(`reset role; delete from public.profiles;
  insert into public.profiles values
    ('${A}', 'student', 'non_krp', 'Ali', '0123456789', 'A24CS0001'),
    ('${B}', 'student', 'krp', 'Bee', '0129876543', 'A24CS0002'),
    ('${ADMIN}', 'admin', null, 'Admin', '-', 'STAFF/01');`));

async function as(user, query, params = []) {
  await db.exec(`set role ${user ? 'authenticated' : 'anon'}`);
  await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [user ?? '']);
  try {
    return (await db.query(query, params)).rows;
  } finally {
    await db.exec('reset role');
  }
}
const profile = async (id) =>
  (await db.query('select * from public.profiles where id = $1', [id])).rows[0];

test('a student saves their own name, contact and matric', async () => {
  const rows = await as(A, `update public.profiles
    set full_name = ' Ali Bin Abu ', phone_number = '+60 12-345 6789', matric_number = 'a24cs0009'
    where id = $1 returning full_name, phone_number, matric_number`, [A]);
  assert.deepEqual(rows, [{ full_name: 'Ali Bin Abu', phone_number: '+60 12-345 6789', matric_number: 'A24CS0009' }]);
});

test('a student cannot make themselves admin or change their category', async () => {
  await assert.rejects(as(A, `update public.profiles set role = 'admin' where id = $1`, [A]), /permission denied/);
  await assert.rejects(as(A, `update public.profiles set student_category = 'krp' where id = $1`, [A]), /permission denied/);
  assert.equal((await profile(A)).role, 'student');
  assert.equal((await profile(A)).student_category, 'non_krp');
});

test('a student cannot change another student\'s profile', async () => {
  const rows = await as(A, `update public.profiles set full_name = 'Hacked' where id = $1 returning id`, [B]);
  assert.equal(rows.length, 0);
  assert.equal((await profile(B)).full_name, 'Bee');
  await assert.rejects(as(null, `update public.profiles set full_name = 'x'`), /permission denied/);
});

test('the server checks student values (letters in contact refused)', async () => {
  const set = (column, value) =>
    as(A, `update public.profiles set ${column} = $2 where id = $1`, [A, value]);
  await assert.rejects(set('phone_number', '01234abcde'), /PROFILE_CONTACT_INVALID/);
  await assert.rejects(set('phone_number', '12345'), /PROFILE_CONTACT_INVALID/);
  await assert.rejects(set('full_name', ' x '), /PROFILE_NAME_INVALID/);
  await assert.rejects(set('matric_number', 'A24/CS'), /PROFILE_MATRIC_INVALID/);
  await set('matric_number', ''); // optional
  assert.equal((await profile(A)).matric_number, null);
});

test('an admin keeps their staff format', async () => {
  await as(ADMIN, `update public.profiles set full_name = 'Admin Two' where id = $1`, [ADMIN]);
  assert.equal((await profile(ADMIN)).matric_number, 'STAFF/01');
});
