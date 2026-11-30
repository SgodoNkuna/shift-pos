-- Not signed in = no access. Functions were executable by PUBLIC (Postgres default), so open_shift_owner told anyone with
-- the public key whose shift was open. Writes were already blocked by row rules; revoking them from anon is a second wall.
do $$
declare f record;
begin
  for f in select p.oid::regprocedure sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.prosecdef and has_function_privilege('anon', p.oid, 'execute') loop
    execute format('revoke execute on function %s from public, anon', f.sig);
    execute format('grant execute on function %s to authenticated', f.sig);
  end loop;
end $$;
revoke insert, update, delete on all tables in schema public from anon;
alter default privileges in schema public revoke insert, update, delete on tables from anon;
alter default privileges in schema public revoke execute on functions from public, anon;
