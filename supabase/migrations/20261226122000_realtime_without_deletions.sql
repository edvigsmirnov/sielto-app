-- Live updates check the access rules for added and changed rows only: a
-- deletion would reach every connected app. The app marks deleted entries as
-- changed rows and looks for removed Spaces by itself.
alter publication supabase_realtime set (publish = 'insert, update');
