-- Take-over nudge: a shift left open 45+ min past closing tells the next scheduled person (or the shop's staff). Rolls back.
do $$
declare a uuid; b uuid; c uuid; sh uuid := gen_random_uuid(); n int; n2 int; who text; report text := '';
begin
  insert into shops (id, name, short) values ('t_shop', 'Test shop', 'Test');
  insert into staff (name, role, shop_id) values ('T Opener','employee','t_shop') returning id into a;
  insert into staff (name, role, shop_id) values ('T Next','employee','t_shop') returning id into b;
  insert into staff (name, role, shop_id) values ('T Other','employee','t_shop') returning id into c;
  insert into shifts (id, kind, date, opened_by, opened_at, opening, shop_id) values (sh, 'day', '2026-11-29', a, '2026-11-29 06:00+00', '{}', 't_shop');
  -- 20:30 SAST: too early.
  select count(*) into n from private.takeover_nudges('2026-11-29 18:30+00') x where x.tag = 'takeover-' || sh;
  report := report || ' early=' || n;
  -- 20:50 SAST, nobody scheduled: both other staff of the shop, not the opener.
  select count(*), string_agg((select name from staff where id = x.staff_id), ',' order by 1) into n, who from private.takeover_nudges('2026-11-29 18:50+00') x where x.tag = 'takeover-' || sh;
  report := report || ' noroster=' || n || '(' || who || ')';
  select count(*) into n2 from private.takeover_nudges('2026-11-29 19:50+00') x where x.tag = 'takeover-' || sh;
  report := report || ' once=' || n2;
  -- With a schedule: only the scheduled person.
  update shifts set takeover_nudged_at = null where id = sh;
  insert into roster (shop_id, date, kind, staff_id) values ('t_shop', '2026-11-29', 'night', b);
  select count(*), string_agg((select name from staff where id = x.staff_id), ',') into n, who from private.takeover_nudges('2026-11-29 18:50+00') x where x.tag = 'takeover-' || sh;
  report := report || ' roster=' || n || '(' || who || ')';
  raise exception 'TAKEOVER TEST:%  expect early=0 noroster=2(T Next,T Other) once=0 roster=1(T Next)', report;
end $$;
