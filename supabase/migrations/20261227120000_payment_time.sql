-- When an expense was marked as paid: a Flow balance set later already holds
-- it. An app without this column leaves it out, so unpaid clears it here, and
-- a payment such an app marks again counts by its date.
alter table public.payments
  add column paid_at timestamptz
    constraint paid_at_range check (paid_at between '1900-01-01Z' and '2199-12-31Z');

create function private.clear_paid_at() returns trigger
language plpgsql set search_path = ''
as $$
begin
  if not new.is_paid then
    new.paid_at := null;
  end if;
  return new;
end
$$;

create trigger clear_paid_at before insert or update on public.payments
  for each row execute function private.clear_paid_at();
