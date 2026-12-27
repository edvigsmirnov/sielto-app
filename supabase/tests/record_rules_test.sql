begin;
select plan(12);

insert into auth.users (id) values ('00000000-0000-4000-a000-00000000000a');
insert into user_devices (auth_uid, user_id, device_id) values
  ('00000000-0000-4000-a000-00000000000a', '11111111-1111-4111-8111-111111111111',
   'dddddddd-dddd-4ddd-8ddd-00000000000a');
insert into spaces
  (id, title, space_type, budget_mode, owner_id, timezone, currency_code,
   created_at, client_edited_at)
values
  ('33333333-3333-4333-8333-333333333333', 'Home', 'personal', 'incomeDriven',
   '11111111-1111-4111-8111-111111111111', 'UTC', 'EUR', now(), now()),
  ('44444444-4444-4444-8444-444444444444', 'Trip', 'trip', 'budget',
   '11111111-1111-4111-8111-111111111111', 'UTC', 'EUR', now(), now());

-- The first period closed ten days ago, the second long ago and was open again
-- until eight days ago. The third belongs to the other Space.
insert into budget_periods
  (id, space_id, period_type, start_date, end_date, unfrozen_until, created_at,
   client_edited_at)
values
  ('a0000000-0000-4000-8000-000000000001', '33333333-3333-4333-8333-333333333333',
   'incomeDriven', current_date - 55, current_date - 25, null, now(),
   now() - interval '20 days'),
  ('a0000000-0000-4000-8000-000000000002', '33333333-3333-4333-8333-333333333333',
   'incomeDriven', current_date - 120, current_date - 90,
   now() - interval '8 days', now(), now() - interval '20 days'),
  ('a0000000-0000-4000-8000-000000000003', '44444444-4444-4444-8444-444444444444',
   'continuous', current_date - 10, null, null, now(), now());
insert into payments
  (id, space_id, budget_period_id, title, amount, due_date, expense_type,
   created_at, client_edited_at)
values
  ('b0000000-0000-4000-8000-000000000001', '33333333-3333-4333-8333-333333333333',
   'a0000000-0000-4000-8000-000000000001', 'Rent', '1200', current_date - 25,
   'mandatory', now(), now() - interval '20 days'),
  ('b0000000-0000-4000-8000-000000000002', '33333333-3333-4333-8333-333333333333',
   'a0000000-0000-4000-8000-000000000002', 'Rent', '1200', current_date - 25,
   'mandatory', now(), now() - interval '20 days');
insert into incomes
  (id, space_id, budget_period_id, title, amount, expected_date, created_at,
   client_edited_at)
values
  ('c0000000-0000-4000-8000-000000000001', '33333333-3333-4333-8333-333333333333',
   'a0000000-0000-4000-8000-000000000001', 'Salary', '3000', current_date - 25,
   now(), now() - interval '20 days');

create function pg_temp.act_as(auth_uid text) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', auth_uid, 'role', 'authenticated')::text, true);
$$;
set local role authenticated;
select pg_temp.act_as('00000000-0000-4000-a000-00000000000a');

-- Closed periods.
select throws_ok($$ update payments set amount = '1',
  client_edited_at = now() - interval '12 days'
  where id = 'b0000000-0000-4000-8000-000000000001' $$,
  'P0001', 'period_frozen',
  'an edit made in time is refused when it arrives a week after the closing');
select throws_ok($$ update payments set amount = '1',
  client_edited_at = now() - interval '9 days'
  where id = 'b0000000-0000-4000-8000-000000000002' $$,
  'P0001', 'period_frozen',
  'so is one made while the period was open again');
select throws_ok($$ update incomes set amount = '1', client_edited_at = now()
  where id = 'c0000000-0000-4000-8000-000000000001' $$,
  'P0001', 'period_frozen', 'an income of a closed period keeps its amount');
select throws_ok($$ update budget_periods
  set unfrozen_until = now() + interval '50 hours', unfreeze_reason = 'Missed',
    client_edited_at = now()
  where id = 'a0000000-0000-4000-8000-000000000001' $$,
  'P0001', 'bad_unfreeze', 'a period opens again for 48 hours, not for 50');

-- What a record may hold.
select throws_ok($$ insert into income_recurrence_rules
  (id, space_id, title, amount, schedule_type, fixed_day, created_at,
   client_edited_at)
  values (gen_random_uuid(), '33333333-3333-4333-8333-333333333333', 'Salary',
   '0', 'fixedDate', 5, now(), now()) $$,
  '23514', null, 'a regular income of zero is refused');
select throws_ok($$ insert into incomes
  (id, space_id, title, expected_date, notes, created_at, client_edited_at)
  values (gen_random_uuid(), '33333333-3333-4333-8333-333333333333', 'Salary',
   current_date, repeat('a', 5001), now(), now()) $$,
  '23514', null, 'an income note of 5001 characters is refused');
select throws_ok($$ insert into incomes
  (id, space_id, budget_period_id, title, expected_date, created_at,
   client_edited_at)
  values (gen_random_uuid(), '33333333-3333-4333-8333-333333333333',
   'a0000000-0000-4000-8000-000000000003', 'Salary', current_date, now(), now()) $$,
  '23503', null, 'an income cannot point to a period of another Space');
select throws_ok($$ insert into payments
  (id, space_id, title, amount, due_date, expense_type, created_at,
   client_edited_at)
  values (gen_random_uuid(), '33333333-3333-4333-8333-333333333333', 'Rent',
   '1', '2200-01-01', 'mandatory', now(), now()) $$,
  '23514', null, 'an expense past 2199 is refused');

-- Nightly jobs.
reset role;
select private.retention();
select is((select count(*)::int from payments
  where space_id = '33333333-3333-4333-8333-333333333333'), 2,
  'an expense 25 days old stays on the server');
select is((select count(*)::int from incomes
  where space_id = '33333333-3333-4333-8333-333333333333'), 1,
  'and so does an income');

insert into private.link_attempts (attempt_key, failures, last_failure) values
  ('192.0.2.1', 1, now() - interval '25 hours'),
  ('192.0.2.2', 1, now() - interval '23 hours');
do $$ begin
  execute (select command from cron.job where jobname = 'link_attempts_cleanup');
end $$;
select is((select array_agg(attempt_key) from private.link_attempts
    where attempt_key like '192.0.2.%'),
  array['192.0.2.2'], 'the address of a failed attempt is deleted after a day');
select is((select schedule from cron.job where jobname = 'link_attempts_cleanup'),
  '45 3 * * *', 'every night');

select * from finish();
rollback;
