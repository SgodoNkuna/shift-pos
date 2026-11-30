-- 30 Nov: Hash Rocklands products, prices and starting stock, from the Pontsho & Ntombizodwa 29 Nov Day sheet
-- (close counts become Rocklands' starting stock). New Rocklands-only products are hidden at Willows; Willows-only flower
-- is hidden at Rocklands; shared items get Rocklands' own price where it differs. Drinks and rolling stay on for both.
begin;
insert into public.products (id, name, category_id, unit, step, low_at, price_cents, active, sort, track) values
  ('greenhouse',  'Greenhouse',       'main', 'g',  0.5, 5, 1000, true, 30, true),
  ('greenhousej', 'Greenhouse J',     'main', 'ea', 1,   5, 1500, true, 31, true),
  ('superskunk',  'Super Skunk',      'main', 'ea', 1,   5, 2000, true, 32, true),
  ('bigbuddha',   'Big Buddha',       'main', 'ea', 1,   3, 3000, true, 33, true),
  ('afghani',     'Afghani K',        'main', 'ea', 1,   2, 5000, true, 34, true),
  ('bluegelato',  'Blue Gelato',      'main', 'ea', 1,   3, 7000, true, 35, true),
  ('blackcherry', 'Black Cherry',     'main', 'ea', 1,   3, 8000, true, 36, true),
  ('frozenabbys', 'Frozen Abbys',     'main', 'g',  0.5, 1, 10000, true, 37, true),
  ('fruitloot',   'Fruit Loot',       'main', 'g',  0.5, 1, 10000, true, 38, true),
  ('castrog',     'Castro Pop (g)',   'main', 'g',  0.5, 1, 10000, true, 39, true)
on conflict (id) do nothing;

-- Willows does not sell the Rocklands-only items.
insert into public.shop_products (shop_id, product_id, active)
select 'willows', id, false from public.products where id in ('greenhouse','greenhousej','superskunk','bigbuddha','afghani','bluegelato','blackcherry','frozenabbys','fruitloot','castrog')
on conflict (shop_id, product_id) do update set active = excluded.active;

-- Rocklands does not sell the Willows-only flower; Martian F and Cadillac are R100 there.
insert into public.shop_products (shop_id, product_id, active, price_cents) values
  ('rocklands', 'outdoor', false, null), ('rocklands', 'supercheese', false, null), ('rocklands', 'exodus', false, null),
  ('rocklands', 'pinkink', false, null), ('rocklands', 'icecool', false, null), ('rocklands', 'grapeballs', false, null),
  ('rocklands', 'martian', null, 10000), ('rocklands', 'cadillac', null, 10000)
on conflict (shop_id, product_id) do update set active = excluded.active, price_cents = excluded.price_cents;

-- Starting stock = the sheet's close counts. Drinks and rolling are not on the sheet: count them at the first clock-in.
insert into public.settings (key, value) values ('first_opening_rocklands',
  '{"greenhouse":42,"greenhousej":15,"superskunk":11,"bigbuddha":6,"afghani":1,"castro":17,"bluegelato":24,"blackcherry":16,"icecream":0,
    "martian":3,"frozenabbys":2,"cadillac":2,"eucalypto":3,"fruitloot":3,"castrog":1,"gummies":4,"kings":3}'::jsonb)
on conflict (key) do update set value = excluded.value;
commit;
