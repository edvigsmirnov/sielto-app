-- PostgreSQL also takes 'infinity' and years before Christ, which the app
-- cannot read: one such row would stop the sync of every member.
alter table public.spaces
  add constraint created_at_range check (created_at between '1900-01-01Z' and '2199-12-31Z'),
  add constraint manual_balance_updated_at_range
    check (manual_balance_updated_at between '1900-01-01Z' and '2199-12-31Z');
alter table public.categories
  add constraint created_at_range check (created_at between '1900-01-01Z' and '2199-12-31Z');
alter table public.budget_periods
  add constraint created_at_range check (created_at between '1900-01-01Z' and '2199-12-31Z'),
  add constraint unfrozen_until_range
    check (unfrozen_until between '1900-01-01Z' and '2199-12-31Z');
alter table public.income_recurrence_rules
  add constraint created_at_range check (created_at between '1900-01-01Z' and '2199-12-31Z');
alter table public.incomes
  add constraint created_at_range check (created_at between '1900-01-01Z' and '2199-12-31Z');
alter table public.payments
  add constraint created_at_range check (created_at between '1900-01-01Z' and '2199-12-31Z');
