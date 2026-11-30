-- 30 Nov, done for Wisani at his request. Rorisang's 29 Nov Day shift was never closed in the app, which blocked the next
-- shifts (only one open shift is allowed), so Tshepo's Night and Keletso's Day went to paper. This brings the app back in line:
--   1. Adds Fanta (R20) to drinks: it is on the paper sheets but was missing from the app.
--   2. Locks 29 Nov Day (Rorisang + Keletso) with the paper close counts, card R2,925, cash R835 (R760 float + R75 on hand).
--   3. Records 29 Nov Night (Tshepo) from paper: Super Cheese +20 and Castro Pop +20 in, close counts, card R1,010,
--      cash R1,528 (R835 float + R693 on hand). Sales were not rung up, so they show as stock differences on the report.
--   4. Opens 30 Nov Day for Keletso with the Night close as her opening stock, so she can carry on in the app.
-- The float figures assume the drawer cash stayed in the drawer; Ta Vuyo can correct them if cash was taken out.
begin;
insert into public.products (id, name, category_id, unit, step, low_at, price_cents, active, sort, track, max_qty)
select 'fanta', 'Fanta', category_id, unit, step, low_at, 2000, true, sort, track, max_qty from public.products where id = 'sprite'
on conflict (id) do nothing;

-- 1) Day 29: opening gets Fanta 6 (paper), then close and lock.
update public.shifts set opening = opening || '{"fanta":6}'::jsonb
where id = '0796bb3c-7205-466c-916e-8d160c94f5f0' and locked_at is null;

update public.shifts set
  counts = '{"outdoor":33,"supercheese":18,"castro":8,"exodus":0,"icecream":0,"pinkink":3,"icecool":4,"cadillac":2,"martian":6,"grapeballs":7,"gummies":20,"kings":0,
             "coke":4,"sprite":5,"fanta":6,"stoney":8,"monster":6,"powerade":0,"water":8,
             "lighter":7,"bluestar":14,"bobmarley":4,"limitless":50,"rizla30":50,"rizla20":12,"bejo":11,"raw":12,"honeyp":0,"cones":30,
             "eucalypto":0,"hubbly":0,"hubblyrefill":0}'::jsonb,
  cash_counted_cents = 83500, card_slip_cents = 292500,
  pin_out_by = '9bf9b938-b11c-4b14-a138-c6bee5688bf8', pin_in_by = 'a84021ad-5d35-4252-b7be-06d775a3ab3e',
  locked_at = '2026-11-29 18:10:00+00', sent_at = now()
where id = '0796bb3c-7205-466c-916e-8d160c94f5f0' and locked_at is null;

-- 2) Night 29 (Tshepo), from paper.
insert into public.shifts (id, kind, date, opened_by, opened_at, opening, float_cents, shop_id)
select 'a29d0c11-0000-4000-8000-00000000b129', 'night', '2026-11-29', 'a84021ad-5d35-4252-b7be-06d775a3ab3e', '2026-11-29 18:15:00+00', counts, 83500, 'willows'
from public.shifts where id = '0796bb3c-7205-466c-916e-8d160c94f5f0';

insert into public.moves (id, shift_id, product_id, qty, kind, status, reason, by_staff, at) values
  (gen_random_uuid(), 'a29d0c11-0000-4000-8000-00000000b129', 'supercheese', 20, 'in', 'done', 'From paper sheet', 'a84021ad-5d35-4252-b7be-06d775a3ab3e', '2026-11-29 18:30:00+00'),
  (gen_random_uuid(), 'a29d0c11-0000-4000-8000-00000000b129', 'castro', 20, 'in', 'done', 'From paper sheet', 'a84021ad-5d35-4252-b7be-06d775a3ab3e', '2026-11-29 18:30:00+00');

update public.shifts set
  counts = '{"outdoor":20,"supercheese":18,"castro":21,"exodus":0,"icecream":0,"pinkink":1,"icecool":4,"cadillac":0,"martian":6,"grapeballs":7,"gummies":20,"kings":0,
             "coke":2,"sprite":2,"fanta":4,"stoney":7,"monster":5,"powerade":0,"water":6,
             "lighter":6,"bluestar":14,"bobmarley":4,"limitless":50,"rizla30":50,"rizla20":12,"bejo":11,"raw":12,"honeyp":0,"cones":30,
             "eucalypto":0,"hubbly":0,"hubblyrefill":0}'::jsonb,
  cash_counted_cents = 152800, card_slip_cents = 101000,
  pin_out_by = 'a84021ad-5d35-4252-b7be-06d775a3ab3e', pin_in_by = '473e3696-be2d-43f8-ab47-8ab5b6d22a6a',
  locked_at = '2026-11-30 06:00:00+00', sent_at = now()
where id = 'a29d0c11-0000-4000-8000-00000000b129' and locked_at is null;

-- 3) Day 30 for Keletso.
insert into public.shifts (id, kind, date, opened_by, opened_at, opening, float_cents, shop_id)
select gen_random_uuid(), 'day', '2026-11-30', '473e3696-be2d-43f8-ab47-8ab5b6d22a6a', '2026-11-30 06:00:00+00', counts, 152800, 'willows'
from public.shifts where id = 'a29d0c11-0000-4000-8000-00000000b129';

insert into public.audit (by_staff, action, ref, detail) values ('89111696-729c-4935-ac72-4045b1cf0b78', 'owner_fix', '0796bb3c-7205-466c-916e-8d160c94f5f0',
  '{"what":"From the paper sheets: 29 Nov Day locked (card R2,925, cash R835 incl. R760 float); 29 Nov Night (Tshepo) recorded (card R1,010, cash R1,528 incl. float, +20 Super Cheese, +20 Castro Pop); 30 Nov Day opened for Keletso. Fanta added to drinks."}');
commit;
