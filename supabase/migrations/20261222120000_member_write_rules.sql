-- True while edits stamped `edited_at` may no longer change the period's
-- records: past the grace window and outside an unfreeze.
create function private.is_frozen(
  period public.budget_periods, edited_at timestamptz) returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  freezes_at timestamptz;
begin
  if period.end_date is null then
    return false;
  end if;
  select ((period.end_date + 15)::timestamp at time zone s.timezone)
    into freezes_at
    from public.spaces s where s.id = period.space_id;

  if edited_at < freezes_at and now() <= freezes_at + interval '7 days' then
    return false;
  end if;
  if period.unfrozen_until is not null
    and edited_at
      between period.unfrozen_until - interval '48 hours' and period.unfrozen_until
    and now() <= period.unfrozen_until + interval '7 days' then
    return false;
  end if;
  return true;
end
$$;
revoke execute on function private.is_frozen from public, anon, authenticated;

create or replace function private.freeze_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  period public.budget_periods;
  col text;
begin
  select * into period from public.budget_periods
    where id = old.budget_period_id and space_id = old.space_id;
  if period.id is null or not private.is_frozen(period, new.client_edited_at) then
    return new;
  end if;

  foreach col in array tg_argv loop
    if to_jsonb(new) -> col is distinct from to_jsonb(old) -> col then
      raise exception 'period_frozen' using detail = col;
    end if;
  end loop;
  if old.notes is not null
    and not starts_with(coalesce(new.notes, ''), old.notes) then
    raise exception 'period_frozen' using detail = 'notes';
  end if;
  return new;
end
$$;

-- A frozen record keeps its period and its Space: moving it out would lift the
-- freeze.
drop trigger sync_freeze_guard on public.payments;
drop trigger sync_freeze_guard on public.incomes;
create trigger sync_freeze_guard before update on public.payments
  for each row execute function private.freeze_guard(
    'amount', 'due_date', 'expense_type', 'is_paid', 'is_deleted',
    'budget_period_id', 'space_id');
create trigger sync_freeze_guard before update on public.incomes
  for each row execute function private.freeze_guard(
    'amount', 'expected_date', 'actual_date', 'is_paid', 'is_deleted',
    'budget_period_id', 'space_id');

-- A frozen period keeps its dates: clearing the end date would lift the
-- freeze of every record in it. Fires after stamp_sync, like freeze_guard.
create function private.period_freeze_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if (new.start_date is distinct from old.start_date
      or new.end_date is distinct from old.end_date)
      and private.is_frozen(old, new.client_edited_at) then
    raise exception 'period_frozen' using detail = 'dates';
  end if;
  return new;
end
$$;

create trigger sync_period_freeze_guard before update on public.budget_periods
  for each row execute function private.period_freeze_guard();

-- Only the owner reopens a period, for 48 hours and with a reason. A member's
-- edit keeps the period's own state: it may have been made before the
-- reopening arrived, and an error would leave it unsent for good.
create or replace function private.guard_unfreeze() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  was public.budget_periods;
begin
  if tg_op = 'UPDATE' then
    was := old;
  end if;
  if private.my_user_id() is null
      or (new.unfrozen_until is not distinct from was.unfrozen_until
        and new.unfreeze_reason is not distinct from was.unfreeze_reason) then
    return new;
  end if;
  if not exists (select 1 from public.spaces
      where id = new.space_id and owner_id = private.my_user_id()) then
    new.unfrozen_until := was.unfrozen_until;
    new.unfreeze_reason := was.unfreeze_reason;
    return new;
  end if;
  if new.unfrozen_until is not null and (
      new.unfrozen_until > now() + interval '48 hours 5 minutes'
      or length(trim(coalesce(new.unfreeze_reason, ''))) = 0) then
    raise exception 'bad_unfreeze';
  end if;
  return new;
end
$$;

drop trigger sync_unfreeze_guard on public.budget_periods;
create trigger sync_unfreeze_guard before insert or update on public.budget_periods
  for each row execute function private.guard_unfreeze();

-- Ids of generated periods and incomes can be calculated in advance. Unique
-- within a Space only, so nobody can take one from another Space.
alter table public.categories
  drop constraint categories_pkey, add primary key (id, space_id);
alter table public.budget_periods
  drop constraint budget_periods_pkey, add primary key (id, space_id);
alter table public.income_recurrence_rules
  drop constraint income_recurrence_rules_pkey, add primary key (id, space_id);
alter table public.incomes
  drop constraint incomes_pkey, add primary key (id, space_id);
alter table public.payments
  drop constraint payments_pkey, add primary key (id, space_id);

-- An answered code holds the sealed Recovery Key; the new device reads it
-- within minutes.
select cron.schedule(
  'device_link_codes_cleanup',
  '15 * * * *',
  $$delete from public.device_link_codes where expires_at < now() - interval '1 hour'$$
);

-- The app asks for the state of a code itself.
alter publication supabase_realtime drop table public.device_link_codes;
