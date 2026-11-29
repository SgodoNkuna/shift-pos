-- Two shops stay apart. Runs in one block that always ends by raising, so nothing is kept.
do $$
declare
  w uuid := gen_random_uuid(); r uuid := gen_random_uuid(); r2 uuid := gen_random_uuid(); m uuid := gen_random_uuid();
  sw uuid; sr uuid; sr2 uuid; sm uuid;
  shw uuid := gen_random_uuid(); shr uuid := gen_random_uuid();
  report text := ''; passed int := 0; failed int := 0; n bigint; ok boolean; c record;
begin
  insert into auth.users (id, email, aud, role) values (w,'w@t.local','authenticated','authenticated'),(r,'r@t.local','authenticated','authenticated'),
    (r2,'r2@t.local','authenticated','authenticated'),(m,'m@t.local','authenticated','authenticated');
  insert into public.staff (user_id,name,role,shop_id) values (w,'Willows Emp','employee','willows') returning id into sw;
  insert into public.staff (user_id,name,role,shop_id) values (r,'Rocklands Emp','employee','rocklands') returning id into sr;
  insert into public.staff (user_id,name,role,shop_id) values (r2,'Rocklands Emp 2','employee','rocklands') returning id into sr2;
  insert into public.staff (user_id,name,role,shop_id) values (m,'Chain Manager','manager','willows') returning id into sm;
  update settings set value = 'false' where key = 'multi_seller';
  for c in select * from (values
    (1,'Rocklands opens a shift while Willows has one open', 'r', format($q$insert into shifts (id,kind,date,opened_by,opened_at,opening,float_cents,shop_id) values (%L,'day','2030-01-01',%L,now(),'{}',0,'rocklands')$q$, shr, sr), 'ok'),
    (2,'a second Rocklands shift is refused', 'r2', format($q$insert into shifts (id,kind,date,opened_by,opened_at,opening,float_cents,shop_id) values (gen_random_uuid(),'day','2030-01-01',%L,now(),'{}',0,'rocklands')$q$, sr2), 'deny'),
    (3,'a second Willows shift is still refused', 'w', format($q$insert into shifts (id,kind,date,opened_by,opened_at,opening,float_cents,shop_id) values (gen_random_uuid(),'day','2030-01-01',%L,now(),'{}',0,'willows')$q$, sw), 'deny'),
    (4,'Rocklands employee cannot see any Willows shift', 'r2', $q$select count(*) from shifts where shop_id = 'willows'$q$, 'n=0'),
    (5,'Rocklands employee 2 is told who has the Rocklands shift', 'r2', $q$select count(*) from (select public.open_shift_owner() o) x where o = 'Rocklands Emp'$q$, 'n=1'),
    (6,'joining puts Rocklands employee 2 on the Rocklands shift', 'r2', format($q$select count(*) from (select public.join_open_shift() j) x where j = %L$q$, shr), 'n=1'),
    (7,'the manager sees both shops open shifts', 'm', $q$select count(distinct shop_id) from shifts where locked_at is null$q$, 'n=2'),
    (8,'the manager can ask about the Rocklands shift', 'm', $q$select count(*) from (select public.open_shift_owner('rocklands') o) x where o = 'Rocklands Emp'$q$, 'n=1'),
    (9,'an employee cannot change shop prices', 'r', $q$insert into shop_products (shop_id,product_id,price_cents) values ('rocklands','outdoor',1)$q$, 'deny'),
    (10,'a manager can set a Rocklands price', 'm', $q$insert into shop_products (shop_id,product_id,price_cents) values ('rocklands','outdoor',2500)$q$, 'ok')
  ) as t(no,label,who,sql,expect) order by no
  loop
    execute 'reset role';
    perform set_config('request.jwt.claims', json_build_object('sub', case c.who when 'w' then w when 'r' then r when 'r2' then r2 else m end, 'role','authenticated')::text, true);
    execute 'set local role authenticated';
    begin
      if c.expect like 'n=%' then execute c.sql into n; ok := n = substr(c.expect,3)::bigint;
      else execute c.sql; get diagnostics n = row_count; ok := (c.expect = 'ok') = (n > 0); end if;
    exception when others then ok := c.expect = 'deny';
    end;
    if ok then passed := passed + 1; else failed := failed + 1; report := report || ' FAIL#' || c.no || ' ' || c.label || ';'; end if;
  end loop;
  execute 'reset role';
  raise exception 'SHOP TESTS: % passed, % failed.%', passed, failed, report;
end $$;
