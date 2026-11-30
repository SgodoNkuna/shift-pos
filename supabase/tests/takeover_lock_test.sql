-- Take-over needs the boss's OK: closing someone else's shift alone is refused until the boss allows it. Rolls back.
do $$
declare a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); bo uuid := gen_random_uuid(); sa uuid; sb uuid; sbo uuid; sh uuid := gen_random_uuid(); rid uuid; r text := ''; n int;
begin
  insert into auth.users (id, email, aud, role) values (a,'ta@test.local','authenticated','authenticated'), (b,'tb@test.local','authenticated','authenticated'), (bo,'tbo@test.local','authenticated','authenticated');
  insert into shops (id, name, short) values ('t_shop2','Test','T');
  insert into staff (user_id,name,role,shop_id) values (a,'Left early','employee','t_shop2') returning id into sa;
  insert into staff (user_id,name,role,shop_id) values (b,'Next one','employee','t_shop2') returning id into sb;
  insert into staff (user_id,name,role,shop_id) values (bo,'Test boss','boss','t_shop2') returning id into sbo;
  insert into shifts (id, kind, date, opened_by, opened_at, opening, shop_id) values (sh,'day','2026-11-29',sa,now(),'{}','t_shop2');
  -- next person
  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role','authenticated')::text, true); execute 'set local role authenticated';
  r := r || ' join=' || (public.join_open_shift('t_shop2') = sh);
  begin update shifts set counts='{}', cash_counted_cents=0, card_slip_cents=0, pin_out_by=sb, pin_in_by=sb, locked_at=now() where id = sh; r := r || ' lock_without_ok=allowed(BAD)';
  exception when others then r := r || ' lock_without_ok=refused'; end;
  rid := public.request_takeover('t_shop2'); r := r || ' status=' || public.my_takeover_status('t_shop2');
  begin perform public.decide_takeover(rid, true); r := r || ' employee_can_allow=yes(BAD)'; exception when others then r := r || ' employee_can_allow=no'; end;
  execute 'reset role';
  r := r || ' boss_told=' || (select count(*) from private.messages where staff_id = sbo and sent_at is null);
  -- boss
  perform set_config('request.jwt.claims', json_build_object('sub', bo, 'role','authenticated')::text, true); execute 'set local role authenticated';
  r := r || ' boss_sees=' || (select count(*) from takeover_requests where id = rid) || ' decide=' || public.decide_takeover(rid, true);
  execute 'reset role';
  -- next person again
  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role','authenticated')::text, true); execute 'set local role authenticated';
  r := r || ' status=' || public.my_takeover_status('t_shop2');
  update shifts set counts='{}', cash_counted_cents=0, card_slip_cents=0, pin_out_by=sb, pin_in_by=sb, locked_at=now() where id = sh;
  get diagnostics n = row_count; r := r || ' lock_after_ok=' || n;
  execute 'reset role';
  raise exception 'TAKEOVER OK TEST:% | expect join=true lock_without_ok=refused status=waiting employee_can_allow=no boss_told=1 boss_sees=1 decide=allowed status=allowed lock_after_ok=1', r;
end $$;
