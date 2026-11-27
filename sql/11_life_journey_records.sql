-- MY SADHNA PHASE 4 — DEVOTEE LIFE JOURNEY (REVISED / IDEMPOTENT)
-- Run after SQL 08, 09 and 10 have completed successfully.
-- Safe to re-run: uses IF NOT EXISTS and replaces only this phase's policies/triggers.
-- Adds lifetime reading/hearing/seva/outreach records, counselling follow-ups,
-- and a separately protected donation ledger. Existing Sadhana/profile data is untouched.

BEGIN;

DO $preflight$
BEGIN
  IF to_regprocedure('public.my_sadhna_can_view_profile(uuid)') IS NULL
     OR to_regprocedure('public.my_sadhna_is_admin()') IS NULL
     OR to_regprocedure('public.my_sadhna_is_super_admin()') IS NULL THEN
    RAISE EXCEPTION 'Preflight failed: run My Sadhna security migration SQL 09 first.';
  END IF;
END;
$preflight$;

CREATE TABLE IF NOT EXISTS public.devotee_activity_records (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  devotee_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  activity_type text NOT NULL CHECK (activity_type IN (
    'reading', 'hearing', 'seva', 'outreach', 'counselling', 'other'
  )),
  activity_date date NOT NULL DEFAULT current_date,
  title text NOT NULL CHECK (length(btrim(title)) > 0),
  details text,
  duration_minutes integer CHECK (duration_minutes IS NULL OR duration_minutes >= 0),
  quantity numeric(12,2) CHECK (quantity IS NULL OR quantity >= 0),
  unit text,
  book_title text,
  source_name text,
  recorded_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  is_verified boolean NOT NULL DEFAULT false,
  verified_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  verified_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((is_verified = false) OR (verified_by IS NOT NULL AND verified_at IS NOT NULL))
);

CREATE INDEX IF NOT EXISTS devotee_activity_records_devotee_date_idx
  ON public.devotee_activity_records (devotee_id, activity_date DESC);
CREATE INDEX IF NOT EXISTS devotee_activity_records_type_date_idx
  ON public.devotee_activity_records (activity_type, activity_date DESC);
CREATE INDEX IF NOT EXISTS devotee_activity_records_recorder_idx
  ON public.devotee_activity_records (recorded_by, created_at DESC);

CREATE TABLE IF NOT EXISTS public.devotee_followups (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  devotee_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  assigned_to uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  assigned_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  title text NOT NULL CHECK (length(btrim(title)) > 0),
  notes text,
  due_date date,
  status text NOT NULL DEFAULT 'open'
    CHECK (status IN ('open', 'in_progress', 'completed', 'cancelled')),
  completed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((status <> 'completed') OR completed_at IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS devotee_followups_devotee_due_idx
  ON public.devotee_followups (devotee_id, due_date, status);
CREATE INDEX IF NOT EXISTS devotee_followups_assignee_due_idx
  ON public.devotee_followups (assigned_to, due_date, status);

-- Financial records are stored separately from devotional activity records.
CREATE TABLE IF NOT EXISTS public.devotee_donations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  devotee_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  amount numeric(14,2) NOT NULL CHECK (amount > 0),
  currency text NOT NULL DEFAULT 'INR' CHECK (currency ~ '^[A-Z]{3}$'),
  donation_date date NOT NULL DEFAULT current_date,
  purpose text NOT NULL DEFAULT 'General donation',
  payment_method text NOT NULL DEFAULT 'other'
    CHECK (payment_method IN ('cash', 'upi', 'bank_transfer', 'cheque', 'online', 'other')),
  payment_reference text,
  receipt_number text,
  status text NOT NULL DEFAULT 'recorded'
    CHECK (status IN ('recorded', 'refunded', 'cancelled')),
  notes text,
  recorded_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS devotee_donations_devotee_date_idx
  ON public.devotee_donations (devotee_id, donation_date DESC);

COMMENT ON TABLE public.devotee_activity_records IS
  'Append-only lifetime devotional activity log. Separate from daily Sadhana scoring.';
COMMENT ON TABLE public.devotee_followups IS
  'Scoped counselling and care follow-up tasks; creator initially self-assigns.';
COMMENT ON TABLE public.devotee_donations IS
  'Private financial contribution ledger. Donor reads own history; admins manage records.';
CREATE UNIQUE INDEX IF NOT EXISTS devotee_donations_receipt_number_uq
  ON public.devotee_donations (lower(receipt_number))
  WHERE receipt_number IS NOT NULL AND btrim(receipt_number) <> '';

CREATE OR REPLACE FUNCTION public.my_sadhna_life_journey_touch_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $function$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS devotee_activity_records_updated_at ON public.devotee_activity_records;
CREATE TRIGGER devotee_activity_records_updated_at
BEFORE UPDATE ON public.devotee_activity_records
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_life_journey_touch_updated_at();

DROP TRIGGER IF EXISTS devotee_followups_updated_at ON public.devotee_followups;
CREATE TRIGGER devotee_followups_updated_at
BEFORE UPDATE ON public.devotee_followups
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_life_journey_touch_updated_at();

DROP TRIGGER IF EXISTS devotee_donations_updated_at ON public.devotee_donations;
CREATE TRIGGER devotee_donations_updated_at
BEFORE UPDATE ON public.devotee_donations
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_life_journey_touch_updated_at();

ALTER TABLE public.devotee_activity_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.devotee_followups ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.devotee_donations ENABLE ROW LEVEL SECURITY;

-- Lifetime activity: devotees manage their own entries; authorized circle,
-- geographic staff and admins can read/record entries within profile scope.
DROP POLICY IF EXISTS my_sadhna_life_activity_read_scoped ON public.devotee_activity_records;
CREATE POLICY my_sadhna_life_activity_read_scoped
ON public.devotee_activity_records
FOR SELECT TO authenticated
USING (devotee_id = auth.uid() OR public.my_sadhna_can_view_profile(devotee_id));

DROP POLICY IF EXISTS my_sadhna_life_activity_insert_scoped ON public.devotee_activity_records;
CREATE POLICY my_sadhna_life_activity_insert_scoped
ON public.devotee_activity_records
FOR INSERT TO authenticated
WITH CHECK (
  recorded_by = auth.uid()
  AND (devotee_id = auth.uid() OR public.my_sadhna_can_view_profile(devotee_id))
  AND is_verified = false
  AND verified_by IS NULL
  AND verified_at IS NULL
);

-- Activity records are append-only for authenticated users. Verification/corrections
-- are reserved for a later audited staff workflow.

-- No direct update/delete policy in this phase: activity history is append-only.
-- A later audited correction workflow can be added without weakening this policy.

-- Follow-ups: visible to the devotee, assigned worker, scoped counselor and admins.
-- New tasks are initially self-assigned by the creating staff member; this prevents
-- arbitrary assignment to unrelated accounts until a dedicated assignment workflow exists.
DROP POLICY IF EXISTS my_sadhna_followups_read_scoped ON public.devotee_followups;
CREATE POLICY my_sadhna_followups_read_scoped
ON public.devotee_followups
FOR SELECT TO authenticated
USING (
  devotee_id = auth.uid()
  OR assigned_to = auth.uid()
  OR public.my_sadhna_can_view_profile(devotee_id)
);

DROP POLICY IF EXISTS my_sadhna_followups_insert_scoped ON public.devotee_followups;
CREATE POLICY my_sadhna_followups_insert_scoped
ON public.devotee_followups
FOR INSERT TO authenticated
WITH CHECK (
  assigned_by = auth.uid()
  AND assigned_to = auth.uid()
  AND public.my_sadhna_can_view_profile(devotee_id)
);

DROP POLICY IF EXISTS my_sadhna_followups_update_scoped ON public.devotee_followups;
CREATE POLICY my_sadhna_followups_update_scoped
ON public.devotee_followups
FOR UPDATE TO authenticated
USING (
  assigned_to = auth.uid()
  OR assigned_by = auth.uid()
  OR public.my_sadhna_is_admin()
)
WITH CHECK (
  public.my_sadhna_can_view_profile(devotee_id)
  AND (
    assigned_to = auth.uid()
    OR assigned_by = auth.uid()
    OR public.my_sadhna_is_admin()
  )
);
-- No direct delete policy. Close a task using status='cancelled'.

-- Donations: a devotee can view only their own history; central admins can
-- view and record all contributions. No donor-side inserts or deletes.
DROP POLICY IF EXISTS my_sadhna_donations_read_private ON public.devotee_donations;
CREATE POLICY my_sadhna_donations_read_private
ON public.devotee_donations
FOR SELECT TO authenticated
USING (devotee_id = auth.uid() OR public.my_sadhna_is_admin());

DROP POLICY IF EXISTS my_sadhna_donations_insert_admin ON public.devotee_donations;
CREATE POLICY my_sadhna_donations_insert_admin
ON public.devotee_donations
FOR INSERT TO authenticated
WITH CHECK (public.my_sadhna_is_admin() AND recorded_by = auth.uid());

DROP POLICY IF EXISTS my_sadhna_donations_update_admin ON public.devotee_donations;
CREATE POLICY my_sadhna_donations_update_admin
ON public.devotee_donations
FOR UPDATE TO authenticated
USING (public.my_sadhna_is_admin())
WITH CHECK (public.my_sadhna_is_admin() AND recorded_by = auth.uid());

REVOKE ALL ON public.devotee_activity_records, public.devotee_followups, public.devotee_donations FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_life_journey_touch_updated_at() FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT ON public.devotee_activity_records TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.devotee_followups TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.devotee_donations TO authenticated;

COMMIT;
NOTIFY pgrst, 'reload schema';

-- Verification summary. Expected: three tables, three RLS-enabled tables.
SELECT
  (SELECT count(*) FROM information_schema.tables
   WHERE table_schema = 'public'
     AND table_name IN ('devotee_activity_records','devotee_followups','devotee_donations')) AS life_journey_tables,
  (SELECT count(*) FROM pg_class c
   JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public'
     AND c.relname IN ('devotee_activity_records','devotee_followups','devotee_donations')
     AND c.relrowsecurity) AS rls_enabled_tables,
  (SELECT count(*) FROM public.devotee_activity_records) AS activity_rows,
  (SELECT count(*) FROM public.devotee_followups) AS followup_rows,
  (SELECT count(*) FROM public.devotee_donations) AS donation_rows;
