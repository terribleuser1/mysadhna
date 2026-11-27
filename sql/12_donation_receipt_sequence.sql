-- MY SADHNA BUILD 42 — AUTOMATIC DONATION RECEIPT NUMBERS
-- Run after SQL 11. Safe to re-run. Does not update or delete existing donation rows.

BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.devotee_donations') IS NULL THEN
    RAISE EXCEPTION 'Preflight failed: public.devotee_donations is missing. Run SQL 11 first.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'devotee_donations'
      AND column_name = 'receipt_number'
  ) THEN
    RAISE EXCEPTION 'Preflight failed: receipt_number column is missing.';
  END IF;
END;
$preflight$;

CREATE SEQUENCE IF NOT EXISTS public.my_sadhna_donation_receipt_seq
  AS bigint START WITH 1 INCREMENT BY 1 NO CYCLE;

-- Resume above any existing receipt number that already follows this format.
DO $sequence_init$
DECLARE
  v_max bigint;
BEGIN
  SELECT max(substring(receipt_number FROM '^MSD-[0-9]{4}-([0-9]+)$')::bigint)
    INTO v_max
  FROM public.devotee_donations
  WHERE receipt_number ~ '^MSD-[0-9]{4}-[0-9]+$';

  IF coalesce(v_max, 0) > 0 THEN
    PERFORM setval('public.my_sadhna_donation_receipt_seq', v_max, true);
  ELSE
    PERFORM setval('public.my_sadhna_donation_receipt_seq', 1, false);
  END IF;
END;
$sequence_init$;

CREATE OR REPLACE FUNCTION public.my_sadhna_assign_donation_receipt()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NEW.receipt_number IS NULL OR btrim(NEW.receipt_number) = '' THEN
    NEW.receipt_number :=
      'MSD-' || to_char(coalesce(NEW.donation_date, current_date), 'YYYY') ||
      '-' || lpad(nextval('public.my_sadhna_donation_receipt_seq')::text, 7, '0');
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS my_sadhna_donation_receipt_before_insert ON public.devotee_donations;
CREATE TRIGGER my_sadhna_donation_receipt_before_insert
BEFORE INSERT ON public.devotee_donations
FOR EACH ROW
EXECUTE FUNCTION public.my_sadhna_assign_donation_receipt();

REVOKE ALL ON FUNCTION public.my_sadhna_assign_donation_receipt() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON SEQUENCE public.my_sadhna_donation_receipt_seq FROM PUBLIC, anon, authenticated;

COMMIT;
NOTIFY pgrst, 'reload schema';

SELECT
  to_regclass('public.devotee_donations') IS NOT NULL AS donation_table_exists,
  EXISTS (
    SELECT 1 FROM pg_trigger t
    JOIN pg_class c ON c.oid = t.tgrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname = 'devotee_donations'
      AND t.tgname = 'my_sadhna_donation_receipt_before_insert'
      AND NOT t.tgisinternal
  ) AS receipt_trigger_enabled,
  EXISTS (
    SELECT 1 FROM pg_indexes
    WHERE schemaname = 'public'
      AND tablename = 'devotee_donations'
      AND indexname = 'devotee_donations_receipt_number_uq'
  ) AS receipt_number_unique_index_exists;
