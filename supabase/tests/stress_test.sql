-- Load check (rolls back): a month of busy shifts - 60 shifts x 150 sales = 9,000 sales - then time the checks that run
-- every minute and the per-shift score the reports use.
do $$
declare e uuid; sh uuid; t0 timestamptz; ms_claim numeric; ms_score numeric; ms_vis numeric; n int; i int;
begin
  insert into staff (name, role) values ('Load test','employee') returning id into e;
  update shifts set locked_at = coalesce(locked_at, now()), cash_counted_cents = coalesce(cash_counted_cents,0), card_slip_cents = coalesce(card_slip_cents,0),
    pin_out_by = coalesce(pin_out_by, opened_by), pin_in_by = coalesce(pin_in_by, opened_by) where locked_at is null;
  for i in 1..60 loop
    sh := gen_random_uuid();
    insert into shifts (id, kind, date, opened_by, opened_at, opening, float_cents, shop_id)
      values (sh, case when i % 2 = 0 then 'day' else 'night' end, date '2027-01-01' + (i / 2), e, now() - make_interval(hours => 12 * (61 - i)), '{"outdoor":500,"castro":500}', 50000, 'willows');
    insert into sales (id, shift_id, at, by_staff, lines, payments)
      select gen_random_uuid(), sh, now(), e, '[{"productId":"outdoor","qty":1,"unitCents":2000},{"productId":"castro","qty":1,"unitCents":6000}]',
             '[{"method":"card","cents":8000}]' from generate_series(1, 150);
    update shifts set counts = '{"outdoor":350,"castro":350}', cash_counted_cents = 50000, card_slip_cents = 1200000, pin_out_by = e, pin_in_by = e,
      locked_at = now() - make_interval(hours => 12 * (60 - i)), sent_at = now() where id = sh;
  end loop;
  select count(*) into n from sales;
  t0 := clock_timestamp(); perform * from public.claim_due_notifications(now()); ms_claim := extract(epoch from clock_timestamp() - t0) * 1000;
  t0 := clock_timestamp(); perform * from private.shift_score(sh); ms_score := extract(epoch from clock_timestamp() - t0) * 1000;
  t0 := clock_timestamp(); perform count(*) from shifts s where private.shift_visible(s.id); ms_vis := extract(epoch from clock_timestamp() - t0) * 1000;
  raise exception 'STRESS: % sales in total; minute check % ms; one shift score % ms; visibility over all shifts % ms', n, round(ms_claim), round(ms_score), round(ms_vis);
end $$;
