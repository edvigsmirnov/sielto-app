-- Last write wins by the clamped client time; an older edit is skipped.
-- A row the app fills in by itself arrives stamped 2000-01-01 from every
-- device; the insert keeps that stamp, so other devices still see it as
-- filled in rather than as a member's edit.
create or replace function private.stamp_sync() returns trigger
language plpgsql set search_path = ''
as $$
begin
  new.server_received_at := now();
  if not (tg_op = 'INSERT'
      and new.client_edited_at = timestamptz '2000-01-01 00:00:00+00') then
    new.client_edited_at :=
      least(greatest(new.client_edited_at, now() - interval '30 days'), now());
  end if;
  new.last_modified_by := coalesce(private.my_user_id(), new.last_modified_by);
  if tg_op = 'UPDATE' and new.client_edited_at < old.client_edited_at then
    return null;
  end if;
  return new;
end
$$;
