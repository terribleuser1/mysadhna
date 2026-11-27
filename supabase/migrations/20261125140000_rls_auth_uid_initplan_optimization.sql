-- Performance-only RLS optimization.
-- Wrap direct auth.uid() calls in scalar subqueries so PostgreSQL
-- can evaluate the stable identity function once per statement.
-- Authorization logic and policy membership remain unchanged.

DO $migration$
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
  p record;
  alter_sql text;
BEGIN
  SELECT count(*)
    INTO found_count
  FROM pg_policies
  WHERE schemaname = 'public'
    AND policyname = ANY(expected_policies);

  IF found_count <> cardinality(expected_policies) THEN
    RAISE EXCEPTION
      'Expected % policies, found %. Aborting.',
      cardinality(expected_policies), found_count;
  END IF;

  FOR p IN
    SELECT schemaname, tablename, policyname, qual, with_check
    FROM pg_policies
    WHERE schemaname = 'public'
      AND policyname = ANY(expected_policies)
    ORDER BY tablename, policyname
  LOOP
    IF position('auth.uid()' IN
      coalesce(p.qual, '') || ' ' || coalesce(p.with_check, '')
    ) = 0 THEN
      RAISE EXCEPTION
        'Expected auth.uid() reference missing in policy %',
        p.policyname;
    END IF;

    alter_sql := format(
      'ALTER POLICY %I ON %I.%I',
      p.policyname, p.schemaname, p.tablename
    );

    IF p.qual IS NOT NULL THEN
      alter_sql := alter_sql || format(
        ' USING (%s)',
        replace(p.qual, 'auth.uid()', '(SELECT auth.uid())')
      );
    END IF;

    IF p.with_check IS NOT NULL THEN
      alter_sql := alter_sql || format(
        ' WITH CHECK (%s)',
        replace(p.with_check, 'auth.uid()', '(SELECT auth.uid())')
      );
    END IF;

    EXECUTE alter_sql;
  END LOOP;
END;
$migration$;
