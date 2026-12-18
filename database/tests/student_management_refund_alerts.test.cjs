const { PGlite } = require('@electric-sql/pglite');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const id = n => '00000000-0000-0000-0000-' + String(n).padStart(12,'0');
(async()=>{
 const db=new PGlite();
 const run=s=>db.exec(s);
 const count=async(table, N)=>assert.equal((await db.query('select count(*) n from '+table)).rows[0].n,N);
 const login=n=>run("set role authenticated;set app.uid='"+id(n)+"'");
 await run(`create role anon;create role authenticated;create role service_role;create publication supabase_realtime;
 create schema auth;grant usage on schema auth to authenticated;
 create function auth.uid() returns uuid language sql as $$select current_setting('app.uid')::uuid$$;
 create table profiles(id uuid primary key,role text);
 create function public.is_admin() returns boolean language sql security definer as $$select exists(select 1 from profiles where id=auth.uid() and role='admin')$$;
 insert into profiles values ('${id(1)}','admin'),('${id(2)}','student'),('${id(3)}','student');
 create table reports(id uuid,user_id uuid);
 create table bookings(id uuid primary key,user_id uuid,status text,is_demo boolean,total_amount numeric default 10);
 create table payments(id uuid primary key,booking_id uuid,status text,payment_gateway text,hitpay_payment_request_id text,paid_at timestamptz,currency text,amount numeric);
 create table booking_items(id uuid primary key,booking_id uuid,status text);
 create table refunds(id uuid primary key,booking_id uuid,booking_item_id uuid,payment_id uuid,amount numeric,reason text,status text);
 create schema checkout_private;
 create schema admin19_private;
 create table admin19_private.tickets(expires timestamptz);
 create function admin19_private.request_dispatch() returns bigint language sql as $$select 1::bigint$$;`);
 await run(fs.readFileSync(path.join(__dirname,'admin19_fixture.sql'),'utf8'));
 await run(fs.readFileSync(path.join(__dirname,'../student_management_refund_alerts.sql'),'utf8'));
 await login(1);await run("select admin19_device(repeat('a',40),true);reset role");
 await login(2);await run("select admin19_device(repeat('b',40),true);reset role");
 await login(3);await run("select admin19_device(repeat('c',40),true);reset role");
 await run(`insert into bookings values ('${id(10)}','${id(2)}','pending',false),('${id(11)}','${id(3)}','pending',true);
 insert into payments values ('${id(20)}','${id(10)}','paid','hitpay','request',now(),'MYR',10),('${id(21)}','${id(11)}','paid','hitpay','request2',now(),'MYR',10);
 insert into booking_items values ('${id(30)}','${id(10)}','confirmed'),('${id(31)}','${id(11)}','cancelled_by_management');`);
 const refund=(n,b,i,p,reason="Facility closed by KRP Management: Maintenance")=>`insert into refunds values ('${id(n)}','${id(b)}','${id(i)}','${id(p)}',10,'${reason}','awaiting_action')`;
 // Cancellation updates the item AFTER creating the refund; the deferred alert sees the final state.
 await run('begin;'+refund(40,10,30,20)+';update booking_items set status=\'cancelled_by_management\' where id=\''+id(30)+'\';commit;');
 await count('admin19_alerts where kind=\'refund_cancelled\'',1);await count('admin19_jobs',1);
 const recipient=(await db.query("select recipient from admin19_alerts where kind='refund_cancelled'")).rows[0].recipient;
 assert.equal(recipient,id(2));
 // No cross-account access, and students cannot forge or modify the content.
 await login(3);await count('admin19_alerts',0);await run('reset role');
 await login(2);await count('admin19_alerts',1);
 await assert.rejects(run("update admin19_alerts set kind='booking'"));
 await assert.rejects(run("insert into admin19_alerts(recipient,kind,source_id) values ('"+id(2)+"','refund_cancelled','"+id(99)+"')"));
 await run('reset role');
 // One claim only, for student device and event.
 const jobs=(await db.query('select * from admin19_claim()')).rows;
 assert.equal(jobs.length,1);assert.equal(jobs[0].t,'b'.repeat(40));assert.equal(jobs[0].k,'refund_cancelled');
 await count('admin19_claim()',0);
 // Student-initiated refund, demo cancellation, and rolled-back cancellation must not alert.
 await run(refund(41,10,30,20,"Student request"));
 await run(refund(42,11,31,21));
 await run('begin;'+refund(43,10,30,20)+';rollback;');
 await count("admin19_alerts where kind='refund_cancelled'",1);
 // Admin report path still works and never reaches students.
 await run(`insert into reports values ('${id(50)}','${id(2)}')`);
 await count("admin19_alerts where kind='report'",1);
 await login(1);await count('admin19_alerts',1);await run('reset role');
 await login(2);await run('update admin19_alerts set is_read=true');await count('admin19_alerts where not is_read',0);
 await run('reset role');await db.close();
 console.log('PASS: deferred management cancellation, refund-only recipient, device claim, RLS, no fake/normal/rolled-back refund, admin report isolation, read state');
})().catch(e=>{console.error(e);process.exit(1)});
