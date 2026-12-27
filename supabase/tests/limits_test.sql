begin;
select plan(15);

select lives_ok(
  $$ select '123456789012345.12345678'::public.money $$,
  'the largest amount passes'
);
select throws_ok(
  $$ select ('1' || repeat('0', 15))::public.money $$,
  '23514', null, 'sixteen whole digits are refused'
);
select lives_ok(
  $$ insert into public.user_profiles (user_id, nickname, client_edited_at)
     values ('00000000-0000-4000-a000-0000000000a1', repeat('a', 40), now()) $$,
  'a 40-character name passes'
);
select throws_ok(
  $$ insert into public.user_profiles (user_id, nickname, client_edited_at)
     values ('00000000-0000-4000-a000-0000000000a2', repeat('a', 41), now()) $$,
  '23514', null, 'a 41-character name is refused'
);
select throws_ok(
  $$ update public.user_profiles set nickname = repeat('a', 41)
     where user_id = '00000000-0000-4000-a000-0000000000a1' $$,
  '23514', null, 'and cannot be grown later'
);

select throws_ok(
  $$ insert into public.budget_periods (id, space_id, period_type, start_date, created_at, client_edited_at)
     values ('00000000-0000-4000-a000-0000000000b1', '00000000-0000-4000-a000-0000000000b2',
       'continuous', '12000-01-01', now(), now()) $$,
  '23514', null, 'a date past 2199 is refused'
);
select throws_ok(
  $$ insert into public.budget_periods (id, space_id, period_type, start_date, created_at, client_edited_at)
     values ('00000000-0000-4000-a000-0000000000b1', '00000000-0000-4000-a000-0000000000b2',
       'continuous', '2026-01-01', 'infinity', now()) $$,
  '23514', null, 'a creation time without end is refused'
);
select throws_ok(
  $$ insert into public.budget_periods (id, space_id, period_type, start_date, created_at, client_edited_at)
     values ('00000000-0000-4000-a000-0000000000b1', '00000000-0000-4000-a000-0000000000b2',
       'continuous', '2026-01-01', '0044-03-15 BC', now()) $$,
  '23514', null, 'and one before Christ too'
);
select is_empty(
  $$ select r.relname, c.attname from pg_publication_rel p
     join pg_publication b on b.oid = p.prpubid and b.pubname = 'supabase_realtime'
     join pg_class r on r.oid = p.prrelid
     join pg_attribute c on c.attrelid = r.oid
     where c.atttypid = 'timestamptz'::regtype
       and c.attname not in ('client_edited_at', 'server_received_at')
       and not exists (select 1 from pg_constraint k
         where k.conrelid = c.attrelid and k.contype = 'c'
           and k.conkey = array[c.attnum]) $$,
  'every other time in a synced table has a range'
);

insert into public.spaces
  (id, title, space_type, budget_mode, owner_id, timezone, currency_code,
   created_at, client_edited_at)
values ('00000000-0000-4000-a000-0000000000b2', 'Home', 'personal', 'flow',
  '00000000-0000-4000-a000-0000000000a1', 'UTC', 'EUR', now(), now());
create function pg_temp.add_category(title text) returns void language sql as $$
  insert into public.categories (id, space_id, title, created_at, client_edited_at)
  values (gen_random_uuid(), '00000000-0000-4000-a000-0000000000b2', title, now(), now());
$$;
create function pg_temp.add_expense(title text, edited timestamptz) returns timestamptz
language sql as $$
  insert into public.payments
    (id, space_id, title, amount, due_date, expense_type, created_at, client_edited_at)
  values (gen_random_uuid(), '00000000-0000-4000-a000-0000000000b2', title, '1',
    '2026-01-01', 'variable', now(), edited)
  returning client_edited_at;
$$;
select throws_ok($$ select pg_temp.add_category(' ') $$, '23514', null,
  'a category needs a title');
select throws_ok($$ select pg_temp.add_category(repeat('a', 101)) $$, '23514', null,
  'a category title of 101 characters is refused');
select lives_ok($$ select pg_temp.add_expense(repeat('a', 100), now()) $$,
  'an expense title of 100 characters passes');
select throws_ok($$ select pg_temp.add_expense(repeat('a', 101), now()) $$, '23514', null,
  'an expense title of 101 characters is refused');
select is(pg_temp.add_expense('Rent', now() - interval '29 days'), now() - interval '29 days',
  'an edit made offline 29 days ago keeps its time');
select is(pg_temp.add_expense('Rent', now() - interval '5 years'), now() - interval '30 days',
  'an older edit time counts as 30 days ago');

select * from finish();
rollback;
