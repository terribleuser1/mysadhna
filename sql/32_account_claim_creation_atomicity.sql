-- My Sadhna SQL32: serialize account-claim creation and redemption.
-- Additive. Does NOT perform or alter the Sadhana-history merge.
-- Apply only after staging validation and confirming SQL18 is installed.

BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.devotee_account_claims') IS NULL
     OR to_regclass('public.devotees') IS NULL
     OR to_regprocedure('public.my_sadhna_complete_devotee_account_claim(uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION
      'SQL32 preflight failed: SQL18 claim tables and completion function are required.';
  END IF;
END;
$preflight$;

CREATE OR REPLACE FUNCTION public.my_sadhna_create_devotee_account_claim(
  p_devotee_id uuid,
  p_requested_email text,
  p_token_hash text,
  p_requested_by_user_id uuid,
  p_expires_at timestamptz
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_is_active boolean;
  v_account_user_id uuid;
  v_claim_id uuid;
  v_email text := lower(btrim(coalesce(p_requested_email, '')));
BEGIN
  IF p_devotee_id IS NULL
     OR p_requested_by_user_id IS NULL
     OR v_email = ''
     OR length(v_email) > 254
     OR v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
     OR p_token_hash IS NULL
     OR p_token_hash !~ '^[0-9a-f]{64}$'
     OR p_expires_at IS NULL
     OR p_expires_at <= now()
     OR p_expires_at > now() + interval '8 days' THEN
    RAISE EXCEPTION 'Invalid account-claim request.' USING ERRCODE = '22023';
  END IF;

  -- Both create and redeem paths take this per-devotee transaction lock first.
  PERFORM pg_advisory_xact_lock(hashtextextended(p_devotee_id::text, 32534));

  -- Lock current pending claims before the devotee row. The advisory lock also
  -- prevents a concurrent create/redeem operation from introducing a new claim
  -- between this lock scan and the replacement.
  PERFORM 1
  FROM public.devotee_account_claims c
  WHERE c.devotee_id = p_devotee_id
    AND c.claimed_at IS NULL
  ORDER BY c.id
  FOR UPDATE;

  SELECT d.is_active, d.account_user_id
    INTO v_is_active, v_account_user_id
  FROM public.devotees d
  WHERE d.id = p_devotee_id
  FOR UPDATE;

  IF NOT FOUND OR v_is_active IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'The devotee record is unavailable or inactive.'
      USING ERRCODE = '23503';
  END IF;

  IF v_account_user_id IS NOT NULL THEN
    RAISE EXCEPTION 'This devotee already has a linked login account.'
      USING ERRCODE = '23505';
  END IF;

  DELETE FROM public.devotee_account_claims
  WHERE devotee_id = p_devotee_id
    AND claimed_at IS NULL;

  INSERT INTO public.devotee_account_claims (
    devotee_id, requested_email, token_hash, requested_by_user_id, expires_at
  )
  VALUES (
    p_devotee_id, v_email, p_token_hash, p_requested_by_user_id, p_expires_at
  )
  RETURNING id INTO v_claim_id;

  RETURN v_claim_id;
END;
$function$;

-- Wrap SQL18's existing claim completion routine so claim redemption takes the
-- same per-devotee advisory lock before it locks the claim and devotee rows.
CREATE OR REPLACE FUNCTION public.my_sadhna_claim_devotee_account_claim(
  p_claim_id uuid,
  p_user_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_devotee_id uuid;
BEGIN
  SELECT c.devotee_id
    INTO v_devotee_id
  FROM public.devotee_account_claims c
  WHERE c.id = p_claim_id;

  IF NOT FOUND OR v_devotee_id IS NULL THEN
    RAISE EXCEPTION 'The account-claim request is missing or no longer available.'
      USING ERRCODE = '42501';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(v_devotee_id::text, 32534));

  RETURN public.my_sadhna_complete_devotee_account_claim(p_claim_id, p_user_id);
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_create_devotee_account_claim(
  uuid, text, text, uuid, timestamptz
) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_claim_devotee_account_claim(uuid, uuid)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.my_sadhna_create_devotee_account_claim(
  uuid, text, text, uuid, timestamptz
) TO service_role;
GRANT EXECUTE ON FUNCTION public.my_sadhna_claim_devotee_account_claim(uuid, uuid)
  TO service_role;

COMMIT;

NOTIFY pgrst, 'reload schema';

SELECT jsonb_build_object(
  'atomic_create_function',
  to_regprocedure(
    'public.my_sadhna_create_devotee_account_claim(uuid,text,text,uuid,timestamp with time zone)'
  ) IS NOT NULL,
  'serialized_claim_function',
  to_regprocedure('public.my_sadhna_claim_devotee_account_claim(uuid,uuid)') IS NOT NULL,
  'service_role_create_execute',
  has_function_privilege(
    'service_role',
    'public.my_sadhna_create_devotee_account_claim(uuid,text,text,uuid,timestamp with time zone)',
    'EXECUTE'
  ),
  'authenticated_create_execute',
  has_function_privilege(
    'authenticated',
    'public.my_sadhna_create_devotee_account_claim(uuid,text,text,uuid,timestamp with time zone)',
    'EXECUTE'
  )
) AS sql32_verification;
