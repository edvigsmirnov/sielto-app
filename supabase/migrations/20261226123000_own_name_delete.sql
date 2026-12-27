create policy own_delete on public.user_profiles for delete to authenticated
  using (user_id = (select private.my_user_id()));
grant delete on public.user_profiles to authenticated;
