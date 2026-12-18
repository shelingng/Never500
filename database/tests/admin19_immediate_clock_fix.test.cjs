const {PGlite}=require('@electric-sql/pglite');
const fs=require('node:fs');
const path=require('node:path');
const assert=require('node:assert/strict');
(async()=>{
 const db=new PGlite();
 const count=async(table,n)=>assert.equal((await db.query('select count(*)::int as n from '+table)).rows[0].n,n);
 await db.exec(`create role anon;create role authenticated;
 create schema admin19_private;
 create table public.admin19_jobs(alert int,device int,tries int default 0,due timestamptz default clock_timestamp(),primary key(alert,device));
 create table admin19_private.calls(id int generated always as identity);
 create function admin19_private.request_dispatch() returns bigint language plpgsql as $$begin
 insert into admin19_private.calls default values;return 1;end$$;`);
 await db.exec(`create function admin19_private.dispatch_new_jobs() returns trigger language plpgsql as $$begin
 if exists(select 1 from new_push_jobs where due<=now() and tries<5) then
 perform admin19_private.request_dispatch();end if;return null;end$$;
 create trigger admin19_immediate_dispatch after insert on public.admin19_jobs referencing new table as new_push_jobs for each statement execute function admin19_private.dispatch_new_jobs();`);
 await db.exec('begin;select pg_sleep(0.01);insert into public.admin19_jobs(alert,device) values(0,1);commit;');
 await count('admin19_private.calls',0);
 await db.exec('delete from public.admin19_jobs');
 await db.exec(fs.readFileSync(path.join(__dirname,'../admin19_immediate_clock_fix.sql'),'utf8'));
 await db.exec('begin;select pg_sleep(0.01);insert into public.admin19_jobs(alert,device) values (1,1),(1,2);commit;');
 await count('admin19_private.calls',1);
 await db.exec('insert into public.admin19_jobs(alert,device) values (1,1) on conflict do nothing');
 await count('admin19_private.calls',1);
 await db.exec("insert into public.admin19_jobs(alert,device,due) values (2,1,now()+interval '1 day')");
 await count('admin19_private.calls',1);
 await db.exec('begin;insert into public.admin19_jobs(alert,device) values(3,1);rollback;');
 await count('admin19_private.calls',1);
 await count('public.admin19_jobs',3);
 await db.exec("create or replace function admin19_private.request_dispatch() returns bigint language plpgsql as $$begin raise exception 'offline';end$$;");
 await db.exec('insert into public.admin19_jobs(alert,device) values(4,1)');
 await count('public.admin19_jobs',4);
 await count('admin19_private.calls',1);
 await db.close();console.log('PASS: batch, conflict, future due, rollback, failure isolation');
})().catch(e=>{console.error(e);process.exit(1);});
