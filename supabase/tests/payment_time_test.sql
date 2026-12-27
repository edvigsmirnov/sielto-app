begin;
select plan(4);

insert into spaces
  (id, title, space_type, budget_mode, owner_id, timezone, currency_code,
   created_at, client_edited_at)
values
  ('33333333-3333-4333-8333-333333333333', 'Home', 'personal', 'flow',
   '11111111-1111-4111-8111-111111111111', 'UTC', 'EUR', now(), now());
insert into payments
  (id, space_id, title, amount, due_date, expense_type, is_paid, paid_at,
   created_at, client_edited_at)
values
  ('b0000000-0000-4000-8000-000000000001', '33333333-3333-4333-8333-333333333333',
   'Rent', '400', current_date, 'mandatory', true, '2026-03-10T12:00:00Z',
   now(), now() - interval '1 hour'),
  ('b0000000-0000-4000-8000-000000000002', '33333333-3333-4333-8333-333333333333',
   'Phone', '50', current_date, 'mandatory', false, '2026-03-10T12:00:00Z',
   now(), now() - interval '1 hour');

select is((select paid_at from payments where id = 'b0000000-0000-4000-8000-000000000001'),
  '2026-03-10T12:00:00Z'::timestamptz, 'a paid expense keeps the time of payment');
select is((select paid_at from payments where id = 'b0000000-0000-4000-8000-000000000002'), null,
  'an unpaid expense has none');

-- As an app without the column does it.
update payments set is_paid = false, client_edited_at = now() where id = 'b0000000-0000-4000-8000-000000000001';
select is((select paid_at from payments where id = 'b0000000-0000-4000-8000-000000000001'), null,
  'marking it as unpaid clears the time');

select throws_ok($$ update payments set is_paid = true, paid_at = 'infinity',
  client_edited_at = now() + interval '1 second' where id = 'b0000000-0000-4000-8000-000000000001' $$,
  '23514', null, 'a time that the app cannot read is refused');

select * from finish();
rollback;
