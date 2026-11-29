-- Reminders while a shift runs (closing soon, no sales for a while, past closing) and a short well-done after a clean close.
-- Everything stays quiet when the boss turns off the setting 'nudges' (default on).
alter table public.shifts add column if not exists close_reminded_at timestamptz,
  add column if not exists idle_reminded_at timestamptz,
  add column if not exists overdue_reminded_at timestamptz,
  add column if not exists overdue_alerted_at timestamptz,
  add column if not exists praised_at timestamptz;

-- When a shift is meant to end: Day 08:00-20:00, Night 20:00-08:00 (Johannesburg).
create or replace function private.shift_end(sh public.shifts) returns timestamptz language sql stable set search_path = '' as $$
  select ((sh.date + case when sh.kind = 'day' then interval '20 hours' else interval '32 hours' end)::timestamp at time zone 'Africa/Johannesburg')
$$;

-- Everyone on a shift: who opened it plus anyone who joined.
create or replace function private.shift_people(sh public.shifts) returns uuid[] language sql stable set search_path = '' as $$
  select array(select distinct x from unnest(array[sh.opened_by] || coalesce(sh.helpers, '{}')) x where x is not null)
$$;

-- Cash difference and how many counted items differ from what the till expects. Same sums as the app.
create or replace function private.shift_score(p_shift uuid) returns table (sales_cents numeric, cash_diff numeric, stock_diffs int)
language sql stable set search_path = private, public as $$
  with sh as (select * from shifts where id = p_shift),
  live as (select * from sales where shift_id = p_shift and (void is null or void = 'null'::jsonb)),
  lines as (select l->>'productId' pid, (l->>'qty')::numeric qty, (l->>'unitCents')::numeric unit from live, jsonb_array_elements(live.lines) l),
  tot as (select coalesce(sum(qty * unit), 0) s from lines),
  card as (select coalesce(sum((p->>'cents')::numeric), 0) c from live, jsonb_array_elements(live.payments) p where p->>'method' = 'card'),
  exp as (select coalesce(sum(cents), 0) e from expenses where shift_id = p_shift),
  per as (
    select p.id,
      coalesce((sh.opening ->> p.id)::numeric, 0)
      + coalesce((select sum(qty) from moves m where m.shift_id = p_shift and m.product_id = p.id and m.kind = 'in' and m.status = 'done'), 0)
      - coalesce((select sum(qty) from moves m where m.shift_id = p_shift and m.product_id = p.id and m.kind = 'out' and m.status in ('approved', 'pending')), 0)
      - coalesce((select sum(qty) from lines where pid = p.id), 0) as expected,
      (sh.counts ->> p.id)::numeric as counted
    from products p, sh where p.track and sh.counts ? p.id)
  select (select s from tot),
    (select sh.cash_counted_cents - (sh.float_cents + (select s from tot) - (select c from card) - (select e from exp)) from sh),
    (select count(*)::int from per where abs(counted - expected) > 0.001)
$$;

-- How many of this person's closes in a row (newest first, up to a time) were clean.
create or replace function private.clean_streak(p_person uuid, p_upto timestamptz) returns int
language plpgsql stable set search_path = private, public as $$
declare r record; n int := 0;
begin
  for r in select id from shifts where pin_out_by = p_person and locked_at is not null and locked_at <= p_upto order by locked_at desc limit 30 loop
    if exists (select 1 from shift_score(r.id) where cash_diff = 0 and stock_diffs = 0) then n := n + 1; else exit; end if;
  end loop;
  return n;
end $$;

create or replace function private.shift_nudges(p_now timestamptz) returns table (staff_id uuid, title text, body text, tag text)
language plpgsql security definer set search_path = private, public as $$
declare
  on_ boolean := coalesce((select (value #>> '{}')::boolean from settings where key = 'nudges'), true);
  local time := (p_now at time zone 'Africa/Johannesburg')::time;
begin
  if not on_ then return; end if;

  -- 30 minutes before closing: start counting.
  return query with c as (
    update shifts sh set close_reminded_at = p_now
    where sh.locked_at is null and sh.close_reminded_at is null
      and p_now >= shift_end(sh) - interval '30 minutes' and p_now < shift_end(sh) returning sh.*)
  select x, 'Closing in 30 minutes'::text,
    'Start the count now: items, cash and the card machine total. Then both PINs and send the report.'::text, 'close-' || c.id
  from c, unnest(shift_people(c)) x;

  -- No sales rung up for 3 hours (only 09:00-23:00, at most every 3 hours).
  if local between time '09:00' and time '23:00' then
    return query with c as (
      update shifts sh set idle_reminded_at = p_now
      where sh.locked_at is null and p_now < shift_end(sh) - interval '30 minutes'
        and greatest(sh.opened_at, coalesce(sh.idle_reminded_at, sh.opened_at),
                     coalesce((select max(x.at) from sales x where x.shift_id = sh.id), sh.opened_at)) <= p_now - interval '3 hours'
      returning sh.*)
    select x, 'No sales in the app for 3 hours'::text,
      'Ring up each sale as it happens so the count matches at close. Quiet shift? Then ignore this.'::text, 'idle-' || c.id
    from c, unnest(shift_people(c)) x;
  end if;

  -- 30 minutes past closing: the people on shift.
  return query with c as (
    update shifts sh set overdue_reminded_at = p_now
    where sh.locked_at is null and sh.overdue_reminded_at is null and p_now >= shift_end(sh) + interval '30 minutes' returning sh.*)
  select x, 'Shift is past closing time'::text,
    'Count, lock with both PINs and send the report. The next shift can start once this one is locked.'::text, 'overdue-' || c.id
  from c, unnest(shift_people(c)) x;

  -- 90 minutes past closing: managers and the boss.
  return query with c as (
    update shifts sh set overdue_alerted_at = p_now
    where sh.locked_at is null and sh.overdue_alerted_at is null and p_now >= shift_end(sh) + interval '90 minutes' returning sh.*)
  select s.id, 'Shift not closed'::text,
    shift_text(c) || ' (' || coalesce((select name from staff where id = c.opened_by), '?') || ') is 1½ hours past closing and still open.', 'overdue-' || c.id
  from c join staff s on s.active and s.role in ('manager', 'boss');

  -- Well done: a clean close (cash and every counted item match), with the person's streak of clean closes.
  return query with c as (
    update shifts sh set praised_at = p_now
    where sh.locked_at is not null and sh.praised_at is null returning sh.*),
  sc as (select c.id, c.locked_at, c.pin_out_by, shift_text(c) txt, shift_people(c) ppl, s.sales_cents, s.cash_diff, s.stock_diffs from c, lateral shift_score(c.id) s),
  good as (select * from sc where cash_diff = 0 and stock_diffs = 0 and locked_at > p_now - interval '12 hours')
  select x, 'Clean close ✓'::text,
    g.txt || ': ' || rand(g.sales_cents) || ' sales, cash and stock all match.'
      || case when clean_streak(g.pin_out_by, g.locked_at) >= 2 then ' That''s ' || clean_streak(g.pin_out_by, g.locked_at) || ' clean closes in a row.' else ' Well done.' end,
    'praise-' || g.id
  from good g, unnest(g.ppl) x;
end $$;
revoke execute on function private.clean_streak(uuid, timestamptz), private.shift_nudges(timestamptz), private.shift_score(uuid), private.shift_people(public.shifts), private.shift_end(public.shifts) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION private.guard_shift_update()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'private', 'public'
AS $function$
declare skip text[] := array['sent_at','reminded_at','alerted_at','low_alerted_at','self_alerted_at','close_reminded_at','idle_reminded_at','overdue_reminded_at','overdue_alerted_at','praised_at'];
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
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.claim_due_notifications(p_now timestamp with time zone DEFAULT now())
 RETURNS TABLE(staff_id uuid, title text, body text, tag text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'private', 'public'
AS $function$
declare
  esc int := coalesce((select (value #>> '{}')::int from settings where key = 'escalate_after_min'), 5);
  rem int := coalesce((select (value #>> '{}')::int from settings where key = 'remind_sender_after_min'), 15);
  ale int := coalesce((select (value #>> '{}')::int from settings where key = 'alert_leads_after_min'), 30);
begin
  -- New stock out: the boss.
  return query with c as (
    update moves set notified_at = p_now where kind = 'out' and status = 'pending' and notified_at is null returning *)
  select s.id, 'Stock out needs your OK'::text, move_text(c), 'out-' || c.id
  from c join staff s on s.active and s.role = 'boss';

  -- Still waiting: managers and the boss.
  return query with c as (
    update moves set escalated_at = p_now
    where kind = 'out' and status = 'pending' and escalated_at is null and at <= p_now - make_interval(mins => esc) returning *)
  select s.id, ('Still waiting after ' || esc || ' min')::text, move_text(c), 'out-' || c.id
  from c join staff s on s.active and s.role in ('manager', 'boss');

  -- Decided: the person who asked.
  return query with c as (
    update moves set decision_notified_at = p_now
    where status in ('approved', 'rejected') and decision_notified_at is null and decided_at is not null returning *)
  select c.by_staff, ('Stock out ' || c.status)::text, move_text(c) || ' · by ' || coalesce((select name from staff where id = c.decided_by), '?'), 'out-' || c.id
  from c;

  -- Locked but not sent: first the person who locked it...
  return query with c as (
    update shifts set reminded_at = p_now
    where locked_at is not null and sent_at is null and reminded_at is null and locked_at <= p_now - make_interval(mins => rem) returning *)
  select coalesce(c.pin_out_by, c.opened_by), 'Send the shift report'::text,
    shift_text(c) || ' is locked but not sent. Open the app and tap Send to WhatsApp.', 'report-' || c.id
  from c;

  -- ...then the managers and the boss.
  return query with c as (
    update shifts set alerted_at = p_now
    where locked_at is not null and sent_at is null and alerted_at is null and locked_at <= p_now - make_interval(mins => ale) returning *)
  select s.id, 'Shift report not sent'::text,
    shift_text(c) || ' was locked ' || ale || ' min ago by ' || coalesce((select name from staff where id = coalesce(c.pin_out_by, c.opened_by)), '?') || ' but not sent.',
    'report-' || c.id
  from c join staff s on s.active and s.role in ('manager', 'boss');
  -- Low stock after a shift is locked: managers and the boss.
  return query with c as (
    update shifts sh set low_alerted_at = p_now
    where sh.locked_at is not null and sh.low_alerted_at is null returning sh.*),
  low as (
    select c.id, c.kind, c.date, string_agg(p.name || ' ' || trim(trailing '.' from trim(trailing '0' from (c.counts ->> p.id)))
           || case when p.unit = 'g' then ' g' else '' end, ', ' order by p.sort nulls last, p.name) as items
    from c join products p on p.active and c.counts ? p.id and (c.counts ->> p.id)::numeric <= p.low_at
    group by c.id, c.kind, c.date)
  select s.id, 'Low stock'::text, initcap(low.kind) || ' shift ' || to_char(low.date, 'DD Mon') || ' closed with: ' || low.items, 'low-' || low.id
  from low join staff s on s.active and s.role in ('manager', 'boss');
  -- Same person closed and is working the next shift: tell the managers and the boss.
  return query with c as (
    update shifts set self_alerted_at = p_now
    where locked_at is not null and self_alerted_at is null and pin_in_by = pin_out_by returning *)
  select s.id, 'Counted alone at handover'::text,
    coalesce((select name from staff where id = c.pin_out_by), '?') || ' closed ' || shift_text(c) || ' and is working the next shift. The count was done alone, without a second person.',
    'self-' || c.id
  from c join staff s on s.active and s.role in ('manager', 'boss');
  -- Gentle nudges for the people on an open shift, and a well-done after a clean close.
  return query select * from private.shift_nudges(p_now);
  -- Morning summary: the boss.
  return query select * from private.morning_summary(p_now);
end $function$;
revoke execute on function public.claim_due_notifications(timestamptz) from public, anon, authenticated;
grant execute on function public.claim_due_notifications(timestamptz) to service_role;

-- Old, locked shifts: nothing to remind or praise.
update public.shifts set praised_at = now(), close_reminded_at = now(), overdue_reminded_at = now(), overdue_alerted_at = now() where locked_at is not null;
