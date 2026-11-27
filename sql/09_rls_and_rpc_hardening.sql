-- My Sadhna Phase 1B: corrected RLS and RPC permissions.
-- Run only AFTER deploying the two corrected Edge Functions in this patch.
-- This intentionally removes old permissive policies on the covered tables;
-- PostgreSQL combines permissive policies with OR, so leaving old policies
-- active would keep the broad access grants in place.

BEGIN;

-- A preacher's assigned circle is profiles.preacher_id (preachers.id), NOT auth.uid().
CREATE OR REPLACE FUNCTION public.my_sadhna_is_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles p
    WHERE p.id = auth.uid()
      AND p.role::text IN ('admin', 'super_admin')
  );
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_is_super_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles p
    WHERE p.id = auth.uid()
      AND p.role::text = 'super_admin'
  );
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_current_preacher_circle_id()
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT p.preacher_id
  FROM public.profiles p
  WHERE p.id = auth.uid()
    AND p.role::text = 'preacher'
  LIMIT 1;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_can_view_profile(p_target_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT
    auth.uid() IS NOT NULL
    AND p_target_user_id IS NOT NULL
    AND (
      p_target_user_id = auth.uid()
      OR public.my_sadhna_is_admin()
      OR EXISTS (
        SELECT 1
        FROM public.profiles target
        WHERE target.id = p_target_user_id
          AND target.role::text = 'counselee'
          AND target.preacher_id = public.my_sadhna_current_preacher_circle_id()
          AND public.my_sadhna_current_preacher_circle_id() IS NOT NULL
      )
    );
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_is_admin() FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.my_sadhna_is_super_admin() FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.my_sadhna_current_preacher_circle_id() FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.my_sadhna_can_view_profile(uuid) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.my_sadhna_is_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_is_super_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_current_preacher_circle_id() TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_view_profile(uuid) TO authenticated;

-- Remove every old policy from the covered tables before installing the scoped set.
DO $block$
DECLARE
  pol record;
BEGIN
  FOR pol IN
    SELECT schemaname, tablename, policyname
    FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename IN (
        'profiles',
        'sadhana_entries',
        'notification_broadcasts',
        'announcements',
        'counselor_notes',
        'preachers'
      )
  LOOP
    EXECUTE format(
      'DROP POLICY IF EXISTS %I ON %I.%I',
      pol.policyname,
      pol.schemaname,
      pol.tablename
    );
  END LOOP;
END;
$block$;

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sadhana_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notification_broadcasts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.announcements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.counselor_notes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.preachers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sadhana_audit_logs ENABLE ROW LEVEL SECURITY;

-- PROFILES
-- A devotee can see/update only their own row. A preacher can read only
-- counselees assigned to that preacher's actual circle. Admins can read/update all.
CREATE POLICY my_sadhna_profiles_select_scoped
ON public.profiles
FOR SELECT TO authenticated
USING (public.my_sadhna_can_view_profile(id));

CREATE POLICY my_sadhna_profiles_insert_self
ON public.profiles
FOR INSERT TO authenticated
WITH CHECK (
  id = auth.uid()
  AND role::text = 'counselee'
  AND (
    preacher_id IS NULL
    OR EXISTS (
      SELECT 1 FROM public.preachers pr
      WHERE pr.id = profiles.preacher_id
        AND pr.is_active = true
    )
  )
);

CREATE POLICY my_sadhna_profiles_update_self
ON public.profiles
FOR UPDATE TO authenticated
USING (id = auth.uid())
WITH CHECK (id = auth.uid());

CREATE POLICY my_sadhna_profiles_update_admin
ON public.profiles
FOR UPDATE TO authenticated
USING (public.my_sadhna_is_admin())
WITH CHECK (public.my_sadhna_is_admin());

CREATE POLICY my_sadhna_profiles_delete_super_admin
ON public.profiles
FOR DELETE TO authenticated
USING (public.my_sadhna_is_super_admin());

-- Prevent self-service role/approval changes and prevent profile email from
-- drifting away from the authenticated Auth account. A counselee can select
-- an active circle during onboarding/profile completion; staff roles cannot.
CREATE OR REPLACE FUNCTION public.my_sadhna_guard_profile_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF TG_OP = 'INSERT'
     AND auth.uid() IS NOT NULL
     AND NEW.id = auth.uid() THEN
    NEW.role := 'counselee'::public.user_role;
    NEW.is_approved := true;
    IF NEW.preacher_id IS NOT NULL AND NOT EXISTS (
      SELECT 1
      FROM public.preachers pr
      WHERE pr.id = NEW.preacher_id
        AND pr.is_active = true
    ) THEN
      RAISE EXCEPTION 'Choose an active preacher circle.'
        USING ERRCODE = '23503';
    END IF;
  END IF;

  IF TG_OP = 'UPDATE' AND auth.uid() IS NOT NULL THEN
    IF (NEW.role IS DISTINCT FROM OLD.role
        OR NEW.is_approved IS DISTINCT FROM OLD.is_approved)
       AND NOT public.my_sadhna_is_super_admin() THEN
      RAISE EXCEPTION 'Only Super Admin can change user roles or approval status.'
        USING ERRCODE = '42501';
    END IF;

    IF (NEW.id IS DISTINCT FROM OLD.id
        OR NEW.created_at IS DISTINCT FROM OLD.created_at)
       AND NOT public.my_sadhna_is_super_admin() THEN
      RAISE EXCEPTION 'Only Super Admin can change account identity timestamps.'
        USING ERRCODE = '42501';
    END IF;

    IF NEW.email IS DISTINCT FROM OLD.email
       AND NOT public.my_sadhna_is_super_admin()
       AND NOT EXISTS (
         SELECT 1
         FROM auth.users au
         WHERE au.id = NEW.id
           AND lower(au.email) = lower(NEW.email)
       ) THEN
      RAISE EXCEPTION 'Change the Auth email first; profile email is synchronized automatically.'
        USING ERRCODE = '42501';
    END IF;

    IF NEW.preacher_id IS DISTINCT FROM OLD.preacher_id
       AND NOT public.my_sadhna_is_super_admin() THEN
      IF OLD.role::text <> 'counselee' THEN
        RAISE EXCEPTION 'Only counselees can change their assigned preacher.'
          USING ERRCODE = '42501';
      END IF;
      IF NEW.preacher_id IS NOT NULL AND NOT EXISTS (
        SELECT 1
        FROM public.preachers pr
        WHERE pr.id = NEW.preacher_id
          AND pr.is_active = true
      ) THEN
        RAISE EXCEPTION 'Choose an active preacher circle.'
          USING ERRCODE = '23503';
      END IF;
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS my_sadhna_guard_profile_update ON public.profiles;
CREATE TRIGGER my_sadhna_guard_profile_update
BEFORE INSERT OR UPDATE ON public.profiles
FOR EACH ROW
EXECUTE FUNCTION public.my_sadhna_guard_profile_update();

-- SADHANA ENTRIES
-- Devotees own their own entries. Their assigned preacher receives read-only
-- access. Admins can manage entries for support and development corrections.
CREATE POLICY my_sadhna_entries_select_scoped
ON public.sadhana_entries
FOR SELECT TO authenticated
USING (
  user_id = auth.uid()
  OR public.my_sadhna_is_admin()
  OR EXISTS (
    SELECT 1
    FROM public.profiles target
    WHERE target.id = sadhana_entries.user_id
      AND target.role::text = 'counselee'
      AND target.preacher_id = public.my_sadhna_current_preacher_circle_id()
      AND public.my_sadhna_current_preacher_circle_id() IS NOT NULL
  )
);

CREATE POLICY my_sadhna_entries_insert_self
ON public.sadhana_entries
FOR INSERT TO authenticated
WITH CHECK (user_id = auth.uid());

CREATE POLICY my_sadhna_entries_update_self_or_admin
ON public.sadhana_entries
FOR UPDATE TO authenticated
USING (user_id = auth.uid() OR public.my_sadhna_is_admin())
WITH CHECK (user_id = auth.uid() OR public.my_sadhna_is_admin());

CREATE POLICY my_sadhna_entries_delete_self_or_admin
ON public.sadhana_entries
FOR DELETE TO authenticated
USING (user_id = auth.uid() OR public.my_sadhna_is_admin());

-- NOTIFICATION HISTORY: the sender, administrators, and the addressed audience
-- may read. Only server-side Edge Functions insert broadcast rows.
CREATE POLICY my_sadhna_broadcasts_select_recipients
ON public.notification_broadcasts
FOR SELECT TO authenticated
USING (
  sender_id = auth.uid()
  OR public.my_sadhna_is_admin()
  OR EXISTS (
    SELECT 1
    FROM public.profiles viewer
    WHERE viewer.id = auth.uid()
      AND (
        target_group = 'all'
        OR (target_group = 'all_preachers' AND viewer.role::text = 'preacher')
        OR (target_group = 'all_counsellees' AND viewer.role::text = 'counselee')
        OR (
          target_group IN ('specific_preacher_counsellees', 'my_counsellees')
          AND viewer.role::text = 'counselee'
          AND viewer.preacher_id = target_preacher_id
        )
      )
  )
);
-- No INSERT/UPDATE/DELETE policy: send-push-notification uses the server key.

-- ANNOUNCEMENTS: active notices are public-read; only admins can manage them.
CREATE POLICY my_sadhna_announcements_active_read
ON public.announcements
FOR SELECT TO anon, authenticated
USING (is_active = true);

CREATE POLICY my_sadhna_announcements_admin_manage
ON public.announcements
FOR ALL TO authenticated
USING (public.my_sadhna_is_admin())
WITH CHECK (public.my_sadhna_is_admin());

-- COUNSELOR NOTES: preacher_id is the AUTH USER ID of the note's author,
-- while the devotee's circle is resolved from profiles.preacher_id.
CREATE POLICY my_sadhna_notes_select_scoped
ON public.counselor_notes
FOR SELECT TO authenticated
USING (
  devotee_id = auth.uid()
  OR public.my_sadhna_is_admin()
  OR (
    preacher_id = auth.uid()
    AND EXISTS (
      SELECT 1
      FROM public.profiles devotee
      WHERE devotee.id = counselor_notes.devotee_id
        AND devotee.role::text = 'counselee'
        AND devotee.preacher_id = public.my_sadhna_current_preacher_circle_id()
        AND public.my_sadhna_current_preacher_circle_id() IS NOT NULL
    )
  )
);

CREATE POLICY my_sadhna_notes_insert_scoped
ON public.counselor_notes
FOR INSERT TO authenticated
WITH CHECK (
  public.my_sadhna_is_admin()
  OR (
    preacher_id = auth.uid()
    AND EXISTS (
      SELECT 1
      FROM public.profiles devotee
      WHERE devotee.id = counselor_notes.devotee_id
        AND devotee.role::text = 'counselee'
        AND devotee.preacher_id = public.my_sadhna_current_preacher_circle_id()
        AND public.my_sadhna_current_preacher_circle_id() IS NOT NULL
    )
  )
);

CREATE POLICY my_sadhna_notes_update_scoped
ON public.counselor_notes
FOR UPDATE TO authenticated
USING (
  public.my_sadhna_is_admin()
  OR (
    preacher_id = auth.uid()
    AND EXISTS (
      SELECT 1 FROM public.profiles devotee
      WHERE devotee.id = counselor_notes.devotee_id
        AND devotee.preacher_id = public.my_sadhna_current_preacher_circle_id()
        AND public.my_sadhna_current_preacher_circle_id() IS NOT NULL
    )
  )
)
WITH CHECK (
  public.my_sadhna_is_admin()
  OR (
    preacher_id = auth.uid()
    AND EXISTS (
      SELECT 1 FROM public.profiles devotee
      WHERE devotee.id = counselor_notes.devotee_id
        AND devotee.preacher_id = public.my_sadhna_current_preacher_circle_id()
        AND public.my_sadhna_current_preacher_circle_id() IS NOT NULL
    )
  )
);

CREATE POLICY my_sadhna_notes_delete_scoped
ON public.counselor_notes
FOR DELETE TO authenticated
USING (
  public.my_sadhna_is_admin()
  OR (
    preacher_id = auth.uid()
    AND EXISTS (
      SELECT 1 FROM public.profiles devotee
      WHERE devotee.id = counselor_notes.devotee_id
        AND devotee.preacher_id = public.my_sadhna_current_preacher_circle_id()
        AND public.my_sadhna_current_preacher_circle_id() IS NOT NULL
    )
  )
);

-- PREACHER DIRECTORY: circle labels and active status are public-read; admins manage.
CREATE POLICY my_sadhna_preachers_read
ON public.preachers
FOR SELECT TO anon, authenticated
USING (true);

CREATE POLICY my_sadhna_preachers_admin_manage
ON public.preachers
FOR ALL TO authenticated
USING (public.my_sadhna_is_admin())
WITH CHECK (public.my_sadhna_is_admin());

-- The app's current client calls this no-argument wrapper. It binds the user ID
-- to auth.uid() and prevents callers from requesting another devotee's totals.
REVOKE ALL ON FUNCTION public.get_personal_sadhana_summary(uuid) FROM PUBLIC, anon, authenticated, service_role;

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
    RAISE EXCEPTION 'Authentication required.'
      USING ERRCODE = '42501';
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

REVOKE ALL ON FUNCTION public.get_my_personal_sadhana_summary() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_personal_sadhana_summary() TO authenticated;

-- Scope the notice feed to the caller's actual audience. The return signature
-- stays unchanged, so the Flutter client does not need a UI change.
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
  v_preacher_circle_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.'
      USING ERRCODE = '42501';
  END IF;

  SELECT p.role::text, p.preacher_id
    INTO v_role, v_preacher_circle_id
  FROM public.profiles p
  WHERE p.id = auth.uid();

  IF v_role IS NULL THEN
    RAISE EXCEPTION 'Profile not found.'
      USING ERRCODE = '42501';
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
      AND v_preacher_circle_id = nb.target_preacher_id
    )
  ORDER BY nb.created_at DESC
  LIMIT 50;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_user_notification_feed() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_user_notification_feed() TO authenticated;

-- Server-only token retrieval. The corrected Edge Function reads tokens with
-- the service key, not through a client-callable SECURITY DEFINER RPC.
REVOKE ALL ON FUNCTION public.get_broadcast_tokens(text, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_broadcast_tokens(text, uuid) TO service_role;

-- Retire the legacy SQL account-creation RPC. The current app uses the
-- create-counselee Edge Function and Supabase Auth Admin API instead.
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

-- Functions used by authenticated staff remain available only to authenticated
-- sessions; anonymous clients get no execute permission.
REVOKE ALL ON FUNCTION public.get_auth_preacher_id() FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.get_auth_preacher_id() TO authenticated;

REVOKE ALL ON FUNCTION public.admin_update_user_credentials(uuid, text, text) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.admin_update_user_credentials(uuid, text, text) TO authenticated;

REVOKE ALL ON FUNCTION public.admin_update_user_email(uuid, text) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.admin_update_user_email(uuid, text) TO authenticated;

COMMIT;

NOTIFY pgrst, 'reload schema';

-- Post-cutover policy inventory. Confirm no old broad policies remain on the
-- covered tables; app_config intentionally retains its public-read policy.
SELECT schemaname, tablename, policyname, cmd, roles, qual, with_check
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename IN (
    'profiles', 'sadhana_entries', 'notification_broadcasts',
    'announcements', 'counselor_notes', 'preachers'
  )
ORDER BY tablename, policyname;

SELECT
  proname,
  has_function_privilege('anon', oid, 'EXECUTE') AS anon_can_execute,
  has_function_privilege('authenticated', oid, 'EXECUTE') AS authenticated_can_execute,
  has_function_privilege('service_role', oid, 'EXECUTE') AS service_role_can_execute
FROM pg_proc
JOIN pg_namespace n ON n.oid = pg_proc.pronamespace
WHERE n.nspname = 'public'
  AND proname IN (
    'get_user_notification_feed',
    'get_broadcast_tokens',
    'get_my_personal_sadhana_summary',
    'admin_create_counselee'
  )
ORDER BY proname;
