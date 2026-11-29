-- A chain of shops. Everything that existed before belongs to Willows; older app versions that send no shop keep working.
create table if not exists public.shops (
  id text primary key,
  name text not null,
  short text not null,
  address text,
  report_group text,
  sort int not null default 0,
  active boolean not null default true
);
alter table public.shops enable row level security;
create policy shops_read on public.shops for select to authenticated using (true);
create policy shops_boss on public.shops for all to authenticated using (private.is_boss()) with check (private.is_boss());

insert into public.shops (id, name, short, address, report_group, sort) values
  ('willows', 'Hash Cannabis Lounge · Willows', 'Willows', '73A Park Road, Willows, Bloemfontein', 'Willows boss + manager group', 1),
  ('rocklands', 'Hash Rocklands', 'Rocklands', null, 'Rocklands boss + manager group', 2)
on conflict (id) do nothing;

-- Per-shop differences from the shared product list (price, on/off). No row = same as the list.
create table if not exists public.shop_products (
  shop_id text not null references public.shops(id),
  product_id text not null references public.products(id),
  price_cents integer,
  active boolean,
  primary key (shop_id, product_id)
);
alter table public.shop_products enable row level security;
create policy shop_products_read on public.shop_products for select to authenticated using (true);
create policy shop_products_lead on public.shop_products for all to authenticated using (private.is_lead()) with check (private.is_lead());

alter table public.staff add column if not exists shop_id text not null default 'willows' references public.shops(id);
alter table public.shifts add column if not exists shop_id text not null default 'willows' references public.shops(id);
create index if not exists shifts_shop_open on public.shifts (shop_id) where locked_at is null;

-- This person's shop.
create or replace function private.my_shop() returns text language sql stable security definer set search_path = private, public as $$
  select shop_id from staff where id = my_staff_id()
$$;
grant execute on function private.my_shop() to authenticated;

-- One open shift per shop.
create or replace function private.guard_one_open_shift() returns trigger
language plpgsql security definer set search_path = private, public as $$
begin
  if new.locked_at is not null then return new; end if;
  if coalesce((select (value #>> '{}')::boolean from settings where key = 'multi_seller'), false) then return new; end if;
  if exists (select 1 from shifts where locked_at is null and id <> new.id and shop_id = new.shop_id) then
    raise exception 'Another shift is still open in this shop. Clock in after it is locked.';
  end if;
  return new;
end $$;

-- Employees see their own shifts, shifts they joined, and the last locked shift of their own shop (for the handover counts).
create or replace function private.shift_visible(s uuid) returns boolean
language sql stable security definer set search_path = private, public as $$
  select is_lead() or exists (
    select 1 from shifts where id = s and (opened_by = my_staff_id() or pin_in_by = my_staff_id() or my_staff_id() = any(helpers)))
  or s = (select id from shifts where locked_at is not null and shop_id = my_shop() order by locked_at desc limit 1)
$$;

drop function if exists public.open_shift_owner();
create function public.open_shift_owner(p_shop text default null) returns text
language sql stable security definer set search_path = private, public as $$
  select st.name from shifts s join staff st on st.id = s.opened_by
  where s.locked_at is null and s.shop_id = coalesce(p_shop, my_shop())
    and s.opened_by is distinct from my_staff_id() and not (coalesce(my_staff_id() = any(s.helpers), false))
  order by s.opened_at limit 1
$$;
grant execute on function public.open_shift_owner(text) to authenticated;

drop function if exists public.join_open_shift();
create function public.join_open_shift(p_shop text default null) returns uuid
language plpgsql security definer set search_path = private, public as $$
declare me uuid := my_staff_id(); sid uuid;
begin
  if me is null then raise exception 'Not signed in'; end if;
  select id into sid from shifts where locked_at is null and shop_id = coalesce(p_shop, my_shop()) order by opened_at limit 1;
  if sid is null then return null; end if;
  perform set_config('shiftpos.helper_join', '1', true);
  update shifts set helpers = array_append(helpers, me) where id = sid and opened_by <> me and not (me = any(helpers));
  insert into audit (by_staff, action, ref) values (me, 'join_shift', sid::text);
  return sid;
end $$;
grant execute on function public.join_open_shift(text) to authenticated;

-- Alerts name the shop once there is more than one.
create or replace function private.shift_text(sh public.shifts) returns text language sql stable set search_path = '' as $$
  select case when (select count(*) from public.shops where active) > 1
    then (select short from public.shops where id = sh.shop_id) || ' · ' else '' end
    || initcap(sh.kind) || ' shift ' || to_char(sh.date, 'DD Mon')
$$;
