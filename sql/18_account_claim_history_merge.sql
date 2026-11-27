-- MY SADHNA — BUILD 50 / PHASE C1
-- Secure one-time account claiming and complete identity-history merge.
-- Requires the already-installed SQL14, SQL15, SQL16 and SQL17 migrations.
-- Additive: no existing devotee, Auth account, Sadhana row or history is deleted
-- except the temporary empty login-placeholder row after all related data has
-- been re-homed by the verified claim routine.

BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.devotee_account_claims') IS NULL
     OR to_regclass('public.devotees') IS NULL
     OR to_regclass('public.profiles') IS NULL
     OR to_regclass('public.sadhana_entries') IS NULL
     OR to_regclass('public.devotee_saved_sadhana_items') IS NULL
     OR to_regclass('public.devotee_sadhana_entry_items') IS NULL
     OR to_regprocedure('public.my_sadhna_can_manage_devotee(uuid)') IS NULL
     OR to_regprocedure('public.my_sadhna_complete_devotee_account_claim(uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'Build50 preflight failed. Confirm SQL14, SQL15, SQL16 and SQL17 are installed.';
  END IF;
END;
$preflight$;

-- Keep pending codes one-per-devotee/email. The Edge Function replaces any
-- previous unclaimed request for a devotee before issuing a fresh code.
ALTER TABLE public.devotee_account_claims
  ALTER COLUMN token_hash SET NOT NULL,
  ALTER COLUMN requested_email SET NOT NULL,
  ALTER COLUMN expires_at SET NOT NULL;

CREATE OR REPLACE FUNCTION public.my_sadhna_complete_devotee_account_claim(
  p_claim_id uuid,
  p_user_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $function$
DECLARE
  v_claim public.devotee_account_claims%ROWTYPE;
  v_target public.devotees%ROWTYPE;
  v_profile public.profiles%ROWTYPE;
  v_placeholder_id uuid;
  v_email text;
  v_email_confirmed_at timestamptz;
  v_item_pair record;
BEGIN
  SELECT u.email, u.email_confirmed_at
    INTO v_email, v_email_confirmed_at
  FROM auth.users u
  WHERE u.id = p_user_id;
  IF NOT FOUND OR v_email IS NULL OR v_email_confirmed_at IS NULL THEN
    RAISE EXCEPTION 'The login account must have a verified email before claiming a devotee record.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_claim
  FROM public.devotee_account_claims c
  WHERE c.id = p_claim_id
  FOR UPDATE;
  IF NOT FOUND OR v_claim.claimed_at IS NOT NULL OR v_claim.expires_at <= now() THEN
    RAISE EXCEPTION 'The account-claim request is missing, expired or already used.' USING ERRCODE = '42501';
  END IF;
  IF lower(v_claim.requested_email) <> lower(v_email) THEN
    RAISE EXCEPTION 'The verified email does not match the email invited by the devotee coordinator.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_target
  FROM public.devotees d
  WHERE d.id = v_claim.devotee_id AND d.is_active = true
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The invited devotee record is not active.' USING ERRCODE = '23503';
  END IF;
  IF v_target.account_user_id IS NOT NULL AND v_target.account_user_id <> p_user_id THEN
    RAISE EXCEPTION 'This devotee record is already linked to another login.' USING ERRCODE = '23505';
  END IF;

  SELECT * INTO v_profile
  FROM public.profiles p
  WHERE p.id = p_user_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The verified login does not have an application profile yet. Complete normal registration first.' USING ERRCODE = '23503';
  END IF;
  v_placeholder_id := v_profile.devotee_id;
  IF EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.devotee_id = v_target.id AND p.id <> p_user_id
  ) THEN
    RAISE EXCEPTION 'The permanent devotee record is already linked to another login profile.' USING ERRCODE = '23505';
  END IF;

  IF v_placeholder_id = v_target.id THEN
    UPDATE public.devotees
    SET account_user_id = p_user_id, contact_email = v_email, updated_at = now()
    WHERE id = v_target.id;
    UPDATE public.devotee_account_claims
    SET claimed_by_user_id = p_user_id, claimed_at = now()
    WHERE id = p_claim_id;
    RETURN v_target.id;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.devotees d
    WHERE d.id = v_placeholder_id AND d.account_user_id = p_user_id
  ) THEN
    RAISE EXCEPTION 'The current login is not linked to its temporary registration record.' USING ERRCODE = '23514';
  END IF;

  -- This flag is transaction-local. It permits only this trusted service-role
  -- claim routine to move a login from its empty registration record.
  PERFORM set_config('my_sadhna.allow_account_claim', 'on', true);

  -- Detach the temporary row first, then link the account to the permanent row.
  -- Temporarily null the old Sadhana user_id values so daily uniqueness cannot
  -- collide while records from both identities are merged below.
  UPDATE public.devotees
  SET account_user_id = NULL, updated_at = now()
  WHERE id = v_placeholder_id;
  UPDATE public.devotees
  SET account_user_id = p_user_id, contact_email = v_email, updated_at = now()
  WHERE id = v_target.id;
  UPDATE public.sadhana_entries
  SET user_id = NULL
  WHERE devotee_id = v_placeholder_id;

  -- Phase B1 added itemized book/seva records after the original Phase A claim
  -- function was written. Preserve the item rows before duplicate daily entries
  -- are deleted below (their foreign key uses ON DELETE CASCADE).
  FOR v_item_pair IN
    SELECT
      temp_entry.id AS temporary_entry_id,
      target_entry.id AS target_entry_id,
      coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp)
        > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp)
        AS use_temporary_items
    FROM public.sadhana_entries temp_entry
    JOIN public.sadhana_entries target_entry
      ON target_entry.devotee_id = v_target.id
     AND target_entry.entry_date = temp_entry.entry_date
    WHERE temp_entry.devotee_id = v_placeholder_id
  LOOP
    IF v_item_pair.use_temporary_items THEN
      DELETE FROM public.devotee_sadhana_entry_items
      WHERE sadhana_entry_id = v_item_pair.target_entry_id;
      UPDATE public.devotee_sadhana_entry_items
      SET sadhana_entry_id = v_item_pair.target_entry_id,
          devotee_id = v_target.id,
          updated_at = now()
      WHERE sadhana_entry_id = v_item_pair.temporary_entry_id;
    ELSE
      DELETE FROM public.devotee_sadhana_entry_items
      WHERE sadhana_entry_id = v_item_pair.temporary_entry_id;
    END IF;
  END LOOP;

  -- Preserve historical Sadhana when both records contain the same date:
  -- retain the row ID already attached to the permanent devotee and use the
  -- more recently modified values. Move audit-log references before removing
  -- the duplicate temporary row.
  UPDATE public.sadhana_audit_logs al
  SET sadhana_entry_id = target_entry.id
  FROM public.sadhana_entries temp_entry
  JOIN public.sadhana_entries target_entry
    ON target_entry.devotee_id = v_target.id
   AND target_entry.entry_date = temp_entry.entry_date
  WHERE temp_entry.devotee_id = v_placeholder_id
    AND al.sadhana_entry_id = temp_entry.id;

  UPDATE public.sadhana_entries target_entry
  SET
    wake_up_time = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.wake_up_time ELSE target_entry.wake_up_time END,
    bed_time = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.bed_time ELSE target_entry.bed_time END,
    chanting_rounds = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.chanting_rounds ELSE target_entry.chanting_rounds END,
    sp_book_reading_minutes = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.sp_book_reading_minutes ELSE target_entry.sp_book_reading_minutes END,
    sp_lecture_hearing_minutes = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.sp_lecture_hearing_minutes ELSE target_entry.sp_lecture_hearing_minutes END,
    other_hearing_minutes = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.other_hearing_minutes ELSE target_entry.other_hearing_minutes END,
    shlokas_memorized = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.shlokas_memorized ELSE target_entry.shlokas_memorized END,
    is_streak_freeze = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.is_streak_freeze ELSE target_entry.is_streak_freeze END,
    is_locked = target_entry.is_locked OR temp_entry.is_locked,
    seva_minutes = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.seva_minutes ELSE target_entry.seva_minutes END,
    wake_up_time_recorded = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.wake_up_time_recorded ELSE target_entry.wake_up_time_recorded END,
    bed_time_recorded = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.bed_time_recorded ELSE target_entry.bed_time_recorded END,
    entry_source = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.entry_source ELSE target_entry.entry_source END,
    recorded_by = coalesce(target_entry.recorded_by, temp_entry.recorded_by),
    modified_by = p_user_id,
    submission_timestamp = greatest(coalesce(target_entry.submission_timestamp, now()), coalesce(temp_entry.submission_timestamp, now())),
    last_modified_timestamp = now()
  FROM public.sadhana_entries temp_entry
  WHERE target_entry.devotee_id = v_target.id
    AND temp_entry.devotee_id = v_placeholder_id
    AND target_entry.entry_date = temp_entry.entry_date;

  DELETE FROM public.sadhana_entries temp_entry
  USING public.sadhana_entries target_entry
  WHERE temp_entry.devotee_id = v_placeholder_id
    AND target_entry.devotee_id = v_target.id
    AND target_entry.entry_date = temp_entry.entry_date;

  -- Move non-duplicate Sadhana rows to the permanent devotee ID.
  UPDATE public.sadhana_entries
  SET devotee_id = v_target.id
  WHERE devotee_id = v_placeholder_id;

  -- Re-home item rows for non-duplicate days. Duplicate-day item rows were
  -- already copied or removed according to the same last-modified winner rule
  -- used for the parent Sadhana values above.
  UPDATE public.devotee_sadhana_entry_items
  SET devotee_id = v_target.id, updated_at = now()
  WHERE devotee_id = v_placeholder_id;

  -- Merge the temporary account's base/staff roles without creating duplicate
  -- active role assignments on the permanent identity.
  DELETE FROM public.devotee_role_assignments old_assignment
  WHERE old_assignment.devotee_id = v_placeholder_id
    AND EXISTS (
      SELECT 1 FROM public.devotee_role_assignments target_assignment
      WHERE target_assignment.devotee_id = v_target.id
        AND target_assignment.role_code = old_assignment.role_code
        AND target_assignment.supervisor_assignment_id IS NOT DISTINCT FROM old_assignment.supervisor_assignment_id
        AND target_assignment.geography_unit_id IS NOT DISTINCT FROM old_assignment.geography_unit_id
        AND target_assignment.preacher_circle_id IS NOT DISTINCT FROM old_assignment.preacher_circle_id
        AND target_assignment.is_active = old_assignment.is_active
    );
  UPDATE public.devotee_role_assignments
  SET devotee_id = v_target.id
  WHERE devotee_id = v_placeholder_id;

  -- Merge reusable book/seva selections without losing either identity's
  -- active choices or sort order, then move the remaining non-duplicate rows.
  UPDATE public.devotee_saved_sadhana_items target_item
  SET label_snapshot = CASE
        WHEN source_item.updated_at > target_item.updated_at
          THEN source_item.label_snapshot ELSE target_item.label_snapshot END,
      sort_order = least(target_item.sort_order, source_item.sort_order),
      is_active = target_item.is_active OR source_item.is_active,
      created_by_user_id = coalesce(target_item.created_by_user_id, source_item.created_by_user_id),
      updated_at = greatest(target_item.updated_at, source_item.updated_at)
  FROM public.devotee_saved_sadhana_items source_item
  WHERE source_item.devotee_id = v_placeholder_id
    AND target_item.devotee_id = v_target.id
    AND target_item.item_type = source_item.item_type
    AND target_item.option_value_id = source_item.option_value_id;

  DELETE FROM public.devotee_saved_sadhana_items source_item
  USING public.devotee_saved_sadhana_items target_item
  WHERE source_item.devotee_id = v_placeholder_id
    AND target_item.devotee_id = v_target.id
    AND target_item.item_type = source_item.item_type
    AND target_item.option_value_id = source_item.option_value_id;

  UPDATE public.devotee_saved_sadhana_items
  SET devotee_id = v_target.id, updated_at = now()
  WHERE devotee_id = v_placeholder_id;

  UPDATE public.devotee_activity_records SET devotee_id = v_target.id WHERE devotee_id = v_placeholder_id;
  UPDATE public.devotee_followups SET devotee_id = v_target.id WHERE devotee_id = v_placeholder_id;
  -- If both identities have a note for the same counsellor/month, combine the
  -- text before moving the remaining rows so a legacy unique key cannot abort claim.
  UPDATE public.counselor_notes target_note
  SET note_text = concat_ws(E'\n\n', nullif(target_note.note_text, ''), nullif(source_note.note_text, '')),
      updated_at = greatest(target_note.updated_at, source_note.updated_at)
  FROM public.counselor_notes source_note
  WHERE source_note.devotee_id = v_placeholder_id
    AND target_note.devotee_id = v_target.id
    AND source_note.preacher_id = target_note.preacher_id
    AND source_note.month_year = target_note.month_year;
  DELETE FROM public.counselor_notes source_note
  USING public.counselor_notes target_note
  WHERE source_note.devotee_id = v_placeholder_id
    AND target_note.devotee_id = v_target.id
    AND source_note.preacher_id = target_note.preacher_id
    AND source_note.month_year = target_note.month_year;
  UPDATE public.counselor_notes SET devotee_id = v_target.id WHERE devotee_id = v_placeholder_id;
  UPDATE public.devotee_donations SET devotee_id = v_target.id WHERE devotee_id = v_placeholder_id;
  UPDATE public.devotee_private_comments SET target_devotee_id = v_target.id WHERE target_devotee_id = v_placeholder_id;
  UPDATE public.devotee_private_comments SET author_devotee_id = v_target.id WHERE author_devotee_id = v_placeholder_id;
  UPDATE public.donation_manager_assignment SET devotee_id = v_target.id WHERE devotee_id = v_placeholder_id;
  DELETE FROM public.devotee_account_claims WHERE devotee_id = v_placeholder_id AND id <> p_claim_id;

-- The unique account link was transferred before the history merge above.

  -- Attach the verified login to the existing permanent profile and copy its
  -- details into profiles so the old Build 44 screens remain compatible.
  -- NOTE: profile-photo-access/index.ts calls my_sadhna_replace_own_profile_photo_path_v2
  -- (the _v2 variant introduced in SQL 26). This local SQL file predates that
  -- migration and uses the base function name as a reference only; the actual
  -- deployed function in Supabase already refers to _v2. Do not revert the
  -- deployed Edge Function to _v1.
  UPDATE public.profiles p
  SET devotee_id = v_target.id,
      full_name = v_target.full_name,
      phone_number = v_target.phone_number,
      gender = v_target.gender,
      age = v_target.age,
      profession = v_target.profession,
      education = v_target.education,
      address = v_target.address,
      city = v_target.city,
      state = v_target.state,
      geography_unit_id = v_target.geography_unit_id,
      preacher_id = v_target.preacher_circle_id,
      avatar_url = v_target.avatar_url,
      avatar_badge = v_target.avatar_badge,
      -- Preserve photo storage path so private photo uploads are retained after
      -- the account claim merge (SQL 26 added avatar_storage_path to profiles).
      avatar_storage_path = coalesce(v_target.avatar_storage_path, p.avatar_storage_path),
      target_rounds = v_target.target_rounds,
      hide_name_on_leaderboard = v_target.hide_name_on_leaderboard,
      -- Preserve the photo-privacy preference from the permanent devotee record.
      hide_photo_on_leaderboard = coalesce(v_target.hide_photo_on_leaderboard, p.hide_photo_on_leaderboard),
      email = v_email,
      updated_at = now()
  WHERE p.id = p_user_id;

  -- Now that the temporary rows are gone, attach all permanent daily entries to
  -- the authenticated account for legacy Build 44 query compatibility.
  UPDATE public.sadhana_entries
  SET user_id = p_user_id
  WHERE devotee_id = v_target.id AND user_id IS NULL;

  DELETE FROM public.devotees WHERE id = v_placeholder_id;

  UPDATE public.devotee_account_claims
  SET claimed_by_user_id = p_user_id, claimed_at = now()
  WHERE id = p_claim_id;

  PERFORM set_config('my_sadhna.allow_account_claim', 'off', true);
  RETURN v_target.id;
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_complete_devotee_account_claim(uuid,uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_complete_devotee_account_claim(uuid,uuid)
  TO service_role;

COMMIT;

-- Read-only verification. Run after the migration if desired.
SELECT jsonb_build_object(
  'phase_c1', 'completed',
  'claim_table', to_regclass('public.devotee_account_claims') IS NOT NULL,
  'claim_completion_function', to_regprocedure('public.my_sadhna_complete_devotee_account_claim(uuid,uuid)') IS NOT NULL,
  'itemized_daily_merge', position('devotee_sadhana_entry_items' in pg_get_functiondef('public.my_sadhna_complete_devotee_account_claim(uuid,uuid)'::regprocedure)) > 0,
  'saved_book_seva_merge', position('devotee_saved_sadhana_items' in pg_get_functiondef('public.my_sadhna_complete_devotee_account_claim(uuid,uuid)'::regprocedure)) > 0
) AS phase_c1_verification;
