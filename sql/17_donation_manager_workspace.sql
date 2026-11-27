-- =============================================================================
-- MY SADHNA — SQL17 / PHASE B3
-- Dedicated D1 Donation Manager workspace and Super Admin appointment controls.
-- Additive migration: retains all existing donation data, policies and triggers.
-- Prerequisites: SQL14 Phase A, SQL15 Phase B1, SQL16 Phase B2.
-- =============================================================================

BEGIN;

-- Super Admin-only, verified-account candidates for the single Donation Manager
-- slot. The function does not expose auth.users to ordinary client queries.
CREATE OR REPLACE FUNCTION public.my_sadhna_list_donation_manager_candidates(
  p_query text DEFAULT NULL
)
RETURNS TABLE (
  devotee_id uuid,
  devotee_code text,
  full_name text,
  email text,
  city text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $function$
DECLARE
  v_query text := nullif(btrim(coalesce(p_query, '')), '');
BEGIN
  IF NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'Only Super Admin can appoint the Donation Manager.'
      USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT d.id, d.devotee_code, d.full_name, u.email::text, d.city
  FROM public.devotees d
  JOIN auth.users u ON u.id = d.account_user_id
  WHERE d.is_active = true
    AND d.account_user_id IS NOT NULL
    AND u.email_confirmed_at IS NOT NULL
    AND (
      v_query IS NULL
      OR d.full_name ILIKE '%' || v_query || '%'
      OR d.devotee_code ILIKE '%' || v_query || '%'
      OR u.email ILIKE '%' || v_query || '%'
    )
  ORDER BY d.full_name
  LIMIT 50;
END;
$function$;

-- Returns the one currently appointed manager to Super Admin only.
CREATE OR REPLACE FUNCTION public.my_sadhna_get_donation_manager_assignment()
RETURNS TABLE (
  devotee_id uuid,
  devotee_code text,
  full_name text,
  assigned_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'Only Super Admin can view Donation Manager assignment.'
      USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT d.id, d.devotee_code, d.full_name, dma.assigned_at
  FROM public.donation_manager_assignment dma
  JOIN public.devotees d ON d.id = dma.devotee_id
  WHERE dma.singleton_id = 1
  LIMIT 1;
END;
$function$;

-- Appoints/replaces the single manager. The trigger on the assignment table
-- remains an additional integrity check; this function verifies the account too.
CREATE OR REPLACE FUNCTION public.my_sadhna_set_donation_manager(p_devotee_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $function$
BEGIN
  IF NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'Only Super Admin can appoint the Donation Manager.'
      USING ERRCODE = '42501';
  END IF;

  IF p_devotee_id IS NULL OR NOT EXISTS (
    SELECT 1
    FROM public.devotees d
    JOIN auth.users u ON u.id = d.account_user_id
    WHERE d.id = p_devotee_id
      AND d.is_active = true
      AND d.account_user_id IS NOT NULL
      AND u.email_confirmed_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'Choose an active devotee with a verified login account.'
      USING ERRCODE = '23514';
  END IF;

  INSERT INTO public.donation_manager_assignment (
    singleton_id, devotee_id, assigned_by_user_id, assigned_at
  )
  VALUES (1, p_devotee_id, auth.uid(), now())
  ON CONFLICT (singleton_id) DO UPDATE
    SET devotee_id = EXCLUDED.devotee_id,
        assigned_by_user_id = EXCLUDED.assigned_by_user_id,
        assigned_at = now();
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_remove_donation_manager()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'Only Super Admin can remove the Donation Manager.'
      USING ERRCODE = '42501';
  END IF;
  DELETE FROM public.donation_manager_assignment WHERE singleton_id = 1;
END;
$function$;

-- Maps the ledger's canonical devotee IDs to names without granting the
-- Donation Manager broad SELECT access to the devotees table.
CREATE OR REPLACE FUNCTION public.my_sadhna_get_donation_donor_names(
  p_devotee_ids uuid[]
)
RETURNS TABLE (
  devotee_id uuid,
  full_name text,
  devotee_code text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT public.my_sadhna_can_manage_donations() THEN
    RAISE EXCEPTION 'Only the Donation Manager or Super Admin can view donor names.'
      USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT d.id, d.full_name, d.devotee_code
  FROM public.devotees d
  WHERE d.id = ANY(coalesce(p_devotee_ids, ARRAY[]::uuid[]))
  ORDER BY d.full_name;
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_list_donation_manager_candidates(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_get_donation_manager_assignment() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_set_donation_manager(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_remove_donation_manager() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_get_donation_donor_names(uuid[]) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.my_sadhna_list_donation_manager_candidates(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_get_donation_manager_assignment() TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_set_donation_manager(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_remove_donation_manager() TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_get_donation_donor_names(uuid[]) TO authenticated;

COMMIT;
NOTIFY pgrst, 'reload schema';

-- =============================================================================
-- Verification (run after the migration):
-- SELECT jsonb_build_object(
--   'phase_b3_functions', (
--     SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
--     WHERE n.nspname = 'public' AND p.proname IN (
--       'my_sadhna_list_donation_manager_candidates',
--       'my_sadhna_get_donation_manager_assignment',
--       'my_sadhna_set_donation_manager',
--       'my_sadhna_remove_donation_manager',
--       'my_sadhna_get_donation_donor_names'
--     )
--   ),
--   'donation_manager_slots', (SELECT count(*) FROM public.donation_manager_assignment),
--   'd1_policy_count', (SELECT count(*) FROM pg_policies
--     WHERE schemaname = 'public' AND tablename = 'devotee_donations')
-- ) AS phase_b3_verification;
-- =============================================================================
