-- Read-only verification. Does not modify database objects.

DO $verify$
DECLARE
  expected_policies text[] := ARRAY[
    'my_sadhna_devotees_insert_scoped',
    'my_sadhna_profiles_insert_self',
    'my_sadhna_profiles_update_self',
    'my_sadhna_role_assignments_insert_scoped',
    'my_sadhna_broadcasts_select_recipients',
    'my_sadhna_entries_insert_self_or_assisted',
    'my_sadhna_staff_assignments_read_self',
    'my_sadhna_private_comments_insert_scoped',
    'my_sadhna_private_comments_update_author',
    'my_sadhna_activity_insert_devotee_scope',
    'my_sadhna_followups_insert_devotee_scope',
    'my_sadhna_followups_update_devotee_scope',
    'my_sadhna_notes_insert_scoped',
    'my_sadhna_notes_update_author',
    'my_sadhna_private_comments_read_author_superiors',
    'my_sadhna_notes_read_author_superiors',
    'diksha_gurus_authenticated_read',
    'my_sadhna_activity_insert_own'
  ];
  found_count integer;
  bad_policies text[];
  missing_optimized text[];
BEGIN
  SELECT count(*)
    INTO found_count
  FROM pg_policies
  WHERE schemaname = 'public'
    AND policyname = ANY(expected_policies);

  IF found_count <> cardinality(expected_policies) THEN
    RAISE EXCEPTION
      'Expected % policies, found %',
      cardinality(expected_policies), found_count;
  END IF;

  SELECT array_agg(policyname ORDER BY policyname)
    INTO bad_policies
  FROM pg_policies
  WHERE schemaname = 'public'
    AND policyname = ANY(expected_policies)
    AND regexp_replace(
      coalesce(qual, '') || ' ' || coalesce(with_check, ''),
      '\(\s*SELECT\s+auth\.uid\(\)\s*\)',
      '',
      'gi'
    ) ~* 'auth\.uid\(\)';

  IF bad_policies IS NOT NULL THEN
    RAISE EXCEPTION
      'Unoptimized direct auth.uid() calls remain: %',
      bad_policies;
  END IF;

  SELECT array_agg(policyname ORDER BY policyname)
    INTO missing_optimized
  FROM pg_policies
  WHERE schemaname = 'public'
    AND policyname = ANY(expected_policies)
    AND NOT (
      (coalesce(qual, '') || ' ' || coalesce(with_check, ''))
      ~* '\(\s*SELECT\s+auth\.uid\(\)\s*\)'
    );

  IF missing_optimized IS NOT NULL THEN
    RAISE EXCEPTION
      'Expected scalar auth.uid() subquery missing in: %',
      missing_optimized;
  END IF;

  RAISE NOTICE
    'PASS: all % targeted policies use scalar auth.uid() subqueries.',
    found_count;
END;
$verify$;

SELECT
  tablename,
  policyname,
  cmd,
  qual,
  with_check
FROM pg_policies
WHERE schemaname = 'public'
  AND policyname = ANY(ARRAY[
    'my_sadhna_devotees_insert_scoped',
    'my_sadhna_profiles_insert_self',
    'my_sadhna_profiles_update_self',
    'my_sadhna_role_assignments_insert_scoped',
    'my_sadhna_broadcasts_select_recipients',
    'my_sadhna_entries_insert_self_or_assisted',
    'my_sadhna_staff_assignments_read_self',
    'my_sadhna_private_comments_insert_scoped',
    'my_sadhna_private_comments_update_author',
    'my_sadhna_activity_insert_devotee_scope',
    'my_sadhna_followups_insert_devotee_scope',
    'my_sadhna_followups_update_devotee_scope',
    'my_sadhna_notes_insert_scoped',
    'my_sadhna_notes_update_author',
    'my_sadhna_private_comments_read_author_superiors',
    'my_sadhna_notes_read_author_superiors',
    'diksha_gurus_authenticated_read',
    'my_sadhna_activity_insert_own'
  ])
ORDER BY tablename, policyname;
