-- A Space with a higher number than an app knows stops syncing in that app,
-- so only the creator may change it.
create function private.guard_min_schema_version() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if private.my_user_id() is not null
      and old.owner_id <> private.my_user_id() then
    new.min_schema_version := old.min_schema_version;
  end if;
  return new;
end
$$;
revoke execute on function private.guard_min_schema_version
  from public, anon, authenticated;

create trigger sync_min_schema_version before update on public.spaces
  for each row execute function private.guard_min_schema_version();
