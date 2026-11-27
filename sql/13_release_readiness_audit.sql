-- MY SADHNA BUILD 44 — READ-ONLY RELEASE READINESS AUDIT
-- Run once in Supabase SQL Editor after Builds 36–43 and SQL 08–12.
-- This query does not create, update, or delete database objects or data.
-- It returns one JSON result suitable for CSV export.

WITH expected_tables(table_name, category) AS (
  VALUES
    ('profiles', 'identity'),
    ('preachers', 'identity'),
    ('sadhana_entries', 'sadhana'),
    ('sadhana_audit_logs', 'sadhana'),
    ('notification_broadcasts', 'notifications'),
    ('announcements', 'notifications'),
    ('counselor_notes', 'counselling'),
    ('geographic_units', 'geography'),
    ('geographic_unit_aliases', 'geography'),
    ('staff_assignments', 'staff'),
    ('preacher_circle_geography', 'staff'),
    ('devotee_activity_records', 'life_journey'),
    ('devotee_followups', 'life_journey'),
    ('devotee_donations', 'finance')
),
table_status AS (
  SELECT jsonb_agg(
    jsonb_build_object(
      'table', e.table_name,
      'category', e.category,
      'exists', c.oid IS NOT NULL,
      'rls_enabled', COALESCE(c.relrowsecurity, false),
      'force_rls', COALESCE(c.relforcerowsecurity, false),
      'policy_count', COALESCE((
        SELECT count(*)
        FROM pg_policies p
        WHERE p.schemaname = 'public' AND p.tablename = e.table_name
      ), 0)
    ) ORDER BY e.category, e.table_name
  ) AS data
  FROM expected_tables e
  LEFT JOIN pg_class c
    ON c.relname = e.table_name
   AND c.relnamespace = 'public'::regnamespace
   AND c.relkind IN ('r', 'p')
),
role_counts AS (
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object('role', role_name, 'profiles', profile_count)
    ORDER BY role_name
  ), '[]'::jsonb) AS data
  FROM (
    SELECT role::text AS role_name, count(*) AS profile_count
    FROM public.profiles
    GROUP BY role::text
  ) r
),
policy_details AS (
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'table', tablename,
      'policy', policyname,
      'command', cmd,
      'roles', roles,
      'using', qual,
      'with_check', with_check
    ) ORDER BY tablename, policyname
  ), '[]'::jsonb) AS data
  FROM pg_policies
  WHERE schemaname = 'public'
    AND tablename IN (
      'profiles', 'sadhana_entries', 'notification_broadcasts',
      'announcements', 'counselor_notes', 'geographic_units',
      'geographic_unit_aliases', 'staff_assignments',
      'preacher_circle_geography', 'devotee_activity_records',
      'devotee_followups', 'devotee_donations'
    )
),
unsafe_broad_policies AS (
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'table', tablename,
      'policy', policyname,
      'command', cmd,
      'roles', roles,
      'using', qual,
      'with_check', with_check
    ) ORDER BY tablename, policyname
  ), '[]'::jsonb) AS data
  FROM pg_policies
  WHERE schemaname = 'public'
    AND tablename IN (
      'profiles', 'sadhana_entries', 'notification_broadcasts',
      'counselor_notes', 'devotee_activity_records',
      'devotee_followups', 'devotee_donations'
    )
    AND lower(trim(COALESCE(qual, ''))) IN ('true', '(true)')
    AND ('authenticated' = ANY(roles) OR 'public' = ANY(roles))
),
function_permissions AS (
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'function', p.oid::regprocedure::text,
      'security_definer', p.prosecdef,
      'anon_execute', has_function_privilege('anon', p.oid, 'EXECUTE'),
      'authenticated_execute', has_function_privilege('authenticated', p.oid, 'EXECUTE'),
      'service_role_execute', has_function_privilege('service_role', p.oid, 'EXECUTE')
    ) ORDER BY p.proname, p.oid::regprocedure::text
  ), '[]'::jsonb) AS data
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname IN (
      'handle_new_user', 'get_broadcast_tokens', 'get_user_notification_feed',
      'get_my_personal_sadhana_summary', 'get_auth_preacher_id',
      'admin_create_counselee', 'my_sadhna_is_admin',
      'my_sadhna_is_super_admin', 'my_sadhna_current_preacher_circle_id',
      'my_sadhna_can_view_profile', 'my_sadhna_has_geography_scope',
      'my_sadhna_can_manage_geography', 'my_sadhna_assign_donation_receipt'
    )
),
auth_triggers AS (
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'trigger', t.tgname,
      'function', p.proname,
      'enabled', t.tgenabled <> 'D',
      'definition', pg_get_triggerdef(t.oid)
    ) ORDER BY t.tgname
  ), '[]'::jsonb) AS data
  FROM pg_trigger t
  JOIN pg_class c ON c.oid = t.tgrelid
  JOIN pg_namespace n ON n.oid = c.relnamespace
  JOIN pg_proc p ON p.oid = t.tgfoid
  WHERE n.nspname = 'auth'
    AND c.relname = 'users'
    AND NOT t.tgisinternal
),
module_triggers AS (
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'table', c.relname,
      'trigger', t.tgname,
      'function', p.proname,
      'enabled', t.tgenabled <> 'D'
    ) ORDER BY c.relname, t.tgname
  ), '[]'::jsonb) AS data
  FROM pg_trigger t
  JOIN pg_class c ON c.oid = t.tgrelid
  JOIN pg_namespace n ON n.oid = c.relnamespace
  JOIN pg_proc p ON p.oid = t.tgfoid
  WHERE n.nspname = 'public'
    AND c.relname IN (
      'devotee_activity_records', 'devotee_followups', 'devotee_donations'
    )
    AND NOT t.tgisinternal
),
profile_fk AS (
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'constraint', conname,
      'definition', pg_get_constraintdef(oid)
    ) ORDER BY conname
  ), '[]'::jsonb) AS data
  FROM pg_constraint
  WHERE conrelid = 'public.profiles'::regclass
    AND contype = 'f'
    AND (pg_get_constraintdef(oid) ILIKE '%preacher_id%'
      OR pg_get_constraintdef(oid) ILIKE '%geography_unit_id%')
),
summary AS (
  SELECT jsonb_build_object(
    'audit_timestamp', now(),
    'application_profile_counts', (SELECT data FROM role_counts),
    'missing_auth_profiles', (
      SELECT count(*)
      FROM auth.users u
      LEFT JOIN public.profiles p ON p.id = u.id
      WHERE p.id IS NULL
    ),
    'legacy_misspelled_role_profiles', (
      SELECT count(*) FROM public.profiles WHERE role::text = 'counsellee'
    ),
    'table_status', (SELECT data FROM table_status),
    'sensitive_tables_with_true_select_policy', (SELECT data FROM unsafe_broad_policies),
    'relevant_policy_definitions', (SELECT data FROM policy_details),
    'function_execute_permissions', (SELECT data FROM function_permissions),
    'auth_user_triggers', (SELECT data FROM auth_triggers),
    'life_journey_updated_at_and_receipt_triggers', (SELECT data FROM module_triggers),
    'profile_geography_and_preacher_foreign_keys', (SELECT data FROM profile_fk),
    'sadhana_user_date_unique_constraints', (
      SELECT COALESCE(jsonb_agg(
        jsonb_build_object('name', conname, 'definition', pg_get_constraintdef(oid))
        ORDER BY conname
      ), '[]'::jsonb)
      FROM pg_constraint
      WHERE conrelid = 'public.sadhana_entries'::regclass
        AND contype = 'u'
        AND pg_get_constraintdef(oid) ILIKE '%(user_id, entry_date)%'
    ),
    'donation_receipt_sequence_exists',
      to_regclass('public.my_sadhna_donation_receipt_seq') IS NOT NULL,
    'donation_receipt_unique_index_exists', EXISTS (
      SELECT 1 FROM pg_indexes
      WHERE schemaname = 'public'
        AND tablename = 'devotee_donations'
        AND indexname = 'devotee_donations_receipt_number_uq'
    )
  ) AS result
)
SELECT jsonb_pretty(result) AS build44_release_readiness_audit
FROM summary;
