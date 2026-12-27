begin;
select plan(19);

-- Edvig owns the Space with two devices, Tatiana is a member, the third user
-- is a stranger, and the last sign-in has no user yet.
insert into auth.users (id) values
  ('00000000-0000-4000-a000-00000000000a'),
  ('00000000-0000-4000-a000-0000000000a2'),
  ('00000000-0000-4000-a000-00000000000b'),
  ('00000000-0000-4000-a000-00000000000c'),
  ('00000000-0000-4000-a000-00000000000d');
insert into user_devices (auth_uid, user_id, device_id, last_seen) values
  ('00000000-0000-4000-a000-00000000000a', '11111111-1111-4111-8111-111111111111',
   'dddddddd-dddd-4ddd-8ddd-00000000000a', now()),
  ('00000000-0000-4000-a000-0000000000a2', '11111111-1111-4111-8111-111111111111',
   'dddddddd-dddd-4ddd-8ddd-0000000000a2', now() - interval '100 days'),
  ('00000000-0000-4000-a000-00000000000b', '22222222-2222-4222-8222-222222222222',
   'dddddddd-dddd-4ddd-8ddd-00000000000b', now()),
  ('00000000-0000-4000-a000-00000000000c', '33333333-3333-4333-8333-333333333333',
   'dddddddd-dddd-4ddd-8ddd-00000000000c', now());
insert into spaces
  (id, title, space_type, budget_mode, owner_id, timezone, currency_code,
   max_members, created_at, client_edited_at)
values ('44444444-4444-4444-8444-444444444444', 'Family', 'family', 'flow',
  '11111111-1111-4111-8111-111111111111', 'UTC', 'EUR', 3, now(), now());
insert into space_members (space_id, user_id) values
  ('44444444-4444-4444-8444-444444444444', '22222222-2222-4222-8222-222222222222');
insert into user_profiles (user_id, nickname, client_edited_at) values
  ('11111111-1111-4111-8111-111111111111', 'Edvig', now());
insert into member_local_labels
  (space_id, viewer_user_id, target_user_id, local_name, client_edited_at)
values ('44444444-4444-4444-8444-444444444444',
  '11111111-1111-4111-8111-111111111111',
  '22222222-2222-4222-8222-222222222222', 'Tanya', now());

create function pg_temp.act_as(auth_uid text) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', auth_uid, 'role', 'authenticated')::text, true);
$$;
create table pg_temp.codes (name text primary key, code text);
grant all on pg_temp.codes to authenticated;
create table pg_temp.links (id uuid);
grant all on pg_temp.links to authenticated;

-- Names, labels and activity.
set local role authenticated;
select pg_temp.act_as('00000000-0000-4000-a000-00000000000b');
select is((select nickname from user_profiles
  where user_id = '11111111-1111-4111-8111-111111111111'), 'Edvig',
  'a member sees the name of a fellow member');
select is_empty($$ select 1 from member_local_labels $$,
  'but not the private label that member gave them');
select is((select last_seen from member_activity('44444444-4444-4444-8444-444444444444')
  where user_id = '11111111-1111-4111-8111-111111111111'), now(),
  'activity is that of the device seen last');
delete from user_profiles;
select is((select count(*)::int from user_profiles), 1,
  'a member cannot delete the name of another');
select pg_temp.act_as('00000000-0000-4000-a000-00000000000c');
select is_empty($$ select 1 from user_profiles
  where user_id = '11111111-1111-4111-8111-111111111111' $$,
  'a stranger does not see the name');

-- The Space belongs to its owner.
select pg_temp.act_as('00000000-0000-4000-a000-00000000000b');
delete from spaces where id = '44444444-4444-4444-8444-444444444444';
select isnt_empty($$ select 1 from spaces
  where id = '44444444-4444-4444-8444-444444444444' $$,
  'a member cannot delete the Space');
select pg_temp.act_as('00000000-0000-4000-a000-00000000000a');
select throws_ok($$ select transfer_ownership('44444444-4444-4444-8444-444444444444',
  '33333333-3333-4333-8333-333333333333') $$,
  'P0001', 'not_a_member', 'the Space is never handed to a stranger');

-- Invites: the last free place is gone before the second code is used.
insert into pg_temp.codes values
  ('expired', create_space_invite('44444444-4444-4444-8444-444444444444'));
reset role;
update space_invites set expires_at = now() - interval '1 second'
  where space_id = '44444444-4444-4444-8444-444444444444';
set local role authenticated;
insert into pg_temp.codes values
  ('full', create_space_invite('44444444-4444-4444-8444-444444444444'));
reset role;
update spaces set max_members = 2
  where id = '44444444-4444-4444-8444-444444444444';
set local role authenticated;
select pg_temp.act_as('00000000-0000-4000-a000-00000000000c');
select throws_ok($$ select join_space_by_token(
  (select code from pg_temp.codes where name = 'full')) $$,
  'P0001', 'space_full', 'an open invite does not get past the member limit');
select is(join_space_by_token((select code from pg_temp.codes where name = 'expired')),
  null, 'an expired invite joins nothing');
select is(join_space_by_token('WRONG234'), null, 'a second failure is answered');
select is(join_space_by_token('WRONG345'), null, 'and a third');
select throws_ok($$ select join_space_by_token('WRONG456') $$,
  'P0001', 'too_many_attempts', 'then guessing has to wait');
select is_empty($$ select 1 from spaces $$, 'and the stranger is still outside');

-- A device waits for the owner of the code, for five minutes.
select pg_temp.act_as('00000000-0000-4000-a000-00000000000a');
insert into pg_temp.codes values ('device', create_device_link_code());
select pg_temp.act_as('00000000-0000-4000-a000-00000000000d');
select link_device_by_code((select code from pg_temp.codes where name = 'device'),
  'dddddddd-dddd-4ddd-8ddd-00000000000d', 'pubkey-d');
reset role;
insert into pg_temp.links select id from device_link_codes
  where owner_auth_uid = '00000000-0000-4000-a000-00000000000a';
set local role authenticated;
select pg_temp.act_as('00000000-0000-4000-a000-00000000000b');
select is(answer_device_link((select id from pg_temp.links), true, 'sealed'), false,
  'another user cannot answer for the owner');
reset role;
update device_link_codes set claimed_at = now() - interval '6 minutes'
  where id = (select id from pg_temp.links);
set local role authenticated;
select pg_temp.act_as('00000000-0000-4000-a000-00000000000a');
select is(answer_device_link((select id from pg_temp.links), true, 'sealed'), false,
  'the owner''s answer comes too late after five minutes');

reset role;
select is_empty($$ select 1 from user_devices
  where auth_uid = '00000000-0000-4000-a000-00000000000d' $$,
  'and the device joined nobody');

select private.unlink_stale_devices();
select isnt_empty($$ select 1 from user_devices
  where auth_uid = '00000000-0000-4000-a000-0000000000a2' $$,
  'a device unused for 100 days stays linked');

set local role authenticated;
select pg_temp.act_as('00000000-0000-4000-a000-00000000000b');
select delete_cloud_data();
reset role;
select is_empty($$ select 1 from member_local_labels
  where space_id = '44444444-4444-4444-8444-444444444444' $$,
  'deleting the cloud data also deletes what others called this user');

set local role authenticated;
select pg_temp.act_as('00000000-0000-4000-a000-00000000000a');
delete from user_profiles;
select is_empty($$ select 1 from user_profiles $$, 'everyone can delete their own name');
reset role;

select * from finish();
rollback;
