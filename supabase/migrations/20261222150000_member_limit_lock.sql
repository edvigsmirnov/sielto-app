-- Two people joining at once both counted the members before either was
-- added, so the Space went over its limit. Locking the Space row makes the
-- second count wait until the first join commits. Callers check the room in
-- the same transaction as the insert, so the lock lasts until it is done.
create or replace function private.has_room(p_space_id uuid) returns boolean
language plpgsql volatile security definer set search_path = ''
as $$
declare
  room boolean;
begin
  perform 1 from public.spaces where id = p_space_id for no key update;
  select s.max_members is null
      or (select count(*) from public.space_members m where m.space_id = s.id)
        < s.max_members
    into room
  from public.spaces s where s.id = p_space_id;
  return room;
end
$$;
