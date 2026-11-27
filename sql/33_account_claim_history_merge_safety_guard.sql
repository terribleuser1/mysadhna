-- My Sadhna SQL33: fail-safe account-claim history merge guard.
--
-- Purpose:
--   Prevent the current SQL18 account-claim merge from silently discarding
--   duplicate-day Sadhana item rows or overwriting conflicting daily values.
--
-- This is an INTERIM SAFETY GATE, not the final union-merge implementation.
-- Claims with overlapping Sadhana dates are rejected without changing data.
-- Claims with disjoint dates continue through the reviewed SQL18 routine.
--
-- Apply to staging first. Do not run on production without explicit approval.

BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.devotee_account_claims') IS NULL
     OR to_regclass('public.devotees') IS NULL
     OR to_regclass('public.profiles') IS NULL
     OR to_regclass('public.sadhana_entries') IS NULL THEN
    RAISE EXCEPTION
      'SQL33 preflight failed: account-claim, profile, devotee and Sadhana tables are required.';
  END IF;

  IF to_regprocedure('public.my_sadhna_complete_devotee_account_claim(uuid,uuid)') IS NULL
     AND to_regprocedure('public.my_sadhna_complete_devotee_account_claim_legacy(uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION
      'SQL33 preflight failed: the SQL18 account-claim completion function is missing.';
  END IF;
END;
$preflight$;

DO $rename$
BEGIN
  IF to_regprocedure('public.my_sadhna_complete_devotee_account_claim_legacy(uuid,uuid)') IS NULL
     AND to_regprocedure('public.my_sadhna_complete_devotee_account_claim(uuid,uuid)') IS NOT NULL THEN
    ALTER FUNCTION public.my_sadhna_complete_devotee_account_claim(uuid, uuid)
      RENAME TO my_sadhna_complete_devotee_account_claim_legacy;
  ELSIF to_regprocedure('public.my_sadhna_complete_devotee_account_claim_legacy(uuid,uuid)') IS NOT NULL
        AND to_regprocedure('public.my_sadhna_complete_devotee_account_claim(uuid,uuid)') IS NOT NULL THEN
    NULL; -- Already guarded; retain both functions.
  ELSIF to_regprocedure('public.my_sadhna_complete_devotee_account_claim_legacy(uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'SQL33 could not locate the SQL18 completion function.';
  END IF;
END;
$rename$;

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
  v_target_devotee_id uuid;
  v_placeholder_devotee_id uuid;
  v_result uuid;
BEGIN
  SELECT c.devotee_id
    INTO v_target_devotee_id
  FROM public.devotee_account_claims c
  WHERE c.id = p_claim_id;

  -- Preserve SQL18's own detailed missing/expired/used-claim validation.
  IF NOT FOUND OR v_target_devotee_id IS NULL THEN
    RETURN public.my_sadhna_complete_devotee_account_claim_legacy(
      p_claim_id, p_user_id
    );
  END IF;

  -- Serialize with SQL32 creation/redeemption and legacy direct callers.
  PERFORM pg_advisory_xact_lock(
    hashtextextended(v_target_devotee_id::text, 32534)
  );

  SELECT p.devotee_id
    INTO v_placeholder_devotee_id
  FROM public.profiles p
  WHERE p.id = p_user_id;

  -- The SQL18 implementation chooses one duplicate day's item set based on
  -- timestamps and deletes the other set. Until the full union/archive merge
  -- is tested, refuse every overlapping day rather than risk losing history.
  IF v_placeholder_devotee_id IS NOT NULL
     AND v_placeholder_devotee_id <> v_target_devotee_id
     AND EXISTS (
       SELECT 1
       FROM public.sadhana_entries source_entry
       JOIN public.sadhana_entries target_entry
         ON target_entry.entry_date = source_entry.entry_date
       WHERE source_entry.devotee_id = v_placeholder_devotee_id
         AND target_entry.devotee_id = v_target_devotee_id
     ) THEN
    RAISE EXCEPTION
      'Account linking is paused because both records contain Sadhana entries for the same date. No history was changed. Please contact an administrator for a reviewed history merge.'
      USING ERRCODE = '23514';
  END IF;

  v_result := public.my_sadhna_complete_devotee_account_claim_legacy(
    p_claim_id, p_user_id
  );

  RETURN v_result;
END;
$function$;

-- Only the guarded public entry point is callable by the Edge Function.
REVOKE ALL ON FUNCTION public.my_sadhna_complete_devotee_account_claim(uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_complete_devotee_account_claim(uuid, uuid)
  TO service_role;

-- The legacy function is callable only from the guarded SECURITY DEFINER wrapper.
REVOKE ALL ON FUNCTION public.my_sadhna_complete_devotee_account_claim_legacy(uuid, uuid)
  FROM PUBLIC, anon, authenticated, service_role;

COMMIT;

NOTIFY pgrst, 'reload schema';

-- Read-only verification.
SELECT jsonb_build_object(
  'guarded_completion_exists',
    to_regprocedure('public.my_sadhna_complete_devotee_account_claim(uuid,uuid)') IS NOT NULL,
  'legacy_completion_exists',
    to_regprocedure('public.my_sadhna_complete_devotee_account_claim_legacy(uuid,uuid)') IS NOT NULL,
  'service_role_can_execute_guard',
    has_function_privilege(
      'service_role',
      'public.my_sadhna_complete_devotee_account_claim(uuid,uuid)',
      'EXECUTE'
    ),
  'service_role_cannot_execute_legacy_directly',
    NOT has_function_privilege(
      'service_role',
      'public.my_sadhna_complete_devotee_account_claim_legacy(uuid,uuid)',
      'EXECUTE'
    )
) AS sql33_verification;
