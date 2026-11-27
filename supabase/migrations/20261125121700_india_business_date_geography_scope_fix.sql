-- Correct the legacy staff-geography scope predicate while retaining
-- its original same-assignment-row authorization semantics.
CREATE OR REPLACE FUNCTION public.my_sadhna_can_manage_geography(p_unit_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT public.my_sadhna_is_admin()
    OR (
      p_unit_id IS NOT NULL
      AND EXISTS (
        SELECT 1
        FROM public.staff_assignments sa
        WHERE sa.user_id = auth.uid()
          AND sa.is_active = true
          AND sa.valid_from <= public.my_sadhna_business_date()
          AND (sa.valid_until IS NULL OR sa.valid_until >= public.my_sadhna_business_date())
          AND sa.assignment_role IN (
            'district_admin', 'subdivision_admin', 'tehsil_admin', 'block_admin',
            'town_zone_admin', 'gram_panchayat_admin'
          )
          AND sa.geography_unit_id IS NOT NULL
          AND EXISTS (
            WITH RECURSIVE scoped_units(id) AS (
              SELECT gu.id
              FROM public.geographic_units gu
              WHERE gu.id = sa.geography_unit_id
              UNION ALL
              SELECT child.id
              FROM public.geographic_units child
              JOIN scoped_units parent ON child.parent_id = parent.id
            )
            SELECT 1 FROM scoped_units WHERE id = p_unit_id
          )
      )
    );
$function$;
