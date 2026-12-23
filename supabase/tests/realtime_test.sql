begin;
select plan(1);

select set_eq($$ select schemaname || '.' || tablename from pg_publication_tables
  where pubname = 'supabase_realtime' $$,
  array['public.spaces', 'public.categories', 'public.budget_periods',
    'public.income_recurrence_rules', 'public.incomes', 'public.payments'],
  'only the tables the app listens to send live updates');

select * from finish();
rollback;
