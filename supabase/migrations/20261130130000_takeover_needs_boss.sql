-- Taking over someone else's open shift needs the boss's OK first.
-- The next person asks in the app; the boss allows or refuses in the app; only then can they close it alone.
-- The database enforces it: closing a shift alone (same PIN out and in) as someone who did not open it needs an allowed
-- take-over, unless the boss does it.
create table if not exists public.takeover_requests (
  id uuid primary key default gen_random_uuid(),
  shift_id uuid not null references public.shifts(id),
  requested_by uuid not null references public.staff(id),
  requested_at timestamptz not null default now(),
  decided_by uuid references public.staff(id),
  decided_at timestamptz,
  allowed boolean);
alter table public.takeover_requests enable row level security;
create policy takeover_read on public.takeover_requests for select to authenticated
  using (private.is_boss() or requested_by = private.my_staff_id());
-- All writes go through the functions below.

-- Ask to take over the open shift of my shop. Returns the request id.
create or replace function public.request_takeover(p_shop text default null) returns uuid
language plpgsql security definer set search_path = private, public as $$
declare me uuid := my_staff_id(); sid uuid; rid uuid; owner text;
begin
  if me is null then raise exception 'Not signed in'; end if;
  select id, (select name from staff where id = s.opened_by) into sid, owner from shifts s
  where locked_at is null and shop_id = coalesce(p_shop, my_shop()) order by opened_at limit 1;
  if sid is null then return null; end if;
  select id into rid from takeover_requests where shift_id = sid and requested_by = me and (allowed is null or allowed) order by requested_at desc limit 1;
  if rid is not null then return rid; end if;
  insert into takeover_requests (shift_id, requested_by) values (sid, me) returning id into rid;
  insert into private.messages (staff_id, title, body)
  select b.id, 'Take-over needs your OK',
    (select name from staff where id = me) || ' asks to take over and close ' || coalesce(owner, '?') || '’s open shift. Open the app to allow or refuse.'
  from staff b where b.active and b.role = 'boss';
  insert into audit (by_staff, action, ref) values (me, 'takeover_request', sid::text);
  return rid;
end $$;

-- My latest request for the open shift: null (none), 'waiting', 'allowed' or 'refused'.
create or replace function public.my_takeover_status(p_shop text default null) returns text
language sql stable security definer set search_path = private, public as $$
  select case when r.id is null then null when r.allowed is null then 'waiting' when r.allowed then 'allowed' else 'refused' end
  from (select 1) x left join lateral (
    select t.* from takeover_requests t join shifts s on s.id = t.shift_id
    where t.requested_by = my_staff_id() and s.locked_at is null and s.shop_id = coalesce(p_shop, my_shop())
    order by t.requested_at desc limit 1) r on true
$$;

-- The boss allows or refuses. The person is told.
create or replace function public.decide_takeover(p_request uuid, p_allow boolean) returns text
language plpgsql security definer set search_path = private, public as $$
declare r takeover_requests;
begin
  if not is_boss() then raise exception 'Only the boss can allow a take-over'; end if;
  update takeover_requests set decided_by = my_staff_id(), decided_at = now(), allowed = p_allow
  where id = p_request and allowed is null returning * into r;
  if r.id is null then return 'already'; end if;
  insert into private.messages (staff_id, title, body) values (r.requested_by,
    case when p_allow then 'Take-over allowed' else 'Take-over refused' end,
    case when p_allow then 'Ta Vuyo said yes. Open the app, count the stock and cash, and close the shift with your PIN.'
         else 'Ta Vuyo said no. Wait for the person on shift to close it, or call Ta Vuyo.' end);
  insert into audit (by_staff, action, ref, detail) values (my_staff_id(), 'takeover_decision', r.shift_id::text, jsonb_build_object('allowed', p_allow, 'by', r.requested_by));
  return case when p_allow then 'allowed' else 'refused' end;
end $$;

grant execute on function public.request_takeover(text), public.my_takeover_status(text), public.decide_takeover(uuid, boolean) to authenticated;
revoke execute on function public.request_takeover(text), public.my_takeover_status(text), public.decide_takeover(uuid, boolean) from anon;

-- Enforce it when closing.
create or replace function private.guard_shift_update() returns trigger language plpgsql security definer set search_path = private, public as $$
declare skip text[] := array['sent_at','reminded_at','alerted_at','low_alerted_at','self_alerted_at','close_reminded_at','idle_reminded_at','overdue_reminded_at','overdue_alerted_at','praised_at','takeover_nudged_at'];
begin
  if new.helpers is distinct from old.helpers and coalesce(current_setting('shiftpos.helper_join', true), '') <> '1' then
    new.helpers := old.helpers;
  end if;
  if old.locked_at is not null and not is_boss() then
    if (to_jsonb(new) - skip) is distinct from (to_jsonb(old) - skip) then raise exception 'This shift is locked'; end if;
  end if;
  if new.locked_at is not null and old.locked_at is null and exists (select 1 from moves where shift_id = new.id and status = 'pending') then
    raise exception 'Cannot lock: a stock out is waiting for approval';
  end if;
  if new.locked_at is not null and old.locked_at is null and
     (new.cash_counted_cents is null or new.card_slip_cents is null or new.pin_out_by is null or new.pin_in_by is null) then
    raise exception 'Cannot lock: cash count, card slip and both PINs are needed';
  end if;
  -- Closing alone someone else's shift = a take-over: needs the boss's OK (the boss himself, or the owner / service, is fine).
  if new.locked_at is not null and old.locked_at is null and my_staff_id() is not null and not is_boss()
     and new.pin_out_by = new.pin_in_by and new.pin_out_by <> old.opened_by
     and not exists (select 1 from takeover_requests t where t.shift_id = new.id and t.requested_by = new.pin_out_by and t.allowed) then
    raise exception 'Taking over this shift needs Ta Vuyo''s OK first';
  end if;
  return new;
end $$;

-- The take-over reminder now says to ask the boss.
do $$
declare src text := pg_get_functiondef('private.takeover_nudges(timestamptz)'::regprocedure);
begin
  src := replace(src, 'Open the app and tap Take over and close it: count the stock and cash, close it with your PIN, then start your shift.',
                      'Open the app and tap Ask Ta Vuyo to take over. Once he allows it, count the stock and cash and close it with your PIN.');
  execute src;
end $$;
