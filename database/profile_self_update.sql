-- SCRUM-36: a student may change only their own name, contact and matric.
-- Run in Supabase > SQL Editor. Safe to run again.
-- Needs the existing public.is_admin() function.
--
--   * Role and student category can never be changed by the user
--     (column grant: only full_name, phone_number, matric_number).
--   * A user can only update their own row (restrictive rule, so an older,
--     wider update rule cannot open other people's profiles).
--   * For students the server checks the values, like the app does.

begin;

alter table public.profiles enable row level security;
revoke update on public.profiles from anon, authenticated;
grant update (full_name, phone_number, matric_number) on public.profiles to authenticated;

drop policy if exists profile_update_own on public.profiles;
create policy profile_update_own on public.profiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists profile_update_own_limit on public.profiles;
create policy profile_update_own_limit on public.profiles as restrictive
  for update to authenticated
  using (id = auth.uid() or public.is_admin())
  with check (id = auth.uid() or public.is_admin());

create or replace function public.profile_before_update()
returns trigger language plpgsql set search_path = '' as $$
begin
  if coalesce(old.role, 'student') <> 'student' then
    return new; -- admins keep their own staff formats
  end if;
  new.full_name := btrim(coalesce(new.full_name, ''));
  new.phone_number := btrim(coalesce(new.phone_number, ''));
  new.matric_number := nullif(upper(btrim(coalesce(new.matric_number, ''))), '');

  if new.full_name is distinct from old.full_name
     and (length(new.full_name) < 2 or length(new.full_name) > 80) then
    raise exception 'PROFILE_NAME_INVALID' using errcode = '22023';
  end if;
  if new.phone_number is distinct from old.phone_number and (
       new.phone_number !~ '^\+?[0-9][0-9 -]*$'
       or length(regexp_replace(new.phone_number, '[^0-9]', '', 'g')) not between 9 and 15) then
    raise exception 'PROFILE_CONTACT_INVALID' using errcode = '22023';
  end if;
  if new.matric_number is distinct from old.matric_number
     and new.matric_number is not null
     and new.matric_number !~ '^[A-Z0-9]{4,20}$' then
    raise exception 'PROFILE_MATRIC_INVALID' using errcode = '22023';
  end if;
  return new;
end;
$$;
revoke all on function public.profile_before_update() from public, anon, authenticated;

drop trigger if exists profile_before_update on public.profiles;
create trigger profile_before_update before update on public.profiles
  for each row execute function public.profile_before_update();

commit;
