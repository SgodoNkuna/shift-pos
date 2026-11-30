-- One-off alerts to a person (e.g. "your shift is open in the app, carry on there"). The minute timer sends them once.
create table if not exists private.messages (
  id uuid primary key default gen_random_uuid(),
  staff_id uuid not null references public.staff(id),
  title text not null, body text not null,
  created_at timestamptz not null default now(), sent_at timestamptz);

create or replace function private.roster_nudges_and_takeover(p_now timestamptz) returns table (staff_id uuid, title text, body text, tag text)
language plpgsql security definer set search_path = private, public as $$
begin
  return query select * from private.roster_nudges(p_now);
  return query select * from private.takeover_nudges(p_now);
  return query with c as (update private.messages m set sent_at = p_now where m.sent_at is null returning m.*)
    select c.staff_id, c.title, c.body, 'msg-' || c.id from c;
end $$;
revoke execute on function private.roster_nudges_and_takeover(timestamptz) from public, anon, authenticated;
