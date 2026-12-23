-- Booking window: students book from TOMORROW up to 7 days ahead (Malaysia time).
-- Before this, checkout allowed today up to 30 days ahead.
-- Run in Supabase > SQL Editor after atomic_checkout.sql. Safe to run again.
--
-- Only the small public front door changes; the checkout itself
-- (checkout_private.reserve_cart) stays as it is and still does all other checks.

begin;

create or replace function public.reserve_cart(p_request_id uuid, p_items jsonb, p_expected_total numeric)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  v_today date := (now() at time zone 'Asia/Kuala_Lumpur')::date;
  v_item jsonb;
  v_date date;
begin
  if jsonb_typeof(p_items) = 'array' then
    for v_item in select value from jsonb_array_elements(p_items) loop
      v_date := nullif(v_item->>'date', '')::date;
      if v_date is not null and (v_date < v_today + 1 or v_date > v_today + 7) then
        raise exception 'INVALID_DATE';
      end if;
    end loop;
  end if;
  return checkout_private.reserve_cart(p_request_id, p_items, p_expected_total);
end $$;

revoke all on function public.reserve_cart(uuid, jsonb, numeric) from public, anon;
grant execute on function public.reserve_cart(uuid, jsonb, numeric) to authenticated;

commit;

-- Undo (back to today .. 30 days):
-- create or replace function public.reserve_cart(p_request_id uuid,p_items jsonb,p_expected_total numeric)
-- returns jsonb language sql security invoker set search_path='' as $$
--   select checkout_private.reserve_cart(p_request_id,p_items,p_expected_total);
-- $$;
