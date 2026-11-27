-- My Sadhna SQL54: Rollback-only Disabled-Role & Authorization Matrix Verification.
--
-- SAFETY:
-- - Uses ONLY synthetic fixture rows created inside this transaction.
-- - Never creates, alters, or deletes any production account.
-- - Ends unconditionally with ROLLBACK and contains NO COMMIT.
-- - Must be run in a single transaction (psql -v ON_ERROR_STOP=1 -f sql/54_verify_disabled_role_matrix.sql).

BEGIN;

DO $matrix$
DECLARE
  v_today date := public.my_sadhna_business_date();

  -- Synthetic geography & circle IDs
  v_country_id uuid := 'aaaaaaaa-0000-4000-8000-000000000101';
  v_state_id uuid := 'aaaaaaaa-0000-4000-8000-000000000102';
  v_district_id uuid := 'aaaaaaaa-0000-4000-8000-000000000103';
  v_subdiv_id uuid := 'aaaaaaaa-0000-4000-8000-000000000104';
  v_other_district_id uuid := 'aaaaaaaa-0000-4000-8000-000000000105';
  v_circle_a_id uuid := 'aaaaaaaa-0000-4000-8000-000000000201';
  v_circle_b_id uuid := 'aaaaaaaa-0000-4000-8000-000000000202';

  -- Synthetic user / devotee IDs (profiles.devotee_id = auth.users.id via trigger)
  v_u_sub_preacher uuid := 'aaaaaaaa-0000-4000-8000-000000001001';
  v_u_counsellor uuid := 'aaaaaaaa-0000-4000-8000-000000001002';
  v_u_district uuid := 'aaaaaaaa-0000-4000-8000-000000001003';
  v_u_mentor uuid := 'aaaaaaaa-0000-4000-8000-000000001004';
  v_u_caretaker uuid := 'aaaaaaaa-0000-4000-8000-000000001005';
  v_u_admin uuid := 'aaaaaaaa-0000-4000-8000-000000001006';
  v_u_accountant uuid := 'aaaaaaaa-0000-4000-8000-000000001007';
  v_u_custom uuid := 'aaaaaaaa-0000-4000-8000-000000001008';
  v_u_multi uuid := 'aaaaaaaa-0000-4000-8000-000000001009';
  v_u_target uuid := 'aaaaaaaa-0000-4000-8000-000000001010';
  v_u_outside uuid := 'aaaaaaaa-0000-4000-8000-000000001011';

  -- Role assignment IDs
  v_asgn_sub_preacher uuid := 'aaaaaaaa-0000-4000-8000-000000002001';
  v_asgn_counsellor uuid := 'aaaaaaaa-0000-4000-8000-000000002002';
  v_asgn_district uuid := 'aaaaaaaa-0000-4000-8000-000000002003';
  v_asgn_mentor uuid := 'aaaaaaaa-0000-4000-8000-000000002004';
  v_asgn_caretaker uuid := 'aaaaaaaa-0000-4000-8000-000000002005';
  v_asgn_admin uuid := 'aaaaaaaa-0000-4000-8000-000000002006';
  v_asgn_accountant uuid := 'aaaaaaaa-0000-4000-8000-000000002007';
  v_asgn_custom uuid := 'aaaaaaaa-0000-4000-8000-000000002008';
  v_asgn_multi_active uuid := 'aaaaaaaa-0000-4000-8000-000000002009';
  v_asgn_multi_disabled uuid := 'aaaaaaaa-0000-4000-8000-000000002010';

  -- Content fixture IDs
  v_sadhana_id uuid := 'aaaaaaaa-0000-4000-8000-000000003001';
  v_activity_id uuid := 'aaaaaaaa-0000-4000-8000-000000003002';
  v_followup_id uuid := 'aaaaaaaa-0000-4000-8000-000000003003';
  v_comment_id uuid := 'aaaaaaaa-0000-4000-8000-000000003004';
  v_note_id uuid := 'aaaaaaaa-0000-4000-8000-000000003005';
  v_donation_id uuid := 'aaaaaaaa-0000-4000-8000-000000003006';
  v_announcement_id uuid := 'aaaaaaaa-0000-4000-8000-000000003007';
  v_event_id uuid := 'aaaaaaaa-0000-4000-8000-000000003008';
  v_guidance_id uuid;

  v_count bigint;
  v_bool boolean;
  v_json jsonb;
  v_uuid uuid;
  v_role_code text;
  v_uid uuid;
BEGIN
  -- 1. Geography & Circle Fixtures
  INSERT INTO public.geographic_units (id, unit_type, name, parent_id, code_source, is_active, is_provisional, metadata)
  VALUES
    (v_country_id, 'country', 'Matrix Country', NULL, 'manual', true, false, '{}'::jsonb),
    (v_state_id, 'state', 'Matrix State', v_country_id, 'manual', true, false, '{}'::jsonb),
    (v_district_id, 'district', 'Matrix District', v_state_id, 'manual', true, false, '{}'::jsonb),
    (v_subdiv_id, 'subdivision', 'Matrix Subdivision', v_district_id, 'manual', true, false, '{}'::jsonb),
    (v_other_district_id, 'district', 'Outside District', v_state_id, 'manual', true, false, '{}'::jsonb);

  INSERT INTO public.preachers (id, code_suffix, display_title, is_active)
  VALUES
    (v_circle_a_id, 'MTXA', 'Matrix Circle A', true),
    (v_circle_b_id, 'MTXB', 'Matrix Circle B', true);

  INSERT INTO public.preacher_circle_geography (preacher_circle_id, geography_unit_id, coverage_type, is_active)
  VALUES (v_circle_a_id, v_subdiv_id, 'primary', true);

  -- 2. Custom role fixtures (one active custom role, one disabled custom role)
  INSERT INTO public.app_roles (role_code, display_name, role_kind, hierarchy_level, is_system_role, is_active)
  VALUES
    ('matrix_custom_lead', 'Matrix Custom Lead', 'hierarchical', 650, false, true),
    ('matrix_disabled_lead', 'Matrix Disabled Lead', 'hierarchical', 850, false, false);

  INSERT INTO public.app_role_permissions (role_code, permission_code)
  VALUES
    ('matrix_custom_lead', 'devotees.view'),
    ('matrix_custom_lead', 'devotees.manage'),
    ('matrix_custom_lead', 'sadhana.view'),
    ('matrix_custom_lead', 'sadhana.record_assisted'),
    ('matrix_custom_lead', 'roles.assign_subordinates'),
    ('matrix_custom_lead', 'announcements.create'),
    ('matrix_custom_lead', 'calendar.events.create'),
    ('matrix_custom_lead', 'comments.create'),
    ('matrix_custom_lead', 'comments.view_superior'),
    ('matrix_disabled_lead', 'devotees.view'),
    ('matrix_disabled_lead', 'devotees.manage'),
    ('matrix_disabled_lead', 'roles.assign_subordinates'),
    ('matrix_disabled_lead', 'comments.view_superior');

  -- 3. Synthetic Auth users (triggers create profiles -> devotees -> base 'devotee' assignment)
  FOREACH v_uid IN ARRAY ARRAY[
    v_u_sub_preacher, v_u_counsellor, v_u_district, v_u_mentor, v_u_caretaker,
    v_u_admin, v_u_accountant, v_u_custom, v_u_multi, v_u_target, v_u_outside
  ] LOOP
    INSERT INTO auth.users (
      id, instance_id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data, is_sso_user, is_anonymous, created_at, updated_at
    ) VALUES (
      v_uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
      'matrix_' || replace(v_uid::text, '-', '') || '@example.test',
      '$2a$10$matrixplaceholderhash00000000000000000000000000000000',
      now(), '{"provider":"email","providers":["email"]}'::jsonb,
      jsonb_build_object('full_name', 'Matrix User ' || right(v_uid::text, 4)),
      false, false, now(), now()
    );
  END LOOP;

  -- Deliberately populate stale legacy profiles.role values to verify that
  -- disabled/revoked/expired canonical roles are NOT bypassed via profiles.role.
  PERFORM set_config('my_sadhna.profile_sync', 'on', true);
  UPDATE public.profiles SET role = 'preacher', preacher_id = v_circle_a_id, geography_unit_id = v_subdiv_id WHERE id = v_u_sub_preacher;
  UPDATE public.profiles SET role = 'admin', geography_unit_id = v_district_id WHERE id = v_u_admin;
  UPDATE public.profiles SET role = 'counselee', preacher_id = v_circle_a_id, geography_unit_id = v_subdiv_id WHERE id = v_u_target;
  UPDATE public.profiles SET role = 'counselee', preacher_id = v_circle_b_id, geography_unit_id = v_other_district_id WHERE id = v_u_outside;
  PERFORM set_config('my_sadhna.profile_sync', 'off', true);

  UPDATE public.devotees SET geography_unit_id = v_subdiv_id, preacher_circle_id = v_circle_a_id, is_approved = true, is_active = true
  WHERE id IN (v_u_target, v_u_sub_preacher, v_u_counsellor, v_u_mentor, v_u_caretaker, v_u_custom, v_u_multi);
  UPDATE public.devotees SET geography_unit_id = v_district_id, is_approved = true, is_active = true
  WHERE id IN (v_u_district, v_u_admin);
  UPDATE public.devotees SET geography_unit_id = v_other_district_id, preacher_circle_id = v_circle_b_id, is_approved = true, is_active = true
  WHERE id = v_u_outside;

  -- 4. Role assignments across all tested roles + multi-role scenario
  INSERT INTO public.devotee_role_assignments (
    id, devotee_id, role_code, geography_unit_id, preacher_circle_id, is_active, starts_on
  ) VALUES
    (v_asgn_admin, v_u_admin, 'administrator', v_district_id, NULL, true, v_today),
    (v_asgn_district, v_u_district, 'district_counsellor', v_district_id, NULL, true, v_today),
    (v_asgn_counsellor, v_u_counsellor, 'counsellor', v_subdiv_id, NULL, true, v_today),
    (v_asgn_sub_preacher, v_u_sub_preacher, 'sub_preacher', NULL, v_circle_a_id, true, v_today),
    (v_asgn_mentor, v_u_mentor, 'mentor', v_subdiv_id, NULL, true, v_today),
    (v_asgn_caretaker, v_u_caretaker, 'caretaker', v_subdiv_id, NULL, true, v_today),
    (v_asgn_accountant, v_u_accountant, 'accountant', NULL, NULL, true, v_today),
    (v_asgn_custom, v_u_custom, 'matrix_custom_lead', v_subdiv_id, v_circle_a_id, true, v_today),
    (v_asgn_multi_active, v_u_multi, 'matrix_custom_lead', v_subdiv_id, v_circle_a_id, true, v_today),
    (v_asgn_multi_disabled, v_u_multi, 'matrix_disabled_lead', v_other_district_id, NULL, true, v_today);

  -- Attach target devotee's base role beneath mentor so superior-chain checks traverse it
  UPDATE public.devotee_role_assignments
  SET supervisor_assignment_id = v_asgn_mentor
  WHERE devotee_id = v_u_target AND role_code = 'devotee';

  -- Link multi-role user's disabled branch subordinate on outside district
  UPDATE public.devotee_role_assignments
  SET supervisor_assignment_id = v_asgn_multi_disabled
  WHERE devotee_id = v_u_outside AND role_code = 'devotee';

  -- 5. Content fixtures for RLS & RPC verification
  INSERT INTO public.sadhana_entries (
    id, user_id, devotee_id, entry_date, wake_up_time, bed_time, chanting_rounds,
    sp_book_reading_minutes, sp_lecture_hearing_minutes, other_hearing_minutes,
    calculated_score, recorded_by, modified_by, entry_source
  ) VALUES (
    v_sadhana_id, v_u_target, v_u_target, v_today, '04:30', '21:30', 16,
    30, 30, 15, 100.00, v_u_target, v_u_target, 'self'
  );

  INSERT INTO public.devotee_activity_records (id, devotee_id, activity_type, activity_date, title, recorded_by)
  VALUES (v_activity_id, v_u_target, 'seva', v_today, 'Matrix Seva', v_u_target);

  INSERT INTO public.devotee_followups (id, devotee_id, assigned_to, assigned_by, title)
  VALUES (v_followup_id, v_u_target, v_u_sub_preacher, v_u_sub_preacher, 'Matrix Followup');

  INSERT INTO public.devotee_private_comments (id, target_devotee_id, author_devotee_id, author_user_id, comment_text)
  VALUES (v_comment_id, v_u_target, v_u_mentor, v_u_mentor, 'Matrix private note');

  INSERT INTO public.counselor_notes (id, devotee_id, preacher_id, month_year, note_text)
  VALUES (v_note_id, v_u_target, v_u_sub_preacher, to_char(v_today, 'YYYY-MM'), 'Matrix counselor note');

  INSERT INTO public.devotee_donations (
    id, devotee_id, amount, currency, donation_date, purpose, payment_method, status,
    recorded_by, primary_geography_unit_id, preacher_circle_id
  ) VALUES (
    v_donation_id, v_u_target, 501.00, 'INR', v_today, 'General', 'cash', 'recorded',
    v_u_accountant, v_district_id, v_circle_a_id
  );

  INSERT INTO public.my_sadhna_area_announcements (
    id, title, message, target_geography_unit_id, created_by_devotee_id, created_by_user_id
  ) VALUES (
    v_announcement_id, 'Outside District Notice', 'Test', v_other_district_id, v_u_outside, v_u_outside
  );

  INSERT INTO public.my_sadhna_area_events (
    id, title, description, category, starts_at, venue, location_details,
    target_geography_unit_id, created_by_devotee_id, created_by_user_id
  ) VALUES (
    v_event_id, 'Outside District Event', 'Desc', 'Other Local Event', now() + interval '1 day',
    'Hall', 'Details', v_other_district_id, v_u_outside, v_u_outside
  );

  -- 6. Verify ALL active hierarchical/special roles grant expected access
  FOREACH v_role_code IN ARRAY ARRAY[
    'sub_preacher', 'counsellor', 'district_counsellor', 'mentor', 'caretaker', 'administrator', 'matrix_custom_lead'
  ] LOOP
    v_uid := CASE v_role_code
      WHEN 'sub_preacher' THEN v_u_sub_preacher
      WHEN 'counsellor' THEN v_u_counsellor
      WHEN 'district_counsellor' THEN v_u_district
      WHEN 'mentor' THEN v_u_mentor
      WHEN 'caretaker' THEN v_u_caretaker
      WHEN 'administrator' THEN v_u_admin
      WHEN 'matrix_custom_lead' THEN v_u_custom
    END;

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_uid::text, true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

    IF NOT public.my_sadhna_has_permission('devotees.view') THEN
      RAISE EXCEPTION 'MATRIX FAIL: active % should have devotees.view', v_role_code;
    END IF;
    IF NOT public.my_sadhna_can_access_devotee(v_u_target, 'devotees.view') THEN
      RAISE EXCEPTION 'MATRIX FAIL: active % should access target devotee', v_role_code;
    END IF;
    SELECT count(*) INTO v_count FROM public.devotees WHERE id = v_u_target;
    IF v_count <> 1 THEN
      RAISE EXCEPTION 'MATRIX FAIL: active % RLS devotees SELECT expected 1, got %', v_role_code, v_count;
    END IF;
    SELECT count(*) INTO v_count FROM public.sadhana_entries WHERE id = v_sadhana_id;
    IF v_count <> 1 THEN
      RAISE EXCEPTION 'MATRIX FAIL: active % RLS sadhana_entries SELECT expected 1, got %', v_role_code, v_count;
    END IF;

    RESET ROLE;
  END LOOP;

  -- Verify District Counsellor can manage additional guidance while active
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub', v_u_district::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  IF NOT public.my_sadhna_can_manage_additional_guidance() THEN
    RAISE EXCEPTION 'MATRIX FAIL: active district_counsellor should manage additional guidance';
  END IF;
  SELECT public.my_sadhna_assign_additional_guidance(v_u_target, v_asgn_mentor, 'additional_mentor', 'matrix') INTO v_guidance_id;
  IF v_guidance_id IS NULL THEN
    RAISE EXCEPTION 'MATRIX FAIL: district_counsellor failed to assign additional guidance';
  END IF;
  RESET ROLE;

  -- 7. Disabled Role Matrix (app_roles.is_active = false) across ALL tested roles
  FOREACH v_role_code IN ARRAY ARRAY[
    'sub_preacher', 'counsellor', 'district_counsellor', 'mentor', 'caretaker', 'administrator', 'accountant', 'matrix_custom_lead'
  ] LOOP
    v_uid := CASE v_role_code
      WHEN 'sub_preacher' THEN v_u_sub_preacher
      WHEN 'counsellor' THEN v_u_counsellor
      WHEN 'district_counsellor' THEN v_u_district
      WHEN 'mentor' THEN v_u_mentor
      WHEN 'caretaker' THEN v_u_caretaker
      WHEN 'administrator' THEN v_u_admin
      WHEN 'accountant' THEN v_u_accountant
      WHEN 'matrix_custom_lead' THEN v_u_custom
    END;

    UPDATE public.app_roles SET is_active = false WHERE role_code = v_role_code;

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_uid::text, true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

    IF v_role_code = 'accountant' THEN
      IF public.my_sadhna_can_view_donations()
         OR public.my_sadhna_can_add_donations()
         OR public.my_sadhna_can_edit_donations()
         OR public.my_sadhna_can_manage_donations() THEN
        RAISE EXCEPTION 'MATRIX FAIL: disabled accountant retained donation capabilities';
      END IF;
      SELECT count(*) INTO v_count FROM public.devotee_donations WHERE id = v_donation_id;
      IF v_count <> 0 THEN
        RAISE EXCEPTION 'MATRIX FAIL: disabled accountant saw donation row via RLS';
      END IF;
    ELSE
      IF public.my_sadhna_has_permission('devotees.view')
         OR public.my_sadhna_has_permission('devotees.manage')
         OR public.my_sadhna_can_access_devotee(v_u_target, 'devotees.view')
         OR public.my_sadhna_has_geography_scope(v_subdiv_id, 'devotees.manage')
         OR public.my_sadhna_is_admin() THEN
        RAISE EXCEPTION 'MATRIX FAIL: disabled role % retained RPC permission', v_role_code;
      END IF;

      SELECT public.my_sadhna_can_create_counselee(v_circle_a_id) INTO v_json;
      IF (v_json->>'allowed')::boolean IS TRUE THEN
        RAISE EXCEPTION 'MATRIX FAIL: disabled role % allowed create-counselee', v_role_code;
      END IF;

      SELECT public.my_sadhna_get_broadcast_capabilities() INTO v_json;
      IF (v_json->>'can_broadcast')::boolean IS TRUE THEN
        RAISE EXCEPTION 'MATRIX FAIL: disabled role % allowed broadcast', v_role_code;
      END IF;

      IF public.my_sadhna_can_manage_additional_guidance() THEN
        RAISE EXCEPTION 'MATRIX FAIL: disabled role % retained additional guidance', v_role_code;
      END IF;

      SELECT count(*) INTO v_count FROM public.devotees WHERE id = v_u_target;
      IF v_count <> 0 THEN
        RAISE EXCEPTION 'MATRIX FAIL: disabled role % saw target devotee via RLS', v_role_code;
      END IF;
      SELECT count(*) INTO v_count FROM public.sadhana_entries WHERE id = v_sadhana_id;
      IF v_count <> 0 THEN
        RAISE EXCEPTION 'MATRIX FAIL: disabled role % saw target sadhana via RLS', v_role_code;
      END IF;
      SELECT count(*) INTO v_count FROM public.devotee_activity_records WHERE id = v_activity_id;
      IF v_count <> 0 THEN
        RAISE EXCEPTION 'MATRIX FAIL: disabled role % saw activity via RLS', v_role_code;
      END IF;
      SELECT count(*) INTO v_count FROM public.devotee_private_comments WHERE id = v_comment_id;
      IF v_count <> 0 THEN
        RAISE EXCEPTION 'MATRIX FAIL: disabled role % saw private comment via RLS', v_role_code;
      END IF;
      SELECT count(*) INTO v_count FROM public.counselor_notes WHERE id = v_note_id;
      IF v_count <> 0 THEN
        RAISE EXCEPTION 'MATRIX FAIL: disabled role % saw counselor note via RLS', v_role_code;
      END IF;
    END IF;

    RESET ROLE;
    UPDATE public.app_roles SET is_active = true WHERE role_code = v_role_code;
  END LOOP;

  -- 8. Revoked Assignment Matrix (devotee_role_assignments.is_active = false)
  UPDATE public.devotee_role_assignments SET is_active = false
  WHERE id IN (v_asgn_sub_preacher, v_asgn_counsellor, v_asgn_district, v_asgn_admin, v_asgn_accountant, v_asgn_custom);

  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub', v_u_sub_preacher::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  IF public.my_sadhna_can_access_devotee(v_u_target, 'devotees.view')
     OR (public.my_sadhna_can_create_counselee(v_circle_a_id)->>'allowed')::boolean
     OR (public.my_sadhna_get_broadcast_capabilities()->>'can_broadcast')::boolean THEN
    RAISE EXCEPTION 'MATRIX FAIL: revoked sub_preacher retained access despite stale profiles.role';
  END IF;
  PERFORM set_config('request.jwt.claim.sub', v_u_admin::text, true);
  IF public.my_sadhna_is_admin() OR public.my_sadhna_has_permission('devotees.manage') THEN
    RAISE EXCEPTION 'MATRIX FAIL: revoked administrator retained access despite stale profiles.role';
  END IF;
  PERFORM set_config('request.jwt.claim.sub', v_u_accountant::text, true);
  IF public.my_sadhna_can_view_donations() OR public.my_sadhna_can_add_donations() THEN
    RAISE EXCEPTION 'MATRIX FAIL: revoked accountant retained donation access';
  END IF;
  RESET ROLE;

  -- 9. Expired Assignment Matrix (ends_on = v_today - 1)
  UPDATE public.devotee_role_assignments
  SET is_active = true, starts_on = v_today - 10, ends_on = v_today - 1
  WHERE id IN (v_asgn_sub_preacher, v_asgn_counsellor, v_asgn_district, v_asgn_admin, v_asgn_accountant, v_asgn_custom);

  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub', v_u_sub_preacher::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  IF public.my_sadhna_can_access_devotee(v_u_target, 'devotees.view')
     OR (public.my_sadhna_can_create_counselee(v_circle_a_id)->>'allowed')::boolean THEN
    RAISE EXCEPTION 'MATRIX FAIL: expired sub_preacher retained access';
  END IF;
  PERFORM set_config('request.jwt.claim.sub', v_u_district::text, true);
  IF public.my_sadhna_can_manage_additional_guidance() THEN
    RAISE EXCEPTION 'MATRIX FAIL: expired district_counsellor retained additional guidance';
  END IF;
  PERFORM set_config('request.jwt.claim.sub', v_u_accountant::text, true);
  IF public.my_sadhna_can_view_donations() THEN
    RAISE EXCEPTION 'MATRIX FAIL: expired accountant retained donation access';
  END IF;
  RESET ROLE;

  -- Restore active dates on role assignments for multi-role & accountant isolation tests
  UPDATE public.devotee_role_assignments
  SET is_active = true, starts_on = v_today, ends_on = NULL
  WHERE id IN (v_asgn_sub_preacher, v_asgn_counsellor, v_asgn_district, v_asgn_admin, v_asgn_accountant, v_asgn_custom);

  -- 10. Multi-role Edge Case: one active role + one disabled role
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub', v_u_multi::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  IF NOT public.my_sadhna_can_access_devotee(v_u_target, 'devotees.view') THEN
    RAISE EXCEPTION 'MATRIX FAIL: multi-role user lost active custom role access';
  END IF;
  IF public.my_sadhna_can_access_devotee(v_u_outside, 'devotees.view') THEN
    RAISE EXCEPTION 'MATRIX FAIL: multi-role user accessed outside devotee via disabled role';
  END IF;
  IF public.my_sadhna_can_assign_role('mentor', v_other_district_id, NULL, v_asgn_multi_disabled) THEN
    RAISE EXCEPTION 'MATRIX FAIL: multi-role user could delegate beneath disabled assignment';
  END IF;
  IF public.my_sadhna_is_superior_of(v_u_outside) THEN
    RAISE EXCEPTION 'MATRIX FAIL: multi-role user traversed disabled branch in my_sadhna_is_superior_of';
  END IF;
  IF public.my_sadhna_user_matches_geography(v_other_district_id)
     OR public.my_sadhna_user_matches_area_announcement(NULL, v_asgn_multi_disabled) THEN
    RAISE EXCEPTION 'MATRIX FAIL: multi-role user matched disabled role area/announcement';
  END IF;
  SELECT count(*) INTO v_count FROM public.my_sadhna_area_announcements WHERE id = v_announcement_id;
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'MATRIX FAIL: multi-role user saw outside announcement via disabled role';
  END IF;
  SELECT count(*) INTO v_count FROM public.my_sadhna_area_events WHERE id = v_event_id;
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'MATRIX FAIL: multi-role user saw outside event via disabled role';
  END IF;
  RESET ROLE;

  -- 11. Accountant Isolation & Column-Grant Verification
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub', v_u_accountant::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  IF NOT public.my_sadhna_can_view_donations()
     OR NOT public.my_sadhna_can_add_donations()
     OR NOT public.my_sadhna_can_edit_donations()
     OR NOT public.my_sadhna_can_manage_donations() THEN
    RAISE EXCEPTION 'MATRIX FAIL: active accountant missing donation capability';
  END IF;
  IF public.my_sadhna_is_admin()
     OR public.my_sadhna_is_super_admin()
     OR public.my_sadhna_has_permission('roles.manage_catalogue')
     OR public.my_sadhna_has_permission('devotees.manage') THEN
    RAISE EXCEPTION 'MATRIX FAIL: accountant has admin or devotee-manage permission';
  END IF;

  SELECT count(*) INTO v_count FROM public.devotee_donations WHERE id = v_donation_id;
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'MATRIX FAIL: accountant cannot read devotee_donations';
  END IF;

  -- Permitted column INSERT succeeds
  INSERT INTO public.devotee_donations (
    amount, donation_date, purpose, primary_geography_unit_id, devotee_id, recorded_by
  ) VALUES (
    108.00, v_today, 'Nitya Seva', v_district_id, v_u_target, v_u_accountant
  );

  -- Unrelated devotees & sadhana_entries remain isolated
  SELECT count(*) INTO v_count FROM public.devotees WHERE id = v_u_target;
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'MATRIX FAIL: accountant read unrelated devotee row';
  END IF;
  SELECT count(*) INTO v_count FROM public.sadhana_entries WHERE id = v_sadhana_id;
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'MATRIX FAIL: accountant read unrelated sadhana_entries row';
  END IF;

  -- DELETE on devotee_donations must be denied
  BEGIN
    DELETE FROM public.devotee_donations WHERE id = v_donation_id;
    RAISE EXCEPTION 'MATRIX FAIL: accountant was able to delete a donation record';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL; -- Expected column/table privilege denial
  END;

  RESET ROLE;

  RAISE NOTICE 'PASS: SQL54 disabled-role, revoked, expired, multi-role, custom-role & accountant matrix verified.';
END;
$matrix$;

ROLLBACK;
