-- Managers (and the boss) may take over and close a shift left open without asking; it is logged and the boss is told.
do $$
declare src text := pg_get_functiondef('private.guard_shift_update()'::regprocedure);
begin
  src := replace(src, 'and my_staff_id() is not null and not is_boss()
     and new.pin_out_by = new.pin_in_by and new.pin_out_by <> old.opened_by
     and not exists', 'and my_staff_id() is not null and not is_lead()
     and new.pin_out_by = new.pin_in_by and new.pin_out_by <> old.opened_by
     and not exists');
  src := replace(src, '  return new;
end', '  if new.locked_at is not null and old.locked_at is null and new.pin_out_by = new.pin_in_by and new.pin_out_by <> old.opened_by then
    insert into audit (by_staff, action, ref) values (new.pin_out_by, ''takeover_close'', new.id::text);
    insert into private.messages (staff_id, title, body)
    select b.id, ''Shift taken over'', coalesce((select name from staff where id = new.pin_out_by), ''?'') || '' closed '' || shift_text(new)
      || '' for '' || coalesce((select name from staff where id = old.opened_by), ''?'') || '', who did not close it. Counted alone.''
    from staff b where b.active and b.role = ''boss'';
  end if;
  return new;
end');
  execute src;
end $$;
