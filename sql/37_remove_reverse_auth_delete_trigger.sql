-- My Sadhna SQL37: Auth deletion is the source of truth for profile cleanup.
-- The previous AFTER DELETE trigger on profiles attempted to DELETE auth.users
-- from inside a profile deletion. This reverses the FK lifecycle and makes
-- safe Auth Admin deletion/rollback difficult. profiles.id already references
-- auth.users(id) ON DELETE CASCADE, so Auth Admin deletion removes the profile.

BEGIN;
DROP TRIGGER IF EXISTS on_profile_deleted ON public.profiles;
REVOKE ALL ON FUNCTION public.handle_profile_deleted()
  FROM PUBLIC, anon, authenticated;
COMMIT;

DO $verify$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM pg_trigger t
    JOIN pg_class c ON c.oid = t.tgrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname = 'profiles'
      AND t.tgname = 'on_profile_deleted'
      AND NOT t.tgisinternal
  ) THEN
    RAISE EXCEPTION 'SQL37 verification failed: reverse Auth deletion trigger remains.';
  END IF;
  IF has_function_privilege('anon', 'public.handle_profile_deleted()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.handle_profile_deleted()', 'EXECUTE') THEN
    RAISE EXCEPTION 'SQL37 verification failed: direct execution remains granted.';
  END IF;
END;
$verify$;
