// SCRUM-58: report_realtime.sql adds reports to the realtime publication once.
//   cd database/tests && npm install && npm run test:report-realtime
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';

const sql = await readFile(new URL('../report_realtime.sql', import.meta.url), 'utf8');
const count = async (db) => (await db.query(`select count(*)::int n from pg_publication_tables
  where pubname = 'supabase_realtime' and tablename = 'reports'`)).rows[0].n;

test('adds reports to the publication, and is safe to run again', async () => {
  const db = new PGlite();
  await db.exec(`create table public.reports(id uuid primary key);
    create publication supabase_realtime;`);
  await db.exec(sql);
  await db.exec(sql);
  assert.equal(await count(db), 1);
  await db.close();
});

test('does nothing where there is no realtime publication', async () => {
  const db = new PGlite();
  await db.exec('create table public.reports(id uuid primary key);');
  await db.exec(sql);
  assert.equal(await count(db), 0);
  await db.close();
});
