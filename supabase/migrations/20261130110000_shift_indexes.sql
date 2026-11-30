-- Keep shift lists fast as months of shifts build up (stress test: 9,000 sales, 70 shifts).
create index if not exists shifts_shop_locked on public.shifts (shop_id, locked_at desc) where locked_at is not null;
create index if not exists shifts_date_idx on public.shifts (date);
