-- 1 Dec, for Wisani: lock Keletso's 30 Nov Day (app sales + book close counts), record Simphiwe's 30 Nov Night from the book,
-- remove the empty shift Tshepo opened by mistake under Rocklands, and open Tshepo's Willows Day shift (R55 float).
begin;
-- Day 30: Keletso's two stock-outs approved (book), plus Coke 1 and Water 1 out from the book.
update shifts set
  counts='{"outdoor":23,"supercheese":30,"castro":16,"exodus":0,"icecream":0,"pinkink":1,"icecool":3,"cadillac":0,"martian":6,"grapeballs":7,"gummies":17,"kings":0,
   "coke":0,"sprite":0,"fanta":4,"stoney":6,"monster":4,"powerade":0,"water":0,
   "lighter":3,"bluestar":14,"bobmarley":4,"limitless":50,"rizla30":50,"rizla20":12,"bejo":11,"raw":12,"honeyp":0,"cones":30,"eucalypto":0,"hubbly":0,"hubblyrefill":0}',
  cash_counted_cents=67000, card_slip_cents=120500,
  pin_out_by='473e3696-be2d-43f8-ab47-8ab5b6d22a6a', pin_in_by='b7f6c2fb-11ee-4966-adc0-dd80e6f65c56',
  locked_at='2026-11-30 18:05:00+00', sent_at=now()
where id='68c16282-c3d3-4cfe-aab7-06de9683bae1' and locked_at is null;


-- Night 30 (Simphiwe), book only.
insert into shifts (id, kind, date, opened_by, opened_at, opening, float_cents, shop_id)
select 'a30d0c11-0000-4000-8000-00000000b130','night','2026-11-30','b7f6c2fb-11ee-4966-adc0-dd80e6f65c56','2026-11-30 18:10:00+00', counts, 5500, 'willows'
from shifts where id='68c16282-c3d3-4cfe-aab7-06de9683bae1';
update shifts set
  counts='{"outdoor":16,"supercheese":17,"castro":9,"exodus":0,"icecream":0,"pinkink":0,"icecool":3,"cadillac":0,"martian":6,"grapeballs":5,"gummies":17,"kings":0,
   "coke":0,"sprite":0,"fanta":3,"stoney":6,"monster":3,"powerade":0,"water":0,
   "lighter":3,"bluestar":14,"bobmarley":4,"limitless":50,"rizla30":50,"rizla20":12,"bejo":11,"raw":12,"honeyp":0,"cones":30,"eucalypto":0,"hubbly":0,"hubblyrefill":0}',
  cash_counted_cents=12500, card_slip_cents=125500,
  pin_out_by='b7f6c2fb-11ee-4966-adc0-dd80e6f65c56', pin_in_by='a84021ad-5d35-4252-b7be-06d775a3ab3e',
  locked_at='2026-12-01 06:00:00+00', sent_at=now()
where id='a30d0c11-0000-4000-8000-00000000b130' and locked_at is null;

-- Day 1 Dec: Tshepo at Willows.
insert into shifts (id, kind, date, opened_by, opened_at, opening, float_cents, shop_id)
select gen_random_uuid(),'day','2026-12-01','a84021ad-5d35-4252-b7be-06d775a3ab3e','2026-12-01 06:00:00+00', counts, 5500, 'willows'
from shifts where id='a30d0c11-0000-4000-8000-00000000b130';

insert into audit (by_staff, action, ref, detail) values ('89111696-729c-4935-ac72-4045b1cf0b78','owner_fix','68c16282-c3d3-4cfe-aab7-06de9683bae1',
 '{"what":"30 Nov Day (Keletso) locked from the book: card R1,205, cash R670 (R250 float + R420). 30 Nov Night (Simphiwe) from the book: card R1,255, cash R125 (R55 + R70). Empty Rocklands shift opened by mistake removed. 1 Dec Day opened for Tshepo at Willows, R55 float."}');
commit;
