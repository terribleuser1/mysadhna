-- My Sadhna: harden additional guidance district scope and table access.
-- Apply only after sql/28_additional_guidance_assignments.sql.
-- This migration does not alter profiles.preacher_id or primary auto-assignment.
BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.devotee_additional_guidance_assignments') IS NULL
     OR to_regclass('public.devotee_role_assignments') IS NULL
     OR to_regclass('public.devotees') IS NULL
     OR to_regprocedure('public.my_sadhna_can_manage_additional_guidance()') IS NULL
     OR to_regprocedure('public.my_sadhna_geo_is_within(uuid,uuid)') IS NULL
     OR to_regclass('public.geographic_units') IS NULL THEN
    RAISE EXCEPTION 'Additional guidance hardening preflight failed. Apply migration 28 and geography foundations first.';
  END IF;
END;
$preflight$;

-- Do not permit direct table reads. All reads go through scoped SECURITY DEFINER RPCs.

-- Capability visibility is limited to active District Counsellors whose
-- assigned geography is an actual district. RPCs still re-check exact scope.
CREATE OR REPLACE FUNCTION public.my_sadhna_can_manage_additional_guidance()
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN false;
  END IF;

  IF public.my_sadhna_is_super_admin() THEN
    RETURN true;
  END IF;

  v_id := public.my_sadhna_current_devotee_id();
  IF v_id IS NULL THEN
    RETURN false;
  END IF;

  RETURN EXISTS (
    SELECT 1
    FROM public.devotee_role_assignments a
    JOIN public.geographic_units gu ON gu.id=a.geography_unit_id
    WHERE a.devotee_id=v_id
      AND a.role_code='district_counsellor'
      AND a.is_active
      AND a.starts_on<=current_date
      AND (a.ends_on IS NULL OR a.ends_on>=current_date)
      AND gu.unit_type='district'
  );
END;
$function$;

REVOKE ALL ON public.devotee_additional_guidance_assignments FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.my_sadhna_list_additional_guidance_candidates(p_devotee_id uuid)
RETURNS TABLE(guide_devotee_id uuid, guide_name text, guide_role text, role_assignment_id uuid)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $function$
DECLARE
  v_super boolean;
  v_target_geo uuid;
  v_district uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE='42501';
  END IF;
  v_super := public.my_sadhna_is_super_admin();
  IF NOT v_super AND NOT public.my_sadhna_can_manage_additional_guidance() THEN
    RAISE EXCEPTION 'Only District Counsellors or Super Admin can manage additional guidance.' USING ERRCODE='42501';
  END IF;

  SELECT d.geography_unit_id INTO v_target_geo
  FROM public.devotees d
  WHERE d.id=p_devotee_id AND d.is_active;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Active devotee not found.' USING ERRCODE='P0002';
  END IF;
  IF v_target_geo IS NULL THEN
    RAISE EXCEPTION 'The devotee must have a geographic area assigned before additional guidance can be assigned.' USING ERRCODE='23514';
  END IF;

  WITH RECURSIVE ancestry(id,parent_id,unit_type,depth) AS (
    SELECT gu.id,gu.parent_id,gu.unit_type,0
    FROM public.geographic_units gu WHERE gu.id=v_target_geo
    UNION ALL
    SELECT parent.id,parent.parent_id,parent.unit_type,child.depth+1
    FROM public.geographic_units parent
    JOIN ancestry child ON parent.id=child.parent_id
  )
  SELECT id INTO v_district
  FROM ancestry
  WHERE unit_type='district'
  ORDER BY depth
  LIMIT 1;

  IF v_district IS NULL THEN
    RAISE EXCEPTION 'The devotee geographic area is not linked to a district.' USING ERRCODE='23514';
  END IF;

  IF NOT v_super AND NOT EXISTS (
    SELECT 1
    FROM public.devotee_role_assignments scope
    WHERE scope.devotee_id=public.my_sadhna_current_devotee_id()
      AND scope.role_code='district_counsellor'
      AND scope.is_active AND scope.starts_on<=current_date
      AND (scope.ends_on IS NULL OR scope.ends_on>=current_date)
      AND scope.geography_unit_id IS NOT NULL
      AND scope.geography_unit_id=v_district
  ) THEN
    RAISE EXCEPTION 'Devotee is outside your assigned district scope.' USING ERRCODE='42501';
  END IF;

  RETURN QUERY
  SELECT DISTINCT guide.id,guide.full_name,a.role_code,a.id
  FROM public.devotee_role_assignments a
  JOIN public.devotees guide ON guide.id=a.devotee_id AND guide.is_active
  WHERE a.role_code IN ('counsellor','mentor')
    AND a.is_active AND a.starts_on<=current_date
    AND (a.ends_on IS NULL OR a.ends_on>=current_date)
    AND a.geography_unit_id IS NOT NULL
    AND public.my_sadhna_geo_is_within(a.geography_unit_id,v_district)
    AND guide.id<>p_devotee_id
  ORDER BY guide.full_name;
END;
$function$;

-- The return shape is expanded with closure audit fields and an effective
-- status that also respects the linked guide role's current validity.
DROP FUNCTION IF EXISTS public.my_sadhna_list_devotee_additional_guidance(uuid);

CREATE FUNCTION public.my_sadhna_list_devotee_additional_guidance(p_devotee_id uuid)
RETURNS TABLE(
  id uuid,
  guide_devotee_id uuid,
  guide_name text,
  guide_role text,
  relationship_type text,
  assigned_on date,
  assigned_by_name text,
  notes text,
  is_active boolean,
  ended_on date,
  ended_by_name text,
  ended_at timestamptz,
  effective_is_active boolean
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $function$
DECLARE
  v_super boolean;
  v_target_geo uuid;
  v_district uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE='42501';
  END IF;
  v_super := public.my_sadhna_is_super_admin();
  IF NOT v_super AND NOT public.my_sadhna_can_manage_additional_guidance() THEN
    RAISE EXCEPTION 'Only District Counsellors or Super Admin can view additional guidance assignments.' USING ERRCODE='42501';
  END IF;

  SELECT d.geography_unit_id INTO v_target_geo
  FROM public.devotees d
  WHERE d.id=p_devotee_id AND d.is_active;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Active devotee not found.' USING ERRCODE='P0002';
  END IF;
  IF v_target_geo IS NULL THEN
    RAISE EXCEPTION 'The devotee has no geographic district scope.' USING ERRCODE='23514';
  END IF;

  WITH RECURSIVE ancestry(id,parent_id,unit_type,depth) AS (
    SELECT gu.id,gu.parent_id,gu.unit_type,0
    FROM public.geographic_units gu WHERE gu.id=v_target_geo
    UNION ALL
    SELECT parent.id,parent.parent_id,parent.unit_type,child.depth+1
    FROM public.geographic_units parent
    JOIN ancestry child ON parent.id=child.parent_id
  )
  SELECT id INTO v_district
  FROM ancestry
  WHERE unit_type='district'
  ORDER BY depth
  LIMIT 1;

  IF v_district IS NULL THEN
    RAISE EXCEPTION 'The devotee geographic area is not linked to a district.' USING ERRCODE='23514';
  END IF;

  IF NOT v_super AND NOT EXISTS (
    SELECT 1
    FROM public.devotee_role_assignments scope
    WHERE scope.devotee_id=public.my_sadhna_current_devotee_id()
      AND scope.role_code='district_counsellor'
      AND scope.is_active AND scope.starts_on<=current_date
      AND (scope.ends_on IS NULL OR scope.ends_on>=current_date)
      AND scope.geography_unit_id=v_district
  ) THEN
    RAISE EXCEPTION 'Devotee is outside your assigned district scope.' USING ERRCODE='42501';
  END IF;

  RETURN QUERY
  SELECT
    g.id,
    g.guide_devotee_id,
    d.full_name,
    a.role_code,
    g.relationship_type,
    g.starts_on,
    coalesce(assigned_by.full_name,'Super Admin'),
    g.notes,
    g.is_active,
    g.ends_on,
    ended_by.full_name,
    g.ended_at,
    (
      g.is_active
      AND d.is_active
      AND a.is_active
      AND a.starts_on<=current_date
      AND (a.ends_on IS NULL OR a.ends_on>=current_date)
      AND (
        (g.relationship_type='additional_counsellor' AND a.role_code='counsellor')
        OR
        (g.relationship_type='additional_mentor' AND a.role_code='mentor')
      )
    ) AS effective_is_active
  FROM public.devotee_additional_guidance_assignments g
  JOIN public.devotees d ON d.id=g.guide_devotee_id
  JOIN public.devotee_role_assignments a ON a.id=g.guide_role_assignment_id
  LEFT JOIN public.profiles assigned_by ON assigned_by.id=g.assigned_by_user_id
  LEFT JOIN public.profiles ended_by ON ended_by.id=g.ended_by_user_id
  WHERE g.devotee_id=p_devotee_id
    AND g.district_geography_unit_id=v_district
  ORDER BY
    (
      g.is_active
      AND d.is_active
      AND a.is_active
      AND a.starts_on<=current_date
      AND (a.ends_on IS NULL OR a.ends_on>=current_date)
      AND (
        (g.relationship_type='additional_counsellor' AND a.role_code='counsellor')
        OR
        (g.relationship_type='additional_mentor' AND a.role_code='mentor')
      )
    ) DESC,
    g.created_at DESC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_assign_additional_guidance(
  p_devotee_id uuid, p_guide_role_assignment_id uuid,
  p_relationship_type text DEFAULT 'additional_mentor', p_notes text DEFAULT NULL
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $function$
DECLARE
  v_super boolean;
  v_target_geo uuid;
  v_district uuid;
  v_guide uuid;
  v_role text;
  v_guide_geo uuid;
  v_new uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE='42501';
  END IF;
  v_super := public.my_sadhna_is_super_admin();
  IF NOT v_super AND NOT public.my_sadhna_can_manage_additional_guidance() THEN
    RAISE EXCEPTION 'Only District Counsellors or Super Admin can assign additional guidance.' USING ERRCODE='42501';
  END IF;
  IF p_relationship_type IS NULL OR p_relationship_type NOT IN ('additional_counsellor','additional_mentor') THEN
    RAISE EXCEPTION 'Invalid additional guidance type.' USING ERRCODE='22023';
  END IF;

  SELECT d.geography_unit_id INTO v_target_geo
  FROM public.devotees d
  WHERE d.id=p_devotee_id AND d.is_active;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Active devotee not found.' USING ERRCODE='P0002';
  END IF;
  IF v_target_geo IS NULL THEN
    RAISE EXCEPTION 'The devotee must have a geographic area assigned before additional guidance can be assigned.' USING ERRCODE='23514';
  END IF;

  WITH RECURSIVE ancestry(id,parent_id,unit_type,depth) AS (
    SELECT gu.id,gu.parent_id,gu.unit_type,0
    FROM public.geographic_units gu WHERE gu.id=v_target_geo
    UNION ALL
    SELECT parent.id,parent.parent_id,parent.unit_type,child.depth+1
    FROM public.geographic_units parent
    JOIN ancestry child ON parent.id=child.parent_id
  )
  SELECT id INTO v_district
  FROM ancestry
  WHERE unit_type='district'
  ORDER BY depth
  LIMIT 1;

  IF v_district IS NULL THEN
    RAISE EXCEPTION 'The devotee geographic area is not linked to a district.' USING ERRCODE='23514';
  END IF;

  IF NOT v_super AND NOT EXISTS (
    SELECT 1
    FROM public.devotee_role_assignments scope
    WHERE scope.devotee_id=public.my_sadhna_current_devotee_id()
      AND scope.role_code='district_counsellor'
      AND scope.is_active AND scope.starts_on<=current_date
      AND (scope.ends_on IS NULL OR scope.ends_on>=current_date)
      AND scope.geography_unit_id IS NOT NULL
      AND scope.geography_unit_id=v_district
  ) THEN
    RAISE EXCEPTION 'Devotee is outside your assigned district scope.' USING ERRCODE='42501';
  END IF;

  SELECT a.devotee_id,a.role_code,a.geography_unit_id
    INTO v_guide,v_role,v_guide_geo
  FROM public.devotee_role_assignments a
  JOIN public.devotees guide ON guide.id=a.devotee_id AND guide.is_active
  WHERE a.id=p_guide_role_assignment_id
    AND a.is_active AND a.starts_on<=current_date
    AND (a.ends_on IS NULL OR a.ends_on>=current_date)
    AND a.role_code IN ('counsellor','mentor')
    AND a.geography_unit_id IS NOT NULL;

  IF v_guide IS NULL THEN
    RAISE EXCEPTION 'Selected guide must be an active devotee with an active Counsellor or Mentor role and geographic scope.' USING ERRCODE='23514';
  END IF;
  IF p_relationship_type='additional_counsellor' AND v_role<>'counsellor' THEN
    RAISE EXCEPTION 'Select a Counsellor for additional counsellor assignment.' USING ERRCODE='23514';
  END IF;
  IF p_relationship_type='additional_mentor' AND v_role<>'mentor' THEN
    RAISE EXCEPTION 'Select a Mentor for additional mentor assignment.' USING ERRCODE='23514';
  END IF;
  IF v_guide=p_devotee_id THEN
    RAISE EXCEPTION 'A devotee cannot guide themselves.' USING ERRCODE='23514';
  END IF;
  IF NOT public.my_sadhna_geo_is_within(v_guide_geo,v_district) THEN
    RAISE EXCEPTION 'Selected guide is outside the devotee district.' USING ERRCODE='23514';
  END IF;

  INSERT INTO public.devotee_additional_guidance_assignments(
    devotee_id,guide_devotee_id,guide_role_assignment_id,district_geography_unit_id,
    relationship_type,assigned_by_user_id,notes)
  VALUES(p_devotee_id,v_guide,p_guide_role_assignment_id,v_district,
         p_relationship_type,auth.uid(),nullif(btrim(p_notes),''))
  RETURNING id INTO v_new;
  RETURN v_new;
EXCEPTION
  WHEN unique_violation THEN
    RAISE EXCEPTION 'This guide is already actively assigned to this devotee for the selected relationship type.' USING ERRCODE='23505';
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_end_additional_guidance(p_assignment_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $function$
DECLARE
  v_row public.devotee_additional_guidance_assignments%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE='42501';
  END IF;
  SELECT * INTO v_row
  FROM public.devotee_additional_guidance_assignments
  WHERE id=p_assignment_id AND is_active
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Active assignment not found.' USING ERRCODE='P0002';
  END IF;

  IF NOT public.my_sadhna_is_super_admin() THEN
    IF NOT public.my_sadhna_can_manage_additional_guidance() THEN
      RAISE EXCEPTION 'District authority required.' USING ERRCODE='42501';
    END IF;
    IF NOT EXISTS (
      SELECT 1
      FROM public.devotee_role_assignments scope
      WHERE scope.devotee_id=public.my_sadhna_current_devotee_id()
        AND scope.role_code='district_counsellor'
        AND scope.is_active AND scope.starts_on<=current_date
        AND (scope.ends_on IS NULL OR scope.ends_on>=current_date)
        AND scope.geography_unit_id IS NOT NULL
        AND scope.geography_unit_id=v_row.district_geography_unit_id
    ) THEN
      RAISE EXCEPTION 'Assignment is outside your active district authority.' USING ERRCODE='42501';
    END IF;
  END IF;

  UPDATE public.devotee_additional_guidance_assignments
  SET is_active=false,ends_on=current_date,ended_by_user_id=auth.uid(),
      ended_at=now(),updated_at=now()
  WHERE id=p_assignment_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_can_manage_additional_guidance() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_list_additional_guidance_candidates(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_list_devotee_additional_guidance(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_assign_additional_guidance(uuid,uuid,text,text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_end_additional_guidance(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_manage_additional_guidance() TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_list_additional_guidance_candidates(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_list_devotee_additional_guidance(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_assign_additional_guidance(uuid,uuid,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_end_additional_guidance(uuid) TO authenticated;

COMMIT;
NOTIFY pgrst, 'reload schema';
