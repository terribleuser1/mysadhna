-- My Sadhna follow-up migration (additive; does not delete user or sadhana data).
-- Run only after reviewing it in Supabase SQL Editor.

-- Keep profiles.email synchronized after Supabase confirms an auth email change.
CREATE OR REPLACE FUNCTION public.sync_profile_email_from_auth()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.email IS DISTINCT FROM OLD.email THEN
    UPDATE public.profiles
       SET email = NEW.email,
           updated_at = now()
     WHERE id = NEW.id;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_email_changed_sync_profile ON auth.users;
CREATE TRIGGER on_auth_user_email_changed_sync_profile
AFTER UPDATE OF email ON auth.users
FOR EACH ROW
EXECUTE FUNCTION public.sync_profile_email_from_auth();

NOTIFY pgrst, 'reload schema';
