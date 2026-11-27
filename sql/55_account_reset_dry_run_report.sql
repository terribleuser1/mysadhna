-- My Sadhna SQL55: Read-Only Account-Reset Dry-Run & Pre-Reset Backup Report.
--
-- SAFETY:
-- - STRICTLY READ-ONLY. Executes ZERO INSERT/UPDATE/DELETE/TRUNCATE statements.
-- - Requires an explicit target allowlist (empty by default -> raises safety stop).
-- - Refuses Super Admin accounts, Donation Managers, ambiguous devotee links,
--   and any account carrying protected financial or organizational history.
-- - Do NOT execute account resets without explicit user approval and offline backup.

DO $dry_run$
DECLARE
  -- Populate ONLY with explicitly approved target pairs:
  -- e.g. ARRAY[ROW('00000000-0000-0000-0000-000000000000'::uuid, 'user@example.com')]
  v_allowlist_user_ids uuid[] := ARRAY[]::uuid[];
  v_allowlist_emails text[] := ARRAY[]::text[];
  v_mode text := 'dry_run_only'; -- 'unlink_login' | 'purge_test_account' | 'dry_run_only'

  v_idx integer;
  v_uid uuid;
  v_expected_email text;
  v_actual_email text;
  v_profile_role text;
  v_profile_devotee_id uuid;
  v_devotee_count integer;
  v_linked_devotee_id uuid;
  v_is_super_admin boolean;
  v_is_donation_manager boolean;
  v_donation_count bigint;
  v_org_history_count bigint;
  v_subordinate_count bigint;
  v_restrict_summary jsonb;
  v_report jsonb := '[]'::jsonb;
BEGIN
  IF coalesce(array_length(v_allowlist_user_ids, 1), 0) = 0
     OR array_length(v_allowlist_user_ids, 1) IS DISTINCT FROM array_length(v_allowlist_emails, 1) THEN
    RAISE EXCEPTION
      'DRY-RUN STOP: Explicit target allowlist is empty or mismatched. No accounts approved for reset.';
  END IF;

  FOR v_idx IN 1..array_length(v_allowlist_user_ids, 1) LOOP
    v_uid := v_allowlist_user_ids[v_idx];
    v_expected_email := lower(btrim(coalesce(v_allowlist_emails[v_idx], '')));

    SELECT lower(email) INTO v_actual_email
    FROM auth.users WHERE id = v_uid;

    IF v_actual_email IS NULL THEN
      RAISE EXCEPTION 'AMBIGUITY STOP: Target Auth user % not found.', v_uid;
    END IF;
    IF v_actual_email IS DISTINCT FROM v_expected_email THEN
      RAISE EXCEPTION 'AMBIGUITY STOP: Auth email mismatch for % (expected %, found %).',
        v_uid, v_expected_email, v_actual_email;
    END IF;

    SELECT p.role::text, p.devotee_id
      INTO v_profile_role, v_profile_devotee_id
    FROM public.profiles p WHERE p.id = v_uid;

    SELECT count(*), min(d.id)
      INTO v_devotee_count, v_linked_devotee_id
    FROM public.devotees d WHERE d.account_user_id = v_uid;

    IF v_devotee_count > 1 THEN
      RAISE EXCEPTION 'AMBIGUITY STOP: Multiple devotees (%) linked to Auth user %.', v_devotee_count, v_uid;
    END IF;
    IF v_profile_devotee_id IS NOT NULL AND v_linked_devotee_id IS NOT NULL
       AND v_profile_devotee_id IS DISTINCT FROM v_linked_devotee_id THEN
      RAISE EXCEPTION 'AMBIGUITY STOP: profiles.devotee_id (%) differs from devotees.account_user_id link (%) for user %.',
        v_profile_devotee_id, v_linked_devotee_id, v_uid;
    END IF;

    v_linked_devotee_id := coalesce(v_profile_devotee_id, v_linked_devotee_id);

    SELECT (
      v_profile_role = 'super_admin'
      OR EXISTS (
        SELECT 1 FROM public.devotee_role_assignments a
        WHERE a.devotee_id = v_linked_devotee_id
          AND a.role_code = 'super_admin'
      )
    ) INTO v_is_super_admin;

    IF v_is_super_admin THEN
      RAISE EXCEPTION 'PROTECTION STOP: Target % (%) is a protected Super Admin account.', v_uid, v_actual_email;
    END IF;

    SELECT EXISTS (
      SELECT 1 FROM public.donation_manager_assignment dma
      WHERE dma.devotee_id = v_linked_devotee_id
    ) INTO v_is_donation_manager;

    SELECT (
      (SELECT count(*) FROM public.devotee_donations WHERE recorded_by = v_uid)
      + (SELECT count(*) FROM public.devotee_donations WHERE devotee_id = v_linked_devotee_id)
    ) INTO v_donation_count;

    SELECT (
      (SELECT count(*) FROM public.my_sadhna_area_announcements WHERE created_by_user_id = v_uid OR created_by_devotee_id = v_linked_devotee_id)
      + (SELECT count(*) FROM public.my_sadhna_area_events WHERE created_by_user_id = v_uid OR created_by_devotee_id = v_linked_devotee_id)
      + (SELECT count(*) FROM public.my_sadhna_diksha_guru_assignment_audit WHERE target_devotee_id = v_linked_devotee_id)
    ) INTO v_org_history_count;

    SELECT count(*) INTO v_subordinate_count
    FROM public.devotee_role_assignments child
    JOIN public.devotee_role_assignments sup ON sup.id = child.supervisor_assignment_id
    WHERE sup.devotee_id = v_linked_devotee_id;

    v_restrict_summary := jsonb_build_object(
      'auth_users_restrict', jsonb_build_object(
        'devotee_account_claims_requested_by', (SELECT count(*) FROM public.devotee_account_claims WHERE requested_by_user_id = v_uid),
        'devotee_activity_records_recorded_by', (SELECT count(*) FROM public.devotee_activity_records WHERE recorded_by = v_uid),
        'devotee_donations_recorded_by', (SELECT count(*) FROM public.devotee_donations WHERE recorded_by = v_uid),
        'devotee_followups_assigned_to', (SELECT count(*) FROM public.devotee_followups WHERE assigned_to = v_uid),
        'devotee_followups_assigned_by', (SELECT count(*) FROM public.devotee_followups WHERE assigned_by = v_uid),
        'devotee_private_comments_author_user', (SELECT count(*) FROM public.devotee_private_comments WHERE author_user_id = v_uid),
        'donation_manager_assignment_assigned_by', (SELECT count(*) FROM public.donation_manager_assignment WHERE assigned_by_user_id = v_uid),
        'area_announcements_created_by_user', (SELECT count(*) FROM public.my_sadhna_area_announcements WHERE created_by_user_id = v_uid),
        'area_events_created_by_user', (SELECT count(*) FROM public.my_sadhna_area_events WHERE created_by_user_id = v_uid)
      ),
      'devotees_restrict', jsonb_build_object(
        'profiles', (SELECT count(*) FROM public.profiles WHERE devotee_id = v_linked_devotee_id),
        'sadhana_entries', (SELECT count(*) FROM public.sadhana_entries WHERE devotee_id = v_linked_devotee_id),
        'sadhana_entry_items', (SELECT count(*) FROM public.devotee_sadhana_entry_items WHERE devotee_id = v_linked_devotee_id),
        'activity_records', (SELECT count(*) FROM public.devotee_activity_records WHERE devotee_id = v_linked_devotee_id),
        'followups', (SELECT count(*) FROM public.devotee_followups WHERE devotee_id = v_linked_devotee_id),
        'counselor_notes', (SELECT count(*) FROM public.counselor_notes WHERE devotee_id = v_linked_devotee_id),
        'private_comments_target', (SELECT count(*) FROM public.devotee_private_comments WHERE target_devotee_id = v_linked_devotee_id),
        'private_comments_author', (SELECT count(*) FROM public.devotee_private_comments WHERE author_devotee_id = v_linked_devotee_id),
        'achievement_awards', (SELECT count(*) FROM public.my_sadhna_achievement_awards WHERE devotee_id = v_linked_devotee_id),
        'achievement_audit', (SELECT count(*) FROM public.my_sadhna_achievement_audit WHERE devotee_id = v_linked_devotee_id),
        'diksha_guru_audit', (SELECT count(*) FROM public.my_sadhna_diksha_guru_assignment_audit WHERE target_devotee_id = v_linked_devotee_id)
      ),
      'role_assignment_subordinates', v_subordinate_count
    );

    v_report := v_report || jsonb_build_array(jsonb_build_object(
      'user_id', v_uid,
      'email', v_actual_email,
      'devotee_id', v_linked_devotee_id,
      'profile_role', v_profile_role,
      'is_donation_manager', v_is_donation_manager,
      'donation_history_count', v_donation_count,
      'organizational_history_count', v_org_history_count,
      'dependencies', v_restrict_summary,
      'purge_blocked', (v_is_donation_manager OR v_donation_count > 0 OR v_org_history_count > 0 OR v_subordinate_count > 0),
      'mode', v_mode
    ));
  END LOOP;

  RAISE NOTICE 'ACCOUNT RESET DRY-RUN REPORT: %', v_report::text;
END;
$dry_run$;
