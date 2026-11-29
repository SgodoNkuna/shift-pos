-- The schedule: who works which shift in which shop. Managers and the boss fill it in; staff see their own shop's.
create table if not exists public.roster (
  id uuid primary key default gen_random_uuid(),
  shop_id text not null default 'willows' references public.shops(id),
  date date not null,
  kind text not null check (kind in ('day', 'night')),
  staff_id uuid not null references public.staff(id) on delete cascade,
  created_by uuid references public.staff(id),
  created_at timestamptz not null default now(),
  reminded_at timestamptz,
  late_alerted_at timestamptz,
  unique (shop_id, date, kind, staff_id)
);
alter table public.roster enable row level security;
create policy roster_read on public.roster for select to authenticated using (private.is_lead() or shop_id = private.my_shop());
create policy roster_lead on public.roster for all to authenticated using (private.is_lead()) with check (private.is_lead());
grant select, insert, update, delete on public.roster to authenticated;

create or replace function private.roster_start(r public.roster) returns timestamptz language sql stable set search_path = '' as $$
  select ((r.date + case when r.kind = 'day' then interval '8 hours' else interval '20 hours' end)::timestamp at time zone 'Africa/Johannesburg')
$$;

create or replace function private.roster_nudges(p_now timestamptz) returns table (staff_id uuid, title text, body text, tag text)
language plpgsql security definer set search_path = private, public as $$
begin
  if not coalesce((select (value #>> '{}')::boolean from settings where key = 'nudges'), true) then return; end if;

  -- One hour before: "your shift starts at ..."
  return query with c as (
    update roster r set reminded_at = p_now
    where r.reminded_at is null and p_now >= roster_start(r) - interval '60 minutes' and p_now < roster_start(r) returning r.*)
  select c.staff_id, ('Your ' || initcap(c.kind) || ' shift starts at ' || case when c.kind = 'day' then '08:00' else '20:00' end)::text,
    ('You are on the schedule at ' || (select short from shops where id = c.shop_id) || '. Clock in when you arrive, or join the open shift.')::text,
    'roster-' || c.id
  from c;

  -- 30 minutes after the start and still not on a shift: managers and the boss.
  return query with c as (
    update roster r set late_alerted_at = p_now
    where r.late_alerted_at is null and p_now >= roster_start(r) + interval '30 minutes' and p_now < roster_start(r) + interval '6 hours'
      and not exists (select 1 from shifts s where s.shop_id = r.shop_id and s.date = r.date and s.kind = r.kind
                        and (s.opened_by = r.staff_id or r.staff_id = any(coalesce(s.helpers, '{}'))))
    returning r.*)
  select s.id, 'Not clocked in'::text,
    (select name from staff where id = c.staff_id) || ' is on the schedule for ' || (select short from shops where id = c.shop_id)
      || ' ' || initcap(c.kind) || ' shift ' || to_char(c.date, 'DD Mon') || ' but has not clocked in.',
    'late-' || c.id
  from c join staff s on s.active and s.role in ('manager', 'boss');
end $$;
revoke execute on function private.roster_nudges(timestamptz), private.roster_start(public.roster) from public, anon, authenticated;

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
  -- The schedule: a reminder before your shift, and a heads-up when someone rostered has not clocked in.
  return query select * from private.roster_nudges(p_now);
  -- Morning summary: the boss.
  return query select * from private.morning_summary(p_now);
end $function$;
revoke execute on function public.claim_due_notifications(timestamptz) from public, anon, authenticated;
grant execute on function public.claim_due_notifications(timestamptz) to service_role;
