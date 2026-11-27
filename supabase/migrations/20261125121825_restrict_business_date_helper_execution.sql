-- Restrict direct execution of the canonical business-date helper.
-- Authenticated users need it for the announcement RLS policy.
REVOKE ALL ON FUNCTION public.my_sadhna_business_date() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.my_sadhna_business_date() FROM anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_business_date() TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_business_date() TO service_role;
