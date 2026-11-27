-- My Sadhna V7: server-only account creation, broadcast-token access, and scoped notice feed.
-- Deploy the create-counselee and send-push-notification Edge Functions before applying this file.
-- This intentionally revokes the old SQL account-creation RPC: Auth users must be created
-- through Supabase Auth Admin inside the create-counselee Edge Function, never by INSERT into auth.users.

BEGIN;

-- Revoke client execution on every existing overload of the old RPC and its helper.
DO $block$
DECLARE
  fn record;
BEGIN
  FOR fn IN
    SELECT p.oid::regprocedure AS signature
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN ('admin_create_counselee', 'admin_create_counselee_impl')
  LOOP
    EXECUTE format(
      'REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated, service_role',
      fn.signature
    );
  END LOOP;
END;
$block$;

-- Device FCM tokens are server-only. The Edge Function queries profile tokens
-- using its server key; a browser/mobile client must never receive the token list.
REVOKE ALL ON FUNCTION public.get_broadcast_tokens(text, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_broadcast_tokens(text, uuid) FROM anon;
REVOKE ALL ON FUNCTION public.get_broadcast_tokens(text, uuid) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.get_broadcast_tokens(text, uuid) TO service_role;

-- Authenticated notice feed. A caller receives only notices addressed to their role/circle.
CREATE OR REPLACE FUNCTION public.get_user_notification_feed()
RETURNS TABLE(
  id uuid,
  title text,
  body text,
  sender_name text,
  created_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_role text;
  v_preacher_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  SELECT p.role::text, p.preacher_id
    INTO v_role, v_preacher_id
  FROM public.profiles p
  WHERE p.id = auth.uid();

  IF v_role IS NULL THEN
    RAISE EXCEPTION 'Profile not found.' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    nb.id,
    nb.title::text,
    nb.body::text,
    COALESCE(sender.full_name::text, 'My Sadhna')::text,
    nb.created_at
  FROM public.notification_broadcasts nb
  LEFT JOIN public.profiles sender ON sender.id = nb.sender_id
  WHERE
    nb.sender_id = auth.uid()
    OR v_role IN ('admin', 'super_admin')
    OR nb.target_group = 'all'
    OR (nb.target_group = 'all_preachers' AND v_role = 'preacher')
    OR (nb.target_group = 'all_counsellees' AND v_role = 'counselee')
    OR (
      nb.target_group IN ('specific_preacher_counsellees', 'my_counsellees')
      AND v_role = 'counselee'
      AND v_preacher_id = nb.target_preacher_id
    )
  ORDER BY nb.created_at DESC
  LIMIT 50;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_user_notification_feed() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_user_notification_feed() FROM anon;
GRANT EXECUTE ON FUNCTION public.get_user_notification_feed() TO authenticated;

-- Do not let clients choose p_user_id for a SECURITY DEFINER aggregate. Revoke the
-- parameterized RPC from clients and expose a no-argument wrapper that always derives
-- the requested user from auth.uid(). The wrapper executes the existing aggregate as
-- its owner and returns the existing row as JSON without changing its calculation.
REVOKE ALL ON FUNCTION public.get_personal_sadhana_summary(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_personal_sadhana_summary(uuid) FROM anon;
REVOKE ALL ON FUNCTION public.get_personal_sadhana_summary(uuid) FROM authenticated;

CREATE OR REPLACE FUNCTION public.get_my_personal_sadhana_summary()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_summary jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  SELECT to_jsonb(s)
    INTO v_summary
  FROM public.get_personal_sadhana_summary(auth.uid()) AS s
  LIMIT 1;

  IF v_summary ? 'get_personal_sadhana_summary' THEN
    v_summary := v_summary -> 'get_personal_sadhana_summary';
  END IF;

  RETURN COALESCE(v_summary, '{}'::jsonb);
END;
$function$;

REVOKE ALL ON FUNCTION public.get_my_personal_sadhana_summary() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_my_personal_sadhana_summary() FROM anon;
GRANT EXECUTE ON FUNCTION public.get_my_personal_sadhana_summary() TO authenticated;

COMMIT;
NOTIFY pgrst, 'reload schema';
