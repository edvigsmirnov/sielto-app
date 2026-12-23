-- One generator makes both kinds of codes.
create or replace function public.create_device_link_code() returns text
language plpgsql security definer set search_path = ''
as $$
declare
  code text := private.new_code();
  me uuid := private.my_user_id();
begin
  if me is null then
    raise exception 'not_registered';
  end if;
  delete from public.device_link_codes
  where owner_auth_uid = auth.uid() and status <> 'allowed';
  insert into public.device_link_codes (user_id, owner_auth_uid, code_hash, expires_at)
  values (me, auth.uid(), private.code_hash(code), now() + interval '5 minutes');
  return code;
end
$$;
