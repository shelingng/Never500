// SCRUM-32: runs refund_proof.sql in an in-memory PostgreSQL (PGlite).
// No real project is used.  cd database/tests && npm install && npm run test:refunds
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { after, before, test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';

const A = '00000000-0000-0000-0000-000000000001';
const B = '00000000-0000-0000-0000-000000000002';
const ADMIN = '00000000-0000-0000-0000-000000000009';
const sql = await readFile(new URL('../refund_proof.sql', import.meta.url), 'utf8');
let db;

before(async () => {
  db = new PGlite();
  // Deliberately too open, like an unknown older setup.
  await db.exec(`
    create role anon; create role authenticated;
    create schema auth; create schema storage;
    create function auth.uid() returns uuid language sql stable as
      $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    create table public.profiles(id uuid primary key, role text);
    create function public.is_admin() returns boolean language sql stable security definer as
      $$ select exists(select 1 from public.profiles where id = auth.uid() and role = 'admin') $$;
    revoke all on function public.is_admin() from public;
    grant execute on function public.is_admin() to authenticated;
    create table public.bookings(id int primary key, user_id uuid);
    create table public.refunds(id int primary key, booking_id int);
    create table storage.buckets(id text primary key, name text, public boolean,
      file_size_limit bigint, allowed_mime_types text[]);
    create table storage.objects(id serial primary key, bucket_id text, name text);
    alter table storage.objects enable row level security;
    create policy old_open on storage.objects for all to anon, authenticated using (true) with check (true);
    insert into storage.buckets values ('refund-proofs', 'refund-proofs', true, null, null);
    grant usage on schema public, auth, storage to anon, authenticated;
    grant select on public.bookings, public.refunds to authenticated;
    grant all on storage.objects to anon, authenticated;
    grant usage on all sequences in schema storage to anon, authenticated;
    insert into public.profiles values ('${A}','student'), ('${B}','student'), ('${ADMIN}','admin');
    insert into public.bookings values (1, '${A}');
    insert into public.refunds values (1, 1);
  `);
  await db.exec(sql);
  await db.exec(sql); // safe to run again
  await db.exec(`update public.refunds set proof_path = '1/proof.jpg';
    insert into storage.objects(bucket_id, name) values ('refund-proofs','1/proof.jpg'), ('other','x.jpg');`);
});
after(() => db.close());

async function as(user, query) {
  await db.exec(`set role ${user ? 'authenticated' : 'anon'}`);
  await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [user ?? '']);
  try {
    return await db.query(query);
  } finally {
    await db.exec('reset role');
  }
}
const proofs = `select * from storage.objects where bucket_id = 'refund-proofs'`;
const add = (bucket) =>
  `insert into storage.objects(bucket_id, name) values ('${bucket}', '1/new.jpg')`;

test('the bucket is private and only takes small photos', async () => {
  const [b] = (await db.query('select * from storage.buckets')).rows;
  assert.equal(b.public, false);
  assert.equal(Number(b.file_size_limit), 5 * 1024 * 1024);
  assert.deepEqual(b.allowed_mime_types, ['image/jpeg', 'image/png']);
});

test('only admins and the student who was refunded see the proof', async () => {
  for (const [user, n] of [[ADMIN, 1], [A, 1], [B, 0], [null, 0]]) {
    assert.equal((await as(user, proofs)).rows.length, n, `user ${user}`);
  }
});

test('only admins add a proof', async () => {
  for (const user of [A, null]) {
    await assert.rejects(as(user, add('refund-proofs')), /row-level security/);
  }
  await as(ADMIN, add('refund-proofs'));
});

test('nobody replaces or deletes a proof', async () => {
  const count = async () => (await db.query(proofs)).rows.filter((r) => r.name !== 'z').length;
  const before = await count();
  for (const user of [A, ADMIN, null]) {
    await as(user, `update storage.objects set name = 'z' where bucket_id = 'refund-proofs'`);
    await as(user, `delete from storage.objects where bucket_id = 'refund-proofs'`);
    assert.equal(await count(), before);
  }
});

test('other buckets work as before', async () => {
  for (const user of [A, null]) {
    assert.ok((await as(user, `select * from storage.objects where bucket_id = 'other'`)).rows.length);
    await as(user, add('other'));
  }
});
