-- MY SADHNA SQL31 — Life Journey self-activity access
-- Review draft. Apply only after staging validation and backup.
-- Preserves the existing scoped staff-insert capability and adds self-only
-- activity insertion for the signed-in devotee's canonical identity.

BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.devotee_activity_records') IS NULL
     OR to_regprocedure('public.my_sadhna_current_devotee_id()') IS NULL
     OR to_regprocedure('public.my_sadhna_has_permission(text)') IS NULL
     OR to_regprocedure('public.my_sadhna_can_manage_devotee(uuid)') IS NULL THEN
    RAISE EXCEPTION
      'SQL31 preflight failed: required Life Journey table or authorization functions are missing.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'devotee_activity_records'
      AND column_name = 'recorded_by'
  ) OR NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'devotee_activity_records'
      AND column_name = 'is_verified'
  ) OR NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'devotee_activity_records'
      AND column_name = 'verified_by'
  ) OR NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'devotee_activity_records'
      AND column_name = 'verified_at'
  ) THEN
    RAISE EXCEPTION
      'SQL31 preflight failed: expected activity verification columns are missing.';
  END IF;
END;
$preflight$;

DROP POLICY IF EXISTS my_sadhna_activity_insert_devotee_scope
  ON public.devotee_activity_records;

CREATE POLICY my_sadhna_activity_insert_devotee_scope
ON public.devotee_activity_records
FOR INSERT TO authenticated
WITH CHECK (
  -- A devotee may create an unverified activity record for their own
  -- canonical devotee identity. The Auth ID is retained as the recorder.
  (
    recorded_by = auth.uid()
    AND devotee_id = public.my_sadhna_current_devotee_id()
    AND is_verified = false
    AND verified_by IS NULL
    AND verified_at IS NULL
  )
  OR
  -- Preserve the existing scoped staff workflow.
  (
    recorded_by = auth.uid()
    AND public.my_sadhna_has_permission('life_journey.manage')
    AND public.my_sadhna_can_manage_devotee(devotee_id)
    AND is_verified = false
    AND verified_by IS NULL
    AND verified_at IS NULL
  )
);

COMMIT;
NOTIFY pgrst, 'reload schema';

-- Read-only verification:
SELECT jsonb_build_object(
  'activity_insert_policy_exists',
  EXISTS (
    SELECT 1
    FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'devotee_activity_records'
      AND policyname = 'my_sadhna_activity_insert_devotee_scope'
      AND cmd = 'INSERT'
  ),
  'rls_enabled',
  (
    SELECT c.relrowsecurity
    FROM pg_class c
    WHERE c.oid = 'public.devotee_activity_records'::regclass
  )
) AS sql31_verification;
