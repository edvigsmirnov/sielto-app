begin;
select plan(2);

select set_eq($$ select schemaname || '.' || tablename from pg_publication_tables
  where pubname = 'supabase_realtime' $$,
  array['public.spaces', 'public.categories', 'public.budget_periods',
    'public.income_recurrence_rules', 'public.incomes', 'public.payments'],
  'only the tables the app listens to send live updates');

select results_eq($$ select pubinsert, pubupdate, pubdelete, pubtruncate
  from pg_publication where pubname = 'supabase_realtime' $$,
  $$ values (true, true, false, false) $$,
  'deletions, which no access rule limits, send none');

select * from finish();
rollback;
