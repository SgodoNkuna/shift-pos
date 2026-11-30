-- An employee who was not on a shift takes it over: joins it, then locks it alone (self-handover). Rolls back.
do $$
declare a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); sa uuid; sb uuid; sh uuid := gen_random_uuid(); r text := ''; n int;
begin
  insert into auth.users (id, email, aud, role) values (a,'ta@test.local','authenticated','authenticated'), (b,'tb@test.local','authenticated','authenticated');
  insert into shops (id, name, short) values ('t_shop2','Test','T');
  insert into staff (user_id,name,role,shop_id) values (a,'Left early','employee','t_shop2') returning id into sa;
  insert into staff (user_id,name,role,shop_id) values (b,'Next one','employee','t_shop2') returning id into sb;
  insert into shifts (id, kind, date, opened_by, opened_at, opening, shop_id) values (sh,'day','2026-11-29',sa,now(),'{}','t_shop2');
  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role','authenticated')::text, true);
  execute 'set local role authenticated';
  r := r || ' join=' || coalesce(public.join_open_shift('t_shop2')::text = sh::text, false);
  update shifts set counts='{}', cash_counted_cents=0, card_slip_cents=0, pin_out_by=sb, pin_in_by=sb, locked_at=now() where id = sh;
  get diagnostics n = row_count;
  r := r || ' locked=' || n;
  execute 'reset role';
  raise exception 'TAKEOVER LOCK TEST:% (expect join=true locked=1)', r;
end $$;
