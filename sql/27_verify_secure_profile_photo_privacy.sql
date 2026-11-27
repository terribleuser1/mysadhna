-- Read-only verification for sql/26_secure_profile_photo_privacy.sql.
DO $verify$
DECLARE
  v_bucket_public boolean;
  v_policy_count integer;
  v_missing_columns integer;
  v_function_definition text;
  v_guard_definition text;
BEGIN
  SELECT b.public INTO v_bucket_public
  FROM storage.buckets b
  WHERE b.id = 'profile-photos';

  IF v_bucket_public IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'FAIL: profile-photos bucket is missing or public.';
  END IF;

  SELECT COUNT(*) INTO v_missing_columns
  FROM (
    VALUES
      ('profiles', 'hide_photo_on_leaderboard'),
      ('profiles', 'avatar_storage_path'),
      ('devotees', 'hide_photo_on_leaderboard'),
      ('devotees', 'avatar_storage_path')
  ) AS required(table_name, column_name)
  WHERE NOT EXISTS (
    SELECT 1
    FROM information_schema.columns c
    WHERE c.table_schema = 'public'
      AND c.table_name = required.table_name
      AND c.column_name = required.column_name
  );

  IF v_missing_columns <> 0 THEN
    RAISE EXCEPTION 'FAIL: one or more profile-photo columns are missing.';
  END IF;

  IF to_regprocedure('public.my_sadhna_update_profile_privacy(uuid,boolean,boolean)') IS NULL
     OR to_regprocedure('public.my_sadhna_get_profile_photo_refs(uuid[],text)') IS NULL
     OR to_regprocedure('public.my_sadhna_set_own_profile_photo_path(text)') IS NULL
     OR to_regprocedure('public.my_sadhna_clear_own_profile_photo_path()') IS NULL THEN
    RAISE EXCEPTION 'FAIL: one or more secure profile-photo RPCs are missing.';
  END IF;

  IF has_function_privilege(
       'anon',
       'public.my_sadhna_get_profile_photo_refs(uuid[],text)',
       'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'FAIL: anonymous users can execute the photo-reference RPC.';
  END IF;

  IF NOT has_function_privilege(
       'authenticated',
       'public.my_sadhna_get_profile_photo_refs(uuid[],text)',
       'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'FAIL: authenticated users cannot execute the photo-reference RPC.';
  END IF;

  SELECT COUNT(*) INTO v_policy_count
  FROM pg_policies p
  WHERE p.schemaname = 'storage'
    AND p.tablename = 'objects'
    AND (
      p.policyname LIKE 'my_sadhna_profile_photos_%'
      OR COALESCE(p.qual, '') ILIKE '%profile-photos%'
      OR COALESCE(p.with_check, '') ILIKE '%profile-photos%'
    );

  IF v_policy_count <> 0 THEN
    RAISE EXCEPTION 'FAIL: direct Storage object policies remain for profile-photos (%).', v_policy_count;
  END IF;

  SELECT pg_get_functiondef(
    'public.my_sadhna_guard_profile_update()'::regprocedure
  ) INTO v_guard_definition;

  IF position('MY_SADHNA.PRIVACY_UPDATE' IN upper(v_guard_definition)) = 0 THEN
    RAISE EXCEPTION 'FAIL: direct profile privacy writes are not guarded.';
  END IF;

  SELECT pg_get_functiondef(
    'public.my_sadhna_guard_devotee_identity()'::regprocedure
  ) INTO v_guard_definition;

  IF position('MY_SADHNA.PRIVACY_UPDATE' IN upper(v_guard_definition)) = 0 THEN
    RAISE EXCEPTION 'FAIL: direct canonical devotee privacy writes are not guarded.';
  END IF;

  SELECT pg_get_functiondef(
    'public.get_top_rankings(text,uuid)'::regprocedure
  ) INTO v_function_definition;

  IF position('ISODOW' IN upper(v_function_definition)) = 0
     OR position('COALESCE(US.CALC_SP, 0) > 0' IN upper(v_function_definition)) = 0 THEN
    RAISE EXCEPTION 'FAIL: leaderboard does not use Monday week start and exclude zero-SP users.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname = 'my_sadhna_profile_privacy_audit'
      AND c.relrowsecurity = true
  ) THEN
    RAISE EXCEPTION 'FAIL: privacy audit table is missing or RLS is disabled.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'my_sadhna_profile_privacy_audit'
  ) THEN
    RAISE EXCEPTION 'FAIL: direct policies exist on the private privacy audit table.';
  END IF;

  RAISE NOTICE 'PASS: private bucket, privacy columns, secure RPC grants, no direct Storage policies, private audit table, Monday leaderboard and zero-SP exclusion verified.';
END
$verify$;

SELECT
  b.id AS bucket_id,
  b.public AS is_public,
  b.file_size_limit,
  b.allowed_mime_types
FROM storage.buckets b
WHERE b.id = 'profile-photos';

SELECT
  p.proname AS function_name,
  pg_get_function_identity_arguments(p.oid) AS arguments,
  p.prosecdef AS security_definer
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'my_sadhna_update_profile_privacy',
    'my_sadhna_get_profile_photo_refs',
    'my_sadhna_set_own_profile_photo_path',
    'my_sadhna_clear_own_profile_photo_path',
    'get_top_rankings'
  )
ORDER BY p.proname;
