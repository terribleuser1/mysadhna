-- My Sadhna SQL38: tighten legacy RPC grants and pin remaining search paths.
-- Trigger functions are invoked by their triggers, not directly through RPC.
-- Legacy SQL account creation is retired; current registration uses the
-- create-counselee Edge Function and Supabase Auth Admin.

BEGIN;
ALTER FUNCTION public.get_auth_preacher_id()
  SET search_path = public, pg_temp;
ALTER FUNCTION public.admin_update_user_credentials(uuid,text,text)
  SET search_path = public, auth, extensions, pg_temp;
ALTER FUNCTION public.sync_profile_age_from_dob()
  SET search_path = public, pg_temp;
ALTER FUNCTION public.get_broadcast_tokens(text,uuid)
  SET search_path = public, pg_temp;
ALTER FUNCTION public.admin_create_counselee(text,text,text,uuid,text,text,text)
  SET search_path = public, auth, extensions, pg_temp;

REVOKE ALL ON FUNCTION public.my_sadhna_guard_profile_update()
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_mirror_donation_purpose_option()
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.sync_profile_email_from_auth()
  FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.admin_create_counselee(text,text,text,uuid,text,text,text)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.get_broadcast_tokens(text,uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_broadcast_tokens(text,uuid)
  TO service_role;

REVOKE ALL ON FUNCTION public.get_auth_preacher_id()
  FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.get_auth_preacher_id()
  TO authenticated;
REVOKE ALL ON FUNCTION public.admin_update_user_credentials(uuid,text,text)
  FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.admin_update_user_credentials(uuid,text,text)
  TO authenticated;
COMMIT;
NOTIFY pgrst, 'reload schema';

-- Verify mutable search_path flags and direct trigger/legacy grants separately
-- with the read-only release verification query after applying this file.
