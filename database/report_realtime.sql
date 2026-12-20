-- SCRUM-58: send report changes to the student's app as they happen, so an
-- admin's answer shows on every device without reloading.
-- Run in Supabase > SQL Editor. Safe to run again.
-- Row Level Security still applies: a student only receives their own reports
-- (report_read in report_review.sql).
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
        where pubname = 'supabase_realtime'
          and schemaname = 'public' and tablename = 'reports') then
    alter publication supabase_realtime add table public.reports;
  end if;
end $$;
