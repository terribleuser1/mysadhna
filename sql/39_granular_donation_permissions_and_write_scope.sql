-- My Sadhna: granular private donation permissions and least-privilege writes.
-- This file records the final live database state deployed on 2026-11-23.
-- Safe to re-apply: permission upserts, CREATE OR REPLACE functions, and
-- DROP POLICY IF EXISTS make the migration idempotent.
--
-- Capabilities:
--   donations.view  -> full ledger visibility
--   donations.add   -> create donations; can see only rows recorded by self
--   donations.edit  -> full ledger visibility (needed to select rows to edit)
--   donations.manage -> legacy full-access compatibility
--   Super Admin / legacy Donation Manager -> full access
--
-- Deletion remains unavailable to authenticated clients, including direct
-- table access. If deletion is ever required, add a separate Super-Admin-only
-- audited RPC rather than granting general DELETE.

DO $$
DECLARE
  v_rls boolean;
BEGIN
  SELECT c.relrowsecurity
    INTO v_rls
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public'
    AND c.relname = 'devotee_donations'
    AND c.relkind = 'r';

  IF v_rls IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Safety stop: RLS must be enabled on public.devotee_donations.';
  END IF;

  IF to_regclass('public.app_permissions') IS NULL
     OR to_regclass('public.app_role_permissions') IS NULL THEN
    RAISE EXCEPTION 'Safety stop: role permission catalogue is missing.';
  END IF;
END
$$;

INSERT INTO public.app_permissions
  (permission_code, display_name, description, is_sensitive)
VALUES
  ('donations.view', 'View private donation ledger',
   'View donation records, donor names, receipts and permitted donation reports.', true),
  ('donations.add', 'Record donations',
   'Record new manual or historical donations in the private ledger.', true),
  ('donations.edit', 'Edit donation records',
   'Correct permitted fields on existing donation records. Deletion remains separately restricted.', true)
ON CONFLICT (permission_code) DO UPDATE
SET display_name = EXCLUDED.display_name,
    description = EXCLUDED.description,
    is_sensitive = EXCLUDED.is_sensitive;

CREATE OR REPLACE FUNCTION public.my_sadhna_can_view_donations()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public, pg_temp
AS $function$
  SELECT auth.uid() IS NOT NULL AND (
    public.my_sadhna_can_manage_donations()
    OR public.my_sadhna_has_permission('donations.view')
    OR public.my_sadhna_has_permission('donations.edit')
  );
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_can_add_donations()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public, pg_temp
AS $function$
  SELECT auth.uid() IS NOT NULL AND (
    public.my_sadhna_can_manage_donations()
    OR public.my_sadhna_has_permission('donations.add')
  );
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_can_edit_donations()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public, pg_temp
AS $function$
  SELECT auth.uid() IS NOT NULL AND (
    public.my_sadhna_can_manage_donations()
    OR public.my_sadhna_has_permission('donations.edit')
  );
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_can_view_donations() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_can_add_donations() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_can_edit_donations() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_view_donations() TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_add_donations() TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_edit_donations() TO authenticated;

-- Retain the old helper for compatibility with older clients and existing
-- Donation Manager assignments; it is not the new granular UI contract.
REVOKE ALL ON FUNCTION public.my_sadhna_can_manage_donations() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_manage_donations() TO authenticated;

DROP POLICY IF EXISTS my_sadhna_donations_d1_select ON public.devotee_donations;
DROP POLICY IF EXISTS my_sadhna_donations_d1_insert ON public.devotee_donations;
DROP POLICY IF EXISTS my_sadhna_donations_d1_update ON public.devotee_donations;

CREATE POLICY my_sadhna_donations_d1_select
ON public.devotee_donations
FOR SELECT TO authenticated
USING (
  public.my_sadhna_can_view_donations()
  OR (
    public.my_sadhna_can_add_donations()
    AND recorded_by = (SELECT auth.uid())
  )
);

CREATE POLICY my_sadhna_donations_d1_insert
ON public.devotee_donations
FOR INSERT TO authenticated
WITH CHECK (
  public.my_sadhna_can_add_donations()
  AND recorded_by = (SELECT auth.uid())
);

CREATE POLICY my_sadhna_donations_d1_update
ON public.devotee_donations
FOR UPDATE TO authenticated
USING (public.my_sadhna_can_edit_donations())
WITH CHECK (public.my_sadhna_can_edit_donations());

CREATE OR REPLACE FUNCTION public.my_sadhna_search_donation_devotees(
  p_query text DEFAULT NULL
)
RETURNS TABLE(
  devotee_id uuid,
  devotee_code text,
  full_name text,
  city text,
  geography_unit_id uuid,
  preacher_circle_id uuid
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_query text := NULLIF(BTRIM(COALESCE(p_query, '')), '');
BEGIN
  IF NOT public.my_sadhna_can_add_donations() THEN
    RAISE EXCEPTION 'Donation-add permission is required to search donor identities.'
      USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT d.id, d.devotee_code, d.full_name, d.city,
         d.geography_unit_id, d.preacher_circle_id
  FROM public.devotees d
  WHERE d.is_active = true
    AND (
      v_query IS NULL
      OR d.full_name ILIKE '%' || v_query || '%'
      OR d.devotee_code ILIKE '%' || v_query || '%'
    )
  ORDER BY d.full_name
  LIMIT 50;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_get_donation_donor_names(
  p_devotee_ids uuid[]
)
RETURNS TABLE(devotee_id uuid, full_name text, devotee_code text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT public.my_sadhna_can_view_donations()
     AND NOT public.my_sadhna_can_add_donations() THEN
    RAISE EXCEPTION 'Donation-view or donation-add permission is required.'
      USING ERRCODE = '42501';
  END IF;

  IF p_devotee_ids IS NULL OR CARDINALITY(p_devotee_ids) > 500 THEN
    RAISE EXCEPTION 'Request no more than 500 donor identities at a time.'
      USING ERRCODE = '22023';
  END IF;

  RETURN QUERY
  SELECT d.id, d.full_name, d.devotee_code
  FROM public.devotees d
  WHERE d.id = ANY(COALESCE(p_devotee_ids, ARRAY[]::uuid[]))
    AND (
      public.my_sadhna_can_view_donations()
      OR EXISTS (
        SELECT 1
        FROM public.devotee_donations own_donation
        WHERE own_donation.devotee_id = d.id
          AND own_donation.recorded_by = auth.uid()
      )
    )
  ORDER BY d.full_name;
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_search_donation_devotees(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_get_donation_donor_names(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_search_donation_devotees(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_get_donation_donor_names(uuid[]) TO authenticated;

-- Data API table access is separate from RLS. Grant only the required
-- authenticated operations; column grants keep system-controlled fields
-- immutable through direct client writes.
REVOKE INSERT, UPDATE ON TABLE public.devotee_donations FROM authenticated;
REVOKE INSERT (
  id, devotee_id, amount, currency, donation_date, purpose, payment_method,
  payment_reference, receipt_number, status, notes, recorded_by, created_at,
  updated_at, primary_geography_unit_id, detail_geography_unit_id,
  preacher_circle_id
) ON TABLE public.devotee_donations FROM authenticated;
REVOKE UPDATE (
  id, devotee_id, amount, currency, donation_date, purpose, payment_method,
  payment_reference, receipt_number, status, notes, recorded_by, created_at,
  updated_at, primary_geography_unit_id, detail_geography_unit_id,
  preacher_circle_id
) ON TABLE public.devotee_donations FROM authenticated;

GRANT SELECT ON TABLE public.devotee_donations TO authenticated;
GRANT INSERT (
  amount, donation_date, purpose,
  primary_geography_unit_id, detail_geography_unit_id,
  devotee_id, recorded_by
) ON TABLE public.devotee_donations TO authenticated;
GRANT UPDATE (
  amount, donation_date, purpose,
  primary_geography_unit_id, detail_geography_unit_id
) ON TABLE public.devotee_donations TO authenticated;

REVOKE DELETE, TRUNCATE, REFERENCES, TRIGGER
ON TABLE public.devotee_donations FROM anon, authenticated;
REVOKE ALL ON TABLE public.devotee_donations FROM anon;
