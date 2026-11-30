-- A shift left open blocks the next one. 29 Nov: Rorisang's Day shift stayed open all night, so the Night and next Day went to paper.
-- Now, 45 minutes past closing, the people due on the next shift (from the schedule; if nobody is scheduled, every active
-- staff member of that shop not on the open shift) are told how to take over and close it in the app.
alter table public.shifts add column if not exists takeover_nudged_at timestamptz;

-- Locked shifts may still get this column stamped.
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
  return new;
end $$;

create or replace function private.takeover_nudges(p_now timestamptz) returns table (staff_id uuid, title text, body text, tag text)
language plpgsql security definer set search_path = private, public as $$
begin
  if not coalesce((select (value #>> '{}')::boolean from settings where key = 'nudges'), true) then return; end if;
  return query with c as (
    update shifts sh set takeover_nudged_at = p_now
    where sh.locked_at is null and sh.takeover_nudged_at is null and p_now >= shift_end(sh) + interval '45 minutes'
    returning sh.id, sh.kind, sh.date, sh.shop_id, sh.opened_by, shift_text(sh) as txt, shift_people(sh) as ppl),
  nxt as (  -- the next shift after the open one
    select c.id, c.kind, c.date, c.shop_id, c.opened_by, c.txt, c.ppl, case when c.kind = 'day' then c.date else c.date + 1 end as ndate, case when c.kind = 'day' then 'night' else 'day' end as nkind from c),
  who as (
    select n.id, r.staff_id from nxt n join roster r on r.shop_id = n.shop_id and r.date = n.ndate and r.kind = n.nkind
    union
    select n.id, s.id from nxt n join staff s on s.active and coalesce(s.shop_id, 'willows') = n.shop_id
    where not exists (select 1 from roster r where r.shop_id = n.shop_id and r.date = n.ndate and r.kind = n.nkind))
  select w.staff_id, 'Last shift is still open'::text,
    (coalesce((select name from staff where id = n.opened_by), 'The last') || '’s ' || n.txt || ' was not closed. '
      || 'Open the app and tap Take over and close it: count the stock and cash, close it with your PIN, then start your shift.')::text,
    'takeover-' || n.id
  from who w join nxt n on n.id = w.id
  where not (w.staff_id = any(n.ppl));
end $$;
revoke execute on function private.takeover_nudges(timestamptz) from public, anon, authenticated;

-- Wire it in next to the other shift nudges.
create or replace function private.roster_nudges_and_takeover(p_now timestamptz) returns table (staff_id uuid, title text, body text, tag text)
language plpgsql security definer set search_path = private, public as $$
begin
  return query select * from private.roster_nudges(p_now);
  return query select * from private.takeover_nudges(p_now);
end $$;
revoke execute on function private.roster_nudges_and_takeover(timestamptz) from public, anon, authenticated;

do $$
declare src text := pg_get_functiondef('public.claim_due_notifications(timestamptz)'::regprocedure);
begin
  if position('roster_nudges_and_takeover' in src) = 0 then
    src := replace(src, 'select * from private.roster_nudges(p_now)', 'select * from private.roster_nudges_and_takeover(p_now)');
    execute src;
  end if;
end $$;
revoke execute on function public.claim_due_notifications(timestamptz) from public, anon, authenticated;
grant execute on function public.claim_due_notifications(timestamptz) to service_role;

-- Shifts already locked never need it.
update public.shifts set takeover_nudged_at = now() where locked_at is not null;
