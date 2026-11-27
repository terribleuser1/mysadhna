-- My Sadhna: India business-date consistency draft
-- REVIEW ONLY: this file has NOT been executed against Supabase.
-- Target project: mtduhncyvcmzgekekieq
--
-- Purpose:
--   Align role/authorization/announcement date boundaries with Asia/Kolkata.
--   Preserve UTC instants (created_at, updated_at, expiry timestamps, etc.).
--
-- Important:
--   1. Review this script and take a database backup before execution.
--   2. Run in a controlled maintenance window.
--   3. The DO block rewrites the definitions of the 21 existing public
--      functions listed below by replacing the CURRENT_DATE token only.
--      CREATE OR REPLACE preserves each function's identity, owner and ACL.
--   4. The script aborts if the expected function count differs from 21.
--   5. This SQL does NOT update the deployed Edge Function
--      send-push-notification-v3. That requires a separate source change
--      and a separately approved deployment.
--
-- Reviewed function families:
--   permission and Super Admin checks
--   devotee/geography/role assignment scopes
--   reporting hierarchy and announcement targeting
--   announcement listing/feed expiry
--   administrative date defaults/deactivation
--   donation receipt year fallback
--   DOB-derived age
--
-- UTC timestamp behavior is intentionally unchanged.

BEGIN;

CREATE OR REPLACE FUNCTION public.my_sadhna_business_date()
RETURNS date
LANGUAGE sql
STABLE
PARALLEL SAFE
SET search_path TO pg_catalog
AS $function$
  SELECT (statement_timestamp() AT TIME ZONE 'Asia/Kolkata')::date;
$function$;

COMMENT ON FUNCTION public.my_sadhna_business_date() IS
  'Canonical My Sadhna business date in Asia/Kolkata; use for date-only business and authorization boundaries.';

-- Preserve the legacy one-argument geography-scope behavior without
-- relying on ambiguous overload resolution during function recompilation.
DO $legacy_call$
DECLARE
  v_definition text;
  v_old_call text :=
    '          AND public.my_sadhna_has_geography_scope(p_unit_id)';
  v_new_call text := $replacement$
          AND EXISTS (
            SELECT 1
            FROM public.staff_assignments sa
            WHERE sa.user_id = auth.uid()
              AND sa.is_active = true
              AND sa.valid_from <= public.my_sadhna_business_date()
              AND (sa.valid_until IS NULL OR sa.valid_until >= public.my_sadhna_business_date())
              AND sa.geography_unit_id IS NOT NULL
              AND EXISTS (
                WITH RECURSIVE scoped_units(id) AS (
                  SELECT gu.id
                  FROM public.geographic_units gu
                  WHERE gu.id = sa.geography_unit_id
                  UNION ALL
                  SELECT child.id
                  FROM public.geographic_units child
                  JOIN scoped_units parent ON child.parent_id = parent.id
                )
                SELECT 1 FROM scoped_units WHERE id = p_unit_id
              )
          )$replacement$;
BEGIN
  v_definition := pg_get_functiondef(
    'public.my_sadhna_can_manage_geography(uuid)'::regprocedure
  );

  IF position(v_old_call IN v_definition) = 0 THEN
    RAISE EXCEPTION
      'Aborting: expected legacy geography-scope call was not found exactly.';
  END IF;

  v_definition := replace(v_definition, v_old_call, v_new_call);

  IF position(v_old_call IN v_definition) > 0 THEN
    RAISE EXCEPTION
      'Aborting: ambiguous legacy geography-scope call remains.';
  END IF;

  EXECUTE v_definition;
END;
$legacy_call$;

DO $migration$
DECLARE
  v_target_names text[] := ARRAY[
    'get_user_notification_feed',
    'my_sadhna_admin_assign_role',
    'my_sadhna_admin_deactivate_geographic_unit',
    'my_sadhna_admin_deactivate_role_assignment',
    'my_sadhna_assign_donation_receipt',
    'my_sadhna_can_access_devotee',
    'my_sadhna_can_assign_role',
    'my_sadhna_can_manage_geography',
    'my_sadhna_create_area_announcement',
    'my_sadhna_get_broadcast_capabilities',
    'my_sadhna_has_geography_scope',
    'my_sadhna_has_permission',
    'my_sadhna_is_super_admin',
    'my_sadhna_is_superior_of',
    'my_sadhna_list_announcement_subordinates',
    'my_sadhna_list_area_announcements',
    'my_sadhna_resolve_reporting_parent',
    'my_sadhna_user_matches_area_announcement',
    'my_sadhna_user_matches_geography',
    'sync_profile_age_from_dob'
  ];
  v_expected_count integer := 21;
  v_found_count integer;
  v_updated_count integer := 0;
  v_definition text;
  r record;
BEGIN
  SELECT count(*)
    INTO v_found_count
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.prokind = 'f'
    AND p.proname = ANY(v_target_names)
    AND pg_get_functiondef(p.oid) ~* '\mCURRENT_DATE\M';

  IF v_found_count <> v_expected_count THEN
    RAISE EXCEPTION
      'Aborting: expected % matching function definitions, found %.',
      v_expected_count, v_found_count;
  END IF;

  FOR r IN
    SELECT p.oid
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prokind = 'f'
      AND p.proname = ANY(v_target_names)
      AND pg_get_functiondef(p.oid) ~* '\mCURRENT_DATE\M'
    ORDER BY p.proname, pg_get_function_identity_arguments(p.oid)
  LOOP
    v_definition := pg_get_functiondef(r.oid);

    -- Replace the SQL date keyword, not timestamp functions such as now().
    v_definition := regexp_replace(
      v_definition,
      '\mCURRENT_DATE\M',
      'public.my_sadhna_business_date()',
      'gi'
    );

    EXECUTE v_definition;
    v_updated_count := v_updated_count + 1;
  END LOOP;

  IF v_updated_count <> v_expected_count THEN
    RAISE EXCEPTION
      'Aborting: expected to replace % functions, replaced %.',
      v_expected_count, v_updated_count;
  END IF;
END;
$migration$;

-- Keep the existing policy's scope and authenticated-only role unchanged.
DROP POLICY IF EXISTS my_sadhna_area_announcements_read_scoped
  ON public.my_sadhna_area_announcements;

CREATE POLICY my_sadhna_area_announcements_read_scoped
ON public.my_sadhna_area_announcements
AS PERMISSIVE
FOR SELECT
TO authenticated
USING (
  is_active = true
  AND (valid_until IS NULL OR valid_until >= public.my_sadhna_business_date())
  AND public.my_sadhna_user_matches_area_announcement(
    target_geography_unit_id,
    target_role_assignment_id
  )
);

-- Verification: fail the transaction if any targeted function still contains
-- a CURRENT_DATE token or the scoped announcement policy was not updated.
DO $verify$
DECLARE
  v_remaining integer;
  v_policy_qual text;
BEGIN
  SELECT count(*)
    INTO v_remaining
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.prokind = 'f'
    AND p.proname = ANY(ARRAY[
      'get_user_notification_feed',
      'my_sadhna_admin_assign_role',
      'my_sadhna_admin_deactivate_geographic_unit',
      'my_sadhna_admin_deactivate_role_assignment',
      'my_sadhna_assign_donation_receipt',
      'my_sadhna_can_access_devotee',
      'my_sadhna_can_assign_role',
      'my_sadhna_can_manage_geography',
      'my_sadhna_create_area_announcement',
      'my_sadhna_get_broadcast_capabilities',
      'my_sadhna_has_geography_scope',
      'my_sadhna_has_permission',
      'my_sadhna_is_super_admin',
      'my_sadhna_is_superior_of',
      'my_sadhna_list_announcement_subordinates',
      'my_sadhna_list_area_announcements',
      'my_sadhna_resolve_reporting_parent',
      'my_sadhna_user_matches_area_announcement',
      'my_sadhna_user_matches_geography',
      'sync_profile_age_from_dob'
    ])
    AND pg_get_functiondef(p.oid) ~* '\mCURRENT_DATE\M';

  IF v_remaining <> 0 THEN
    RAISE EXCEPTION
      'Verification failed: % targeted functions still contain CURRENT_DATE.',
      v_remaining;
  END IF;

  SELECT qual
    INTO v_policy_qual
  FROM pg_policies
  WHERE schemaname = 'public'
    AND tablename = 'my_sadhna_area_announcements'
    AND policyname = 'my_sadhna_area_announcements_read_scoped';

  IF v_policy_qual IS NULL
     OR v_policy_qual !~* 'my_sadhna_business_date'
     OR v_policy_qual ~* '\mCURRENT_DATE\M' THEN
    RAISE EXCEPTION
      'Verification failed: announcement RLS policy is missing or inconsistent.';
  END IF;
END;
$verify$;

COMMIT;

-- Post-run read-only checks:
-- SELECT current_setting('TimeZone') AS database_timezone,
--        current_date AS database_date,
--        public.my_sadhna_business_date() AS india_business_date,
--        statement_timestamp() AS utc_instant;
--
-- SELECT p.proname,
--        pg_get_function_identity_arguments(p.oid) AS arguments
-- FROM pg_proc p
-- JOIN pg_namespace n ON n.oid = p.pronamespace
-- WHERE n.nspname = 'public'
--   AND p.prokind = 'f'
--   AND p.proname = ANY(ARRAY[
--     'get_user_notification_feed',
--     'my_sadhna_admin_assign_role',
--     'my_sadhna_admin_deactivate_geographic_unit',
--     'my_sadhna_admin_deactivate_role_assignment',
--     'my_sadhna_assign_donation_receipt',
--     'my_sadhna_can_access_devotee',
--     'my_sadhna_can_assign_role',
--     'my_sadhna_can_manage_geography',
--     'my_sadhna_create_area_announcement',
--     'my_sadhna_get_broadcast_capabilities',
--     'my_sadhna_has_geography_scope',
--     'my_sadhna_has_permission',
--     'my_sadhna_is_super_admin',
--     'my_sadhna_is_superior_of',
--     'my_sadhna_list_announcement_subordinates',
--     'my_sadhna_list_area_announcements',
--     'my_sadhna_resolve_reporting_parent',
--     'my_sadhna_user_matches_area_announcement',
--     'my_sadhna_user_matches_geography',
--     'sync_profile_age_from_dob'
--   ])
--   AND pg_get_functiondef(p.oid) ~* '\mCURRENT_DATE\M';
--
-- Expected: zero rows.
--
-- Rollback:
--   Do not improvise a reverse regex replacement after other database edits.
--   Restore the pre-change function definitions and policy from the captured
--   database backup/change record. Keep this file and the backup together.
