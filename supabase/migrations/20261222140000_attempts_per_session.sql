-- Wrong codes back off per first X-Forwarded-For entry and per session: a
-- client may set that header itself, so the entry alone is not a limit.
create function private.attempt_keys(prefix text) returns text[]
language sql stable set search_path = ''
as $$
  select array[
    prefix || coalesce(split_part(
      current_setting('request.headers', true)::json ->> 'x-forwarded-for', ',', 1),
      'unknown'),
    prefix || 'session:' || coalesce(auth.uid()::text, 'none')]
$$;

-- Three wrong codes are free, then the wait starts at 5 s and doubles up to
-- an hour.
create function private.attempts_blocked(keys text[]) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from private.link_attempts
    where ip = any (keys) and failures >= 3 and now() < last_failure
      + least(interval '5 seconds' * 2 ^ (failures - 3), interval '1 hour'))
$$;

create function private.attempt_failed(keys text[]) returns void
language sql security definer set search_path = ''
as $$
  insert into private.link_attempts (ip, failures, last_failure)
  select k, 1, now() from unnest(keys) as k
  on conflict (ip) do update
    set failures = link_attempts.failures + 1, last_failure = now()
$$;

revoke execute on function private.attempt_keys, private.attempts_blocked,
  private.attempt_failed from public, anon, authenticated;

create or replace function public.link_device_by_code(
  p_code text,
  p_device_id uuid,
  p_ephemeral_pubkey text,
  p_display_name text default null
) returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  keys text[] := private.attempt_keys('');
  link public.device_link_codes;
begin
  if auth.uid() is null then
    raise exception 'not_signed_in';
  end if;
  if exists (select 1 from public.user_devices where auth_uid = auth.uid()) then
    raise exception 'session_registered_to_another_user';
  end if;
  if private.attempts_blocked(keys) then
    raise exception 'too_many_attempts';
  end if;

  select * into link from public.device_link_codes
  where code_hash = private.code_hash(p_code)
    and expires_at > now() and status = 'open'
  for update;
  if not found then
    perform private.attempt_failed(keys);
    return null;
  end if;

  delete from private.link_attempts where ip = any (keys);
  update public.device_link_codes
  set linked_auth_uid = auth.uid(), ephemeral_pubkey = p_ephemeral_pubkey,
      claimant_device_id = p_device_id, claimant_name = left(p_display_name, 60),
      claimed_at = now(), status = 'claimed'
  where id = link.id;
  return true;
end
$$;

create or replace function public.join_space_by_token(p_code text) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := private.my_user_id();
  keys text[] := private.attempt_keys('invite:');
  invite public.space_invites;
begin
  if me is null then
    raise exception 'not_registered';
  end if;
  if private.attempts_blocked(keys) then
    raise exception 'too_many_attempts';
  end if;

  select * into invite from public.space_invites
  where token_hash = private.code_hash(p_code) and expires_at > now()
  for update;
  if not found then
    perform private.attempt_failed(keys);
    return null;
  end if;

  delete from private.link_attempts where ip = any (keys);
  if not exists (select 1 from public.space_members
      where space_id = invite.space_id and user_id = me) then
    if not private.has_room(invite.space_id) then
      raise exception 'space_full';
    end if;
    insert into public.space_members (space_id, user_id)
    values (invite.space_id, me);
  end if;
  delete from public.space_invites where id = invite.id;
  return invite.space_id;
end
$$;
