begin;
select plan(9);

insert into auth.users (id) values
  ('00000000-0000-4000-a000-00000000000a'),
  ('00000000-0000-4000-a000-00000000000b');
insert into user_devices (auth_uid, user_id, device_id) values
  ('00000000-0000-4000-a000-00000000000a', '11111111-1111-4111-8111-111111111111',
   'dddddddd-dddd-4ddd-8ddd-00000000000a'),
  ('00000000-0000-4000-a000-00000000000b', '22222222-2222-4222-8222-222222222222',
   'dddddddd-dddd-4ddd-8ddd-00000000000b');
insert into spaces
  (id, title, space_type, budget_mode, owner_id, timezone, currency_code,
   created_at, client_edited_at)
values
  ('33333333-3333-4333-8333-333333333331', 'Family', 'family', 'incomeDriven',
   '11111111-1111-4111-8111-111111111111', 'UTC', 'EUR', now(), now()),
  ('33333333-3333-4333-8333-333333333332', 'Own', 'personal', 'incomeDriven',
   '22222222-2222-4222-8222-222222222222', 'UTC', 'EUR', now(), now());
insert into space_members (space_id, user_id) values
  ('33333333-3333-4333-8333-333333333331', '22222222-2222-4222-8222-222222222222');
insert into budget_periods
  (id, space_id, period_type, start_date, end_date, unfrozen_until, unfreeze_reason,
   created_at, client_edited_at)
values
  ('a0000000-0000-4000-8000-000000000001', '33333333-3333-4333-8333-333333333331',
   'incomeDriven', current_date - 90, current_date - 61, null, null,
   now(), now() - interval '1 day'),
  ('a0000000-0000-4000-8000-000000000002', '33333333-3333-4333-8333-333333333331',
   'incomeDriven', current_date - 60, current_date - 31, now() + interval '40 hours',
   'Missed the rent', now(), now() - interval '2 hours');
insert into payments
  (id, space_id, budget_period_id, title, amount, due_date, expense_type,
   created_at, client_edited_at)
values ('b0000000-0000-4000-8000-000000000001', '33333333-3333-4333-8333-333333333331',
  'a0000000-0000-4000-8000-000000000001', 'Rent', '1200', current_date - 70,
  'mandatory', now(), now() - interval '1 day');

create function pg_temp.act_as(auth_uid text) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', auth_uid, 'role', 'authenticated')::text, true);
$$;
set local role authenticated;
select pg_temp.act_as('00000000-0000-4000-a000-00000000000b');

select throws_ok($$ update payments set budget_period_id = null, client_edited_at = now() $$,
  'P0001', 'period_frozen', 'a frozen payment cannot leave its period');
select throws_ok($$ update payments set budget_period_id = null,
  space_id = '33333333-3333-4333-8333-333333333332', client_edited_at = now() $$,
  'P0001', 'period_frozen', 'a frozen payment cannot leave its Space');
select throws_ok($$ update budget_periods set end_date = null, client_edited_at = now()
  where id = 'a0000000-0000-4000-8000-000000000001' $$,
  'P0001', 'period_frozen', 'a frozen period keeps its dates');

update budget_periods set budget_target = '500', unfrozen_until = null,
  unfreeze_reason = null, client_edited_at = now() - interval '1 hour'
  where id = 'a0000000-0000-4000-8000-000000000002';
select results_eq($$ select budget_target::numeric, unfreeze_reason from budget_periods
  where id = 'a0000000-0000-4000-8000-000000000002' $$,
  $$ values (500::numeric, 'Missed the rent') $$,
  'a member edit made before the reopening arrived is kept, and so is the reopening');

insert into budget_periods (id, space_id, period_type, start_date, end_date,
  unfrozen_until, unfreeze_reason, created_at, client_edited_at)
values ('a0000000-0000-4000-8000-000000000003', '33333333-3333-4333-8333-333333333331',
  'incomeDriven', current_date - 120, current_date - 91, now() + interval '1 year',
  'mine', now(), now());
select is((select unfrozen_until from budget_periods
  where id = 'a0000000-0000-4000-8000-000000000003'), null,
  'a member cannot add a period that is already reopened');

insert into budget_periods (id, space_id, period_type, start_date, end_date,
  created_at, client_edited_at)
values ('a0000000-0000-4000-8000-000000000009', '33333333-3333-4333-8333-333333333332',
  'incomeDriven', current_date + 300, current_date + 329, now(), now());
select pg_temp.act_as('00000000-0000-4000-a000-00000000000a');
insert into budget_periods (id, space_id, period_type, start_date, end_date,
  created_at, client_edited_at)
values ('a0000000-0000-4000-8000-000000000009', '33333333-3333-4333-8333-333333333331',
  'incomeDriven', current_date + 300, current_date + 329, now(), now())
on conflict do nothing;
select is((select count(*)::int from budget_periods
  where id = 'a0000000-0000-4000-8000-000000000009'), 1,
  'an id used in another Space is still free in this one');
select throws_ok($$ insert into budget_periods (id, space_id, period_type, start_date,
  end_date, unfrozen_until, unfreeze_reason, created_at, client_edited_at)
  values ('a0000000-0000-4000-8000-000000000004', '33333333-3333-4333-8333-333333333331',
  'incomeDriven', current_date - 150, current_date - 121, now() + interval '1 year',
  'mine', now(), now()) $$,
  'P0001', 'bad_unfreeze', 'the 48 hours also hold for a period the owner adds');

reset role;
insert into device_link_codes (user_id, owner_auth_uid, code_hash, expires_at, status)
values
  ('11111111-1111-4111-8111-111111111111', '00000000-0000-4000-a000-00000000000a',
   'old', now() - interval '2 hours', 'allowed'),
  ('11111111-1111-4111-8111-111111111111', '00000000-0000-4000-a000-00000000000a',
   'fresh', now() + interval '1 minute', 'allowed');
select isnt((select command from cron.job where jobname = 'device_link_codes_cleanup'),
  null, 'answered link codes have a clean-up');
do $$ begin
  execute (select command from cron.job where jobname = 'device_link_codes_cleanup');
end $$;
select results_eq($$ select code_hash::text from device_link_codes
  where user_id = '11111111-1111-4111-8111-111111111111' $$,
  $$ values ('fresh') $$, 'the clean-up removes the old sealed key only');

select * from finish();
rollback;
