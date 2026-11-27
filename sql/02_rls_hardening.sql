-- My Sadhna V7 RLS hardening.
-- Run after deploying create-counselee and send-push-notification Edge Functions,
-- and after applying sql/01_function_permissions_and_feed.sql.
-- This migration intentionally replaces policies on the listed tables so that an
-- old permissive policy cannot continue to grant broad access through PostgreSQL's
-- permissive-policy OR behavior.

BEGIN;

CREATE OR REPLACE FUNCTION public.my_sadhna_is_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.id = auth.uid() AND p.role::text IN ('admin', 'super_admin')
  );
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_can_view_profile(p_target_user_id uuid)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_role text;
BEGIN
  IF auth.uid() IS NULL OR p_target_user_id IS NULL THEN
    RETURN false;
  END IF;
  IF p_target_user_id = auth.uid() OR public.my_sadhna_is_admin() THEN
    RETURN true;
  END IF;
  SELECT p.role::text INTO v_role FROM public.profiles p WHERE p.id = auth.uid();
  IF v_role = 'preacher' THEN
    RETURN EXISTS (
      SELECT 1 FROM public.profiles target
      WHERE target.id = p_target_user_id AND target.preacher_id = auth.uid()
    );
  END IF;
  RETURN false;
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_is_admin() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.my_sadhna_is_admin() FROM anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_is_admin() TO authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_can_view_profile(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.my_sadhna_can_view_profile(uuid) FROM anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_view_profile(uuid) TO authenticated;

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sadhana_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notification_broadcasts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.announcements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.counselor_notes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.preachers ENABLE ROW LEVEL SECURITY;

-- Remove every previous policy on these tables before defining the scoped policy set.
DO $block$
DECLARE
  pol record;
BEGIN
  FOR pol IN
    SELECT schemaname, tablename, policyname
    FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename IN (
        'profiles', 'sadhana_entries', 'notification_broadcasts',
        'announcements', 'counselor_notes', 'preachers'
      )
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON %I.%I', pol.policyname, pol.schemaname, pol.tablename);
  END LOOP;
END;
$block$;

-- PROFILES: users see themselves; preachers see only their assigned counselees;
-- administrators see/manage all profiles. Profile creation is always tied to auth.uid().
CREATE POLICY "my_sadhna_profiles_select_scoped"
ON public.profiles FOR SELECT TO authenticated
USING (public.my_sadhna_can_view_profile(id));

CREATE POLICY "my_sadhna_profiles_insert_self"
ON public.profiles FOR INSERT TO authenticated
WITH CHECK (id = auth.uid());

CREATE POLICY "my_sadhna_profiles_update_self"
ON public.profiles FOR UPDATE TO authenticated
USING (id = auth.uid())
WITH CHECK (id = auth.uid());

CREATE POLICY "my_sadhna_profiles_admin_all"
ON public.profiles FOR ALL TO authenticated
USING (public.my_sadhna_is_admin())
WITH CHECK (public.my_sadhna_is_admin());

-- SADHANA: devotee owns write access; assigned preacher is read-only; admins manage all.
CREATE POLICY "my_sadhna_entries_select_scoped"
ON public.sadhana_entries FOR SELECT TO authenticated
USING (
  user_id = auth.uid()
  OR public.my_sadhna_is_admin()
  OR EXISTS (
    SELECT 1 FROM public.profiles target
    WHERE target.id = sadhana_entries.user_id AND target.preacher_id = auth.uid()
  )
);

CREATE POLICY "my_sadhna_entries_insert_self"
ON public.sadhana_entries FOR INSERT TO authenticated
WITH CHECK (user_id = auth.uid());

CREATE POLICY "my_sadhna_entries_update_self"
ON public.sadhana_entries FOR UPDATE TO authenticated
USING (user_id = auth.uid())
WITH CHECK (user_id = auth.uid());

CREATE POLICY "my_sadhna_entries_admin_all"
ON public.sadhana_entries FOR ALL TO authenticated
USING (public.my_sadhna_is_admin())
WITH CHECK (public.my_sadhna_is_admin());

-- BROADCAST LOGS: sender/admin/target audience can read. Inserts are server-only.
CREATE POLICY "my_sadhna_broadcasts_select_recipients"
ON public.notification_broadcasts FOR SELECT TO authenticated
USING (
  sender_id = auth.uid()
  OR public.my_sadhna_is_admin()
  OR EXISTS (
    SELECT 1 FROM public.profiles viewer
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
-- No authenticated INSERT/UPDATE/DELETE policy: send-push-notification uses the server key.

-- ANNOUNCEMENTS: active announcements are public-read; only admins can manage them.
CREATE POLICY "my_sadhna_announcements_active_read"
ON public.announcements FOR SELECT TO anon, authenticated
USING (is_active = true);

CREATE POLICY "my_sadhna_announcements_admin_all"
ON public.announcements FOR ALL TO authenticated
USING (public.my_sadhna_is_admin())
WITH CHECK (public.my_sadhna_is_admin());

-- COUNSELOR NOTES: devotee reads own notes; assigned preacher manages that devotee's notes.
CREATE POLICY "my_sadhna_notes_read_scoped"
ON public.counselor_notes FOR SELECT TO authenticated
USING (
  devotee_id = auth.uid()
  OR public.my_sadhna_is_admin()
  OR (preacher_id = auth.uid() AND public.my_sadhna_can_view_profile(devotee_id))
);

CREATE POLICY "my_sadhna_notes_preacher_admin_manage"
ON public.counselor_notes FOR ALL TO authenticated
USING (
  public.my_sadhna_is_admin()
  OR (preacher_id = auth.uid() AND public.my_sadhna_can_view_profile(devotee_id))
)
WITH CHECK (
  public.my_sadhna_is_admin()
  OR (preacher_id = auth.uid() AND public.my_sadhna_can_view_profile(devotee_id))
);

-- PREACHER DIRECTORY: public labels are readable; administrators manage circle records.
CREATE POLICY "my_sadhna_preachers_read"
ON public.preachers FOR SELECT TO anon, authenticated
USING (true);

CREATE POLICY "my_sadhna_preachers_admin_manage"
ON public.preachers FOR ALL TO authenticated
USING (public.my_sadhna_is_admin())
WITH CHECK (public.my_sadhna_is_admin());

-- Guard self-service profile updates against role/approval escalation. Counselees may
-- change their own assigned preacher, but only to an active circle. Preachers/admins
-- cannot change their own role through the profile editor.
CREATE OR REPLACE FUNCTION public.my_sadhna_guard_profile_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_caller_role text;
BEGIN
  IF TG_OP = 'INSERT' AND auth.uid() IS NOT NULL AND NEW.id = auth.uid() THEN
    NEW.role := 'counselee'::public.user_role;
    IF NEW.preacher_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.preachers pr
      WHERE pr.id = NEW.preacher_id AND pr.is_active = true
    ) THEN
      RAISE EXCEPTION 'Choose an active preacher circle.' USING ERRCODE = '23503';
    END IF;
  END IF;

  IF TG_OP = 'UPDATE' AND auth.uid() IS NOT NULL AND OLD.id = auth.uid() THEN
    SELECT p.role::text INTO v_caller_role FROM public.profiles p WHERE p.id = auth.uid();
    IF v_caller_role NOT IN ('admin', 'super_admin') THEN
      IF NEW.role IS DISTINCT FROM OLD.role THEN
        RAISE EXCEPTION 'You cannot change your own role.' USING ERRCODE = '42501';
      END IF;
      IF NEW.is_approved IS DISTINCT FROM OLD.is_approved THEN
        RAISE EXCEPTION 'You cannot change your own approval status.' USING ERRCODE = '42501';
      END IF;
      IF NEW.preacher_id IS DISTINCT FROM OLD.preacher_id THEN
        IF OLD.role::text <> 'counselee' THEN
          RAISE EXCEPTION 'Only counselees can change their assigned preacher.' USING ERRCODE = '42501';
        END IF;
        IF NEW.preacher_id IS NOT NULL AND NOT EXISTS (
          SELECT 1 FROM public.preachers pr
          WHERE pr.id = NEW.preacher_id AND pr.is_active = true
        ) THEN
          RAISE EXCEPTION 'Choose an active preacher circle.' USING ERRCODE = '23503';
        END IF;
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS my_sadhna_guard_profile_update ON public.profiles;
CREATE TRIGGER my_sadhna_guard_profile_update
BEFORE INSERT OR UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_guard_profile_update();

COMMIT;
NOTIFY pgrst, 'reload schema';
