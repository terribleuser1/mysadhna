-- My Sadhna: secure profile-photo storage and independent privacy settings.
-- Apply once in Supabase SQL Editor after reviewing this migration.
-- Existing Google avatar_url values are preserved; signed URLs are never stored.
BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.profiles') IS NULL
     OR to_regclass('public.devotees') IS NULL
     OR to_regprocedure('public.my_sadhna_can_manage_devotee(uuid)') IS NULL
     OR to_regprocedure('public.my_sadhna_can_access_devotee(uuid,text)') IS NULL
     OR to_regprocedure('public.my_sadhna_is_admin()') IS NULL
     OR to_regprocedure('public.my_sadhna_guard_profile_update()') IS NULL
     OR to_regprocedure('public.my_sadhna_guard_devotee_identity()') IS NULL
     OR to_regprocedure('public.my_sadhna_sync_profile_to_devotee()') IS NULL
     OR to_regprocedure('public.my_sadhna_sync_devotee_to_profile()') IS NULL THEN
    RAISE EXCEPTION 'Preflight failed: required profile/devotee tables, synchronization functions or authorization guards are missing.';
  END IF;

  IF NOT EXISTS (
       SELECT 1 FROM pg_trigger
       WHERE tgrelid = 'public.profiles'::regclass
         AND tgname = 'my_sadhna_guard_profile_update'
         AND NOT tgisinternal
     )
     OR NOT EXISTS (
       SELECT 1 FROM pg_trigger
       WHERE tgrelid = 'public.profiles'::regclass
         AND tgname = 'my_sadhna_sync_profile_to_devotee'
         AND NOT tgisinternal
     )
     OR NOT EXISTS (
       SELECT 1 FROM pg_trigger
       WHERE tgrelid = 'public.devotees'::regclass
         AND tgname = 'my_sadhna_guard_devotee_identity'
         AND NOT tgisinternal
     ) THEN
    RAISE EXCEPTION 'Preflight failed: required profile/devotee security or synchronization triggers are not attached.';
  END IF;
END
$preflight$;

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS hide_photo_on_leaderboard boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS avatar_storage_path text;

ALTER TABLE public.devotees
  ADD COLUMN IF NOT EXISTS hide_photo_on_leaderboard boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS avatar_storage_path text;

-- Keep existing records public by default and preserve all current avatar_url values.
UPDATE public.profiles
SET hide_photo_on_leaderboard = false
WHERE hide_photo_on_leaderboard IS NULL;

UPDATE public.devotees
SET hide_photo_on_leaderboard = false
WHERE hide_photo_on_leaderboard IS NULL;

-- Private bucket: all photo operations go through the authenticated Edge Function.
INSERT INTO storage.buckets (
  id, name, public, file_size_limit, allowed_mime_types
)
VALUES (
  'profile-photos',
  'profile-photos',
  false,
  153600,
  ARRAY['image/jpeg']::text[]
)
ON CONFLICT (id) DO UPDATE SET
  name = EXCLUDED.name,
  public = false,
  file_size_limit = EXCLUDED.file_size_limit,
  allowed_mime_types = EXCLUDED.allowed_mime_types;

-- Remove the legacy public-read and direct-client object policies.
DROP POLICY IF EXISTS my_sadhna_profile_photos_public_read ON storage.objects;
DROP POLICY IF EXISTS my_sadhna_profile_photos_insert_own ON storage.objects;
DROP POLICY IF EXISTS my_sadhna_profile_photos_update_own ON storage.objects;
DROP POLICY IF EXISTS my_sadhna_profile_photos_delete_own ON storage.objects;
DROP POLICY IF EXISTS my_sadhna_profile_photos_authorized_read ON storage.objects;

-- No authenticated or anonymous direct object policy is created.
-- The service-role Edge Function is the only Storage access path.

CREATE OR REPLACE FUNCTION public.my_sadhna_sync_profile_to_devotee()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_devotee_id uuid;
BEGIN
  -- Protect legacy profile privilege fields as well as the canonical devotee link.
  -- Normal users and scoped staff may edit permitted personal details, but only
  -- Super Admin (or a trusted service-role workflow) may change role/approval,
  -- preacher-circle, Auth email, or the profile-to-devotee identity link.
  IF TG_OP = 'UPDATE'
     AND auth.uid() IS NOT NULL
     AND NOT public.my_sadhna_is_super_admin()
     AND current_setting('my_sadhna.profile_sync', true) IS DISTINCT FROM 'on'
     AND (
       NEW.id IS DISTINCT FROM OLD.id
       OR NEW.role IS DISTINCT FROM OLD.role
       OR NEW.is_approved IS DISTINCT FROM OLD.is_approved
       OR (
         NEW.preacher_id IS DISTINCT FROM OLD.preacher_id
         AND current_setting('my_sadhna.allow_account_claim', true) IS DISTINCT FROM 'on'
       )
       OR (
         NEW.email IS DISTINCT FROM OLD.email
         AND current_setting('my_sadhna.allow_account_claim', true) IS DISTINCT FROM 'on'
       )
       OR (
         NEW.devotee_id IS DISTINCT FROM OLD.devotee_id
         AND current_setting('my_sadhna.allow_account_claim', true) IS DISTINCT FROM 'on'
       )
     ) THEN
    RAISE EXCEPTION 'Role, approval, preacher assignment, Auth email and devotee identity can only be changed by an authorized system workflow.'
      USING ERRCODE = '42501';
  END IF;

  IF current_setting('my_sadhna.profile_sync', true) = 'on' THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE'
     AND NEW.devotee_id IS DISTINCT FROM OLD.devotee_id
     AND current_setting('my_sadhna.allow_account_claim', true) IS DISTINCT FROM 'on'
     AND NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'A login can only be linked to another devotee record through the verified account-claim workflow.'
      USING ERRCODE = '42501';
  END IF;

  v_devotee_id := NEW.devotee_id;
  IF v_devotee_id IS NULL THEN
    SELECT d.id INTO v_devotee_id
    FROM public.devotees d
    WHERE d.account_user_id = NEW.id
    LIMIT 1;
    v_devotee_id := coalesce(v_devotee_id, NEW.id);
    NEW.devotee_id := v_devotee_id;
  END IF;

  INSERT INTO public.devotees (
    id, account_user_id, full_name, phone_number, contact_email, gender, age, date_of_birth,
    profession, education, address, city, state, geography_unit_id,
    preacher_circle_id, avatar_url, avatar_badge, target_rounds,
    hide_name_on_leaderboard, hide_photo_on_leaderboard, avatar_storage_path,
    is_approved, created_at, updated_at
  ) VALUES (
    v_devotee_id, NEW.id, NEW.full_name, NEW.phone_number, NEW.email, NEW.gender, NEW.age,
    NEW.date_of_birth, NEW.profession, NEW.education, NEW.address, NEW.city,
    NEW.state, NEW.geography_unit_id, NEW.preacher_id, NEW.avatar_url,
    coalesce(NEW.avatar_badge, ''), coalesce(NEW.target_rounds, 16),
    coalesce(NEW.hide_name_on_leaderboard, false),
    coalesce(NEW.hide_photo_on_leaderboard, false), NEW.avatar_storage_path,
    coalesce(NEW.is_approved, true),
    coalesce(NEW.created_at, now()), coalesce(NEW.updated_at, now())
  )
  ON CONFLICT (id) DO UPDATE SET
    account_user_id = EXCLUDED.account_user_id,
    full_name = EXCLUDED.full_name,
    phone_number = EXCLUDED.phone_number,
    contact_email = EXCLUDED.contact_email,
    gender = EXCLUDED.gender,
    age = EXCLUDED.age,
    date_of_birth = EXCLUDED.date_of_birth,
    profession = EXCLUDED.profession,
    education = EXCLUDED.education,
    address = EXCLUDED.address,
    city = EXCLUDED.city,
    state = EXCLUDED.state,
    geography_unit_id = EXCLUDED.geography_unit_id,
    preacher_circle_id = EXCLUDED.preacher_circle_id,
    avatar_url = EXCLUDED.avatar_url,
    avatar_badge = EXCLUDED.avatar_badge,
    target_rounds = EXCLUDED.target_rounds,
    hide_name_on_leaderboard = EXCLUDED.hide_name_on_leaderboard,
    hide_photo_on_leaderboard = EXCLUDED.hide_photo_on_leaderboard,
    avatar_storage_path = EXCLUDED.avatar_storage_path,
    is_approved = EXCLUDED.is_approved,
    updated_at = now();

  RETURN NEW;
END;
$function$
;


CREATE OR REPLACE FUNCTION public.my_sadhna_sync_devotee_to_profile()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  IF NEW.account_user_id IS NULL THEN
    RETURN NEW;
  END IF;

  PERFORM set_config('my_sadhna.profile_sync', 'on', true);
  UPDATE public.profiles p SET
    full_name = NEW.full_name,
    phone_number = NEW.phone_number,
    gender = NEW.gender,
    age = NEW.age,
    date_of_birth = NEW.date_of_birth,
    profession = NEW.profession,
    education = NEW.education,
    address = NEW.address,
    city = NEW.city,
    state = NEW.state,
    geography_unit_id = NEW.geography_unit_id,
    avatar_url = NEW.avatar_url,
    avatar_badge = NEW.avatar_badge,
    target_rounds = NEW.target_rounds,
    hide_name_on_leaderboard = NEW.hide_name_on_leaderboard,
    hide_photo_on_leaderboard = NEW.hide_photo_on_leaderboard,
    avatar_storage_path = NEW.avatar_storage_path,
    updated_at = now()
  WHERE p.id = NEW.account_user_id
    AND p.devotee_id = NEW.id;
  PERFORM set_config('my_sadhna.profile_sync', 'off', true);
  RETURN NEW;
END;
$function$
;


DROP TRIGGER IF EXISTS my_sadhna_sync_devotee_to_profile ON public.devotees;
CREATE TRIGGER my_sadhna_sync_devotee_to_profile
AFTER UPDATE ON public.devotees
FOR EACH ROW
WHEN (
  OLD.full_name IS DISTINCT FROM NEW.full_name OR
  OLD.phone_number IS DISTINCT FROM NEW.phone_number OR
  OLD.gender IS DISTINCT FROM NEW.gender OR
  OLD.age IS DISTINCT FROM NEW.age OR
  OLD.date_of_birth IS DISTINCT FROM NEW.date_of_birth OR
  OLD.profession IS DISTINCT FROM NEW.profession OR
  OLD.education IS DISTINCT FROM NEW.education OR
  OLD.address IS DISTINCT FROM NEW.address OR
  OLD.city IS DISTINCT FROM NEW.city OR
  OLD.state IS DISTINCT FROM NEW.state OR
  OLD.geography_unit_id IS DISTINCT FROM NEW.geography_unit_id OR
  OLD.avatar_url IS DISTINCT FROM NEW.avatar_url OR
  OLD.avatar_badge IS DISTINCT FROM NEW.avatar_badge OR
  OLD.target_rounds IS DISTINCT FROM NEW.target_rounds OR
  OLD.hide_name_on_leaderboard IS DISTINCT FROM NEW.hide_name_on_leaderboard OR
  OLD.hide_photo_on_leaderboard IS DISTINCT FROM NEW.hide_photo_on_leaderboard OR
  OLD.avatar_storage_path IS DISTINCT FROM NEW.avatar_storage_path
)
EXECUTE FUNCTION public.my_sadhna_sync_devotee_to_profile();

-- Preserve the live identity guards while requiring audited privacy updates.
CREATE OR REPLACE FUNCTION public.my_sadhna_guard_profile_update()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  -- Privacy settings must be changed through the audited RPC. The profile-sync
  -- flag is accepted only for the trusted reverse-sync trigger.
  IF TG_OP = 'UPDATE'
     AND auth.uid() IS NOT NULL
     AND (
       NEW.hide_name_on_leaderboard IS DISTINCT FROM OLD.hide_name_on_leaderboard
       OR NEW.hide_photo_on_leaderboard IS DISTINCT FROM OLD.hide_photo_on_leaderboard
     )
     AND current_setting('my_sadhna.privacy_update', true) IS DISTINCT FROM 'on'
     AND current_setting('my_sadhna.profile_sync', true) IS DISTINCT FROM 'on' THEN
    RAISE EXCEPTION 'Use the audited profile privacy settings workflow.'
      USING ERRCODE = '42501';
  END IF;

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
$function$
;

CREATE OR REPLACE FUNCTION public.my_sadhna_guard_devotee_identity()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  -- Direct writes to privacy fields bypass the audit log; only the audited
  -- privacy RPC and trusted profile synchronization may change them.
  IF TG_OP = 'UPDATE'
     AND auth.uid() IS NOT NULL
     AND (
       NEW.hide_name_on_leaderboard IS DISTINCT FROM OLD.hide_name_on_leaderboard
       OR NEW.hide_photo_on_leaderboard IS DISTINCT FROM OLD.hide_photo_on_leaderboard
     )
     AND current_setting('my_sadhna.privacy_update', true) IS DISTINCT FROM 'on'
     AND current_setting('my_sadhna.profile_sync', true) IS DISTINCT FROM 'on' THEN
    RAISE EXCEPTION 'Use the audited profile privacy settings workflow.'
      USING ERRCODE = '42501';
  END IF;

  IF auth.uid() IS NULL
     OR current_setting('request.jwt.claim.role', true) = 'service_role'
     OR current_setting('my_sadhna.allow_account_claim', true) = 'on'
     OR public.my_sadhna_is_super_admin() THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.account_user_id IS NOT NULL AND NEW.account_user_id <> auth.uid() THEN
      RAISE EXCEPTION 'Staff cannot attach another person''s login to a newly created devotee.' USING ERRCODE = '42501';
    END IF;
    IF NEW.preacher_circle_id IS NOT NULL THEN
      RAISE EXCEPTION 'Preacher circles are assigned automatically by the reporting hierarchy.' USING ERRCODE = '42501';
    END IF;
    IF NEW.created_by_user_id IS NULL THEN
      NEW.created_by_user_id := auth.uid();
    ELSIF NEW.created_by_user_id <> auth.uid() THEN
      RAISE EXCEPTION 'The creator of a manually entered devotee must be the signed-in staff member.' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.devotee_code IS DISTINCT FROM OLD.devotee_code THEN
    RAISE EXCEPTION 'Permanent devotee identity fields cannot be changed.' USING ERRCODE = '42501';
  END IF;
  IF NEW.account_user_id IS DISTINCT FROM OLD.account_user_id THEN
    RAISE EXCEPTION 'Login linking must use the verified account-claim workflow.' USING ERRCODE = '42501';
  END IF;
  IF NEW.preacher_circle_id IS DISTINCT FROM OLD.preacher_circle_id
     AND current_setting('my_sadhna.allow_preacher_reassignment', true) IS DISTINCT FROM 'on' THEN
    RAISE EXCEPTION 'Preacher-circle assignment is controlled by the area reporting hierarchy.' USING ERRCODE = '42501';
  END IF;
  IF NEW.is_approved IS DISTINCT FROM OLD.is_approved
     OR NEW.is_active IS DISTINCT FROM OLD.is_active
     OR NEW.created_by_user_id IS DISTINCT FROM OLD.created_by_user_id THEN
    RAISE EXCEPTION 'Only Super Admin can change approval, active status or creator.' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$function$
;

CREATE TABLE IF NOT EXISTS public.my_sadhna_profile_privacy_audit (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id uuid NOT NULL,
  target_user_id uuid NOT NULL,
  target_devotee_id uuid,
  old_hide_name boolean NOT NULL,
  new_hide_name boolean NOT NULL,
  old_hide_photo boolean NOT NULL,
  new_hide_photo boolean NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS my_sadhna_profile_privacy_audit_target_created_idx
  ON public.my_sadhna_profile_privacy_audit (target_user_id, created_at DESC);

ALTER TABLE public.my_sadhna_profile_privacy_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.my_sadhna_profile_privacy_audit FROM PUBLIC, anon, authenticated;

CREATE TABLE IF NOT EXISTS public.my_sadhna_profile_photo_audit (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id uuid NOT NULL,
  target_user_id uuid NOT NULL,
  action_code text NOT NULL CHECK (action_code IN ('uploaded', 'deleted')),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS my_sadhna_profile_photo_audit_target_created_idx
  ON public.my_sadhna_profile_photo_audit (target_user_id, created_at DESC);

ALTER TABLE public.my_sadhna_profile_photo_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.my_sadhna_profile_photo_audit FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.my_sadhna_update_profile_privacy(
  p_target_user_id uuid,
  p_hide_name boolean,
  p_hide_photo boolean
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_devotee_id uuid;
  v_old_hide_name boolean;
  v_old_hide_photo boolean;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  IF p_target_user_id IS NULL OR p_hide_name IS NULL OR p_hide_photo IS NULL THEN
    RAISE EXCEPTION 'Target profile and both privacy settings are required.'
      USING ERRCODE = '22023';
  END IF;

  SELECT p.devotee_id, p.hide_name_on_leaderboard, p.hide_photo_on_leaderboard
    INTO v_devotee_id, v_old_hide_name, v_old_hide_photo
  FROM public.profiles p
  WHERE p.id = p_target_user_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'The target profile was not found.' USING ERRCODE = 'P0002';
  END IF;

  IF p_target_user_id <> auth.uid()
     AND NOT public.my_sadhna_is_admin()
     AND NOT public.my_sadhna_can_manage_devotee(v_devotee_id) THEN
    RAISE EXCEPTION 'You are not authorized to change this devotee''s privacy settings.'
      USING ERRCODE = '42501';
  END IF;

  PERFORM set_config('my_sadhna.privacy_update', 'on', true);
  UPDATE public.profiles
  SET hide_name_on_leaderboard = p_hide_name,
      hide_photo_on_leaderboard = p_hide_photo,
      updated_at = now()
  WHERE id = p_target_user_id;
  PERFORM set_config('my_sadhna.privacy_update', 'off', true);

  IF v_old_hide_name IS DISTINCT FROM p_hide_name
     OR v_old_hide_photo IS DISTINCT FROM p_hide_photo THEN
    INSERT INTO public.my_sadhna_profile_privacy_audit (
      actor_user_id, target_user_id, target_devotee_id,
      old_hide_name, new_hide_name, old_hide_photo, new_hide_photo
    ) VALUES (
      auth.uid(), p_target_user_id, v_devotee_id,
      v_old_hide_name, p_hide_name, v_old_hide_photo, p_hide_photo
    );
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_update_profile_privacy(uuid, boolean, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_update_profile_privacy(uuid, boolean, boolean) TO authenticated;

CREATE OR REPLACE FUNCTION public.my_sadhna_set_own_profile_photo_path(p_path text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, storage, pg_temp
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  IF p_path IS DISTINCT FROM (v_user_id::text || '/profile.jpg') THEN
    RAISE EXCEPTION 'A profile photo can only be saved to your own fixed photo path.'
      USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM storage.objects o
    WHERE o.bucket_id = 'profile-photos' AND o.name = p_path
  ) THEN
    RAISE EXCEPTION 'The uploaded profile photo object was not found.'
      USING ERRCODE = 'P0002';
  END IF;

  UPDATE public.profiles
  SET avatar_storage_path = p_path, updated_at = now()
  WHERE id = v_user_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Your profile was not found.' USING ERRCODE = 'P0002';
  END IF;

  INSERT INTO public.my_sadhna_profile_photo_audit (actor_user_id, target_user_id, action_code)
  VALUES (v_user_id, v_user_id, 'uploaded');
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_set_own_profile_photo_path(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_set_own_profile_photo_path(text) TO authenticated;

CREATE OR REPLACE FUNCTION public.my_sadhna_clear_own_profile_photo_path()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_old_path text;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  SELECT p.avatar_storage_path INTO v_old_path
  FROM public.profiles p
  WHERE p.id = v_user_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Your profile was not found.' USING ERRCODE = 'P0002';
  END IF;

  UPDATE public.profiles
  SET avatar_storage_path = NULL, updated_at = now()
  WHERE id = v_user_id;

  IF v_old_path IS NOT NULL THEN
    INSERT INTO public.my_sadhna_profile_photo_audit (actor_user_id, target_user_id, action_code)
    VALUES (v_user_id, v_user_id, 'deleted');
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_clear_own_profile_photo_path() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_clear_own_profile_photo_path() TO authenticated;

CREATE OR REPLACE FUNCTION public.my_sadhna_get_profile_photo_refs(
  p_user_ids uuid[],
  p_context text DEFAULT 'profile'
)
RETURNS TABLE(user_id uuid, avatar_url text, avatar_storage_path text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  IF p_user_ids IS NULL OR cardinality(p_user_ids) = 0 OR cardinality(p_user_ids) > 100 THEN
    RAISE EXCEPTION 'Request between 1 and 100 profile IDs.' USING ERRCODE = '22023';
  END IF;
  IF p_context IS NULL OR p_context NOT IN ('profile', 'leaderboard') THEN
    RAISE EXCEPTION 'Invalid photo access context.' USING ERRCODE = '22023';
  END IF;

  RETURN QUERY
  SELECT p.id, p.avatar_url, p.avatar_storage_path
  FROM public.profiles p
  WHERE p.id = ANY(p_user_ids)
    AND (
      p.id = auth.uid()
      OR p.hide_photo_on_leaderboard = false
      OR public.my_sadhna_is_admin()
      OR public.my_sadhna_can_access_devotee(p.devotee_id, 'devotees.view')
      OR public.my_sadhna_can_manage_devotee(p.devotee_id)
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_get_profile_photo_refs(uuid[], text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_get_profile_photo_refs(uuid[], text) TO authenticated;


CREATE OR REPLACE FUNCTION public.get_top_rankings(p_period_type text, p_preacher_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(rank bigint, user_id uuid, devotee_name text, preacher_id uuid, preacher_title text, preacher_suffix text, total_sp numeric, total_rounds bigint, is_current_user boolean, avatar_badge text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_start_date date;
  v_today date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.'
      USING ERRCODE = '42501';
  END IF;

  IF p_period_type = 'weekly' THEN
    v_start_date := v_today - (EXTRACT(ISODOW FROM v_today)::integer - 1);
  ELSIF p_period_type = 'monthly' THEN
    v_start_date := DATE_TRUNC('month', v_today)::date;
  ELSE
    RAISE EXCEPTION 'Invalid period type. Use weekly or monthly.';
  END IF;

  RETURN QUERY
  WITH user_stats AS (
    SELECT
      se.user_id,
      COALESCE(SUM(se.calculated_score), 0)::numeric AS calc_sp,
      COALESCE(SUM(se.chanting_rounds), 0)::bigint AS calc_rounds
    FROM public.sadhana_entries AS se
    WHERE se.entry_date >= v_start_date
      AND se.entry_date < v_today + 1
    GROUP BY se.user_id
  ),
  ranked AS (
    SELECT
      DENSE_RANK() OVER (
        ORDER BY COALESCE(us.calc_sp, 0) DESC,
                 COALESCE(us.calc_rounds, 0) DESC
      )::bigint AS item_rank,
      p.id AS item_user_id,
      CASE
        WHEN p.hide_name_on_leaderboard = true AND p.id <> auth.uid()
          THEN SUBSTRING(COALESCE(p.full_name::text, 'Devotee') FROM 1 FOR 1) || '***'
        ELSE COALESCE(p.full_name::text, 'Devotee')
      END::text AS item_devotee_name,
      p.preacher_id AS item_preacher_id,
      COALESCE(pr.display_title::text, 'General Circle')::text AS item_preacher_title,
      COALESCE(pr.code_suffix::text, 'GEN')::text AS item_preacher_suffix,
      COALESCE(us.calc_sp, 0)::numeric AS item_total_sp,
      COALESCE(us.calc_rounds, 0)::bigint AS item_total_rounds,
      (p.id = auth.uid())::boolean AS item_is_current_user,
      COALESCE(p.avatar_badge::text, '📿')::text AS item_avatar_badge
    FROM public.profiles AS p
    LEFT JOIN user_stats AS us ON p.id = us.user_id
    LEFT JOIN public.preachers AS pr ON p.preacher_id = pr.id
    WHERE p.role::text = 'counselee'
      AND (p_preacher_id IS NULL OR p.preacher_id = p_preacher_id)
      AND COALESCE(us.calc_sp, 0) > 0
  )
  SELECT
    r.item_rank,
    r.item_user_id,
    r.item_devotee_name,
    r.item_preacher_id,
    r.item_preacher_title,
    r.item_preacher_suffix,
    r.item_total_sp,
    r.item_total_rounds,
    r.item_is_current_user,
    r.item_avatar_badge
  FROM ranked AS r
  WHERE r.item_rank <= 10 OR r.item_is_current_user = true
  ORDER BY r.item_rank ASC, r.item_total_sp DESC, r.item_total_rounds DESC;
END;
$function$
;


REVOKE ALL ON FUNCTION public.get_top_rankings(text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_top_rankings(text, uuid) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
COMMIT;
