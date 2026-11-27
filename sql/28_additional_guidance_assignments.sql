-- My Sadhna: district-authorised additional guidance assignments
-- Additive only. Does not alter profiles.preacher_id or primary auto-assignment.
BEGIN;
DO $preflight$
BEGIN
  IF to_regclass('public.devotees') IS NULL
     OR to_regclass('public.profiles') IS NULL
     OR to_regclass('public.devotee_role_assignments') IS NULL
     OR to_regclass('public.app_roles') IS NULL
     OR to_regprocedure('public.my_sadhna_is_super_admin()') IS NULL
     OR to_regprocedure('public.my_sadhna_geo_is_within(uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'Additional guidance preflight failed: required Phase A objects are missing.';
  END IF;
END;
$preflight$;

CREATE TABLE IF NOT EXISTS public.devotee_additional_guidance_assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  devotee_id uuid NOT NULL REFERENCES public.devotees(id) ON DELETE CASCADE,
  guide_devotee_id uuid NOT NULL REFERENCES public.devotees(id) ON DELETE RESTRICT,
  guide_role_assignment_id uuid NOT NULL REFERENCES public.devotee_role_assignments(id) ON DELETE RESTRICT,
  district_geography_unit_id uuid NULL REFERENCES public.geographic_units(id) ON DELETE RESTRICT,
  relationship_type text NOT NULL DEFAULT 'additional_mentor'
    CHECK (relationship_type IN ('additional_counsellor','additional_mentor')),
  is_active boolean NOT NULL DEFAULT true,
  starts_on date NOT NULL DEFAULT current_date,
  ends_on date NULL,
  assigned_by_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  ended_by_user_id uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  ended_at timestamptz NULL,
  notes text NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT additional_guidance_dates_check CHECK (ends_on IS NULL OR ends_on >= starts_on),
  CONSTRAINT additional_guidance_end_state_check CHECK (
    (is_active AND ended_at IS NULL) OR (NOT is_active AND ended_at IS NOT NULL)
  )
);
CREATE INDEX IF NOT EXISTS additional_guidance_devotee_active_idx
  ON public.devotee_additional_guidance_assignments(devotee_id, is_active, starts_on);
CREATE INDEX IF NOT EXISTS additional_guidance_guide_active_idx
  ON public.devotee_additional_guidance_assignments(guide_devotee_id, is_active, starts_on);
CREATE UNIQUE INDEX IF NOT EXISTS additional_guidance_active_pair_uq
  ON public.devotee_additional_guidance_assignments(devotee_id, guide_devotee_id, relationship_type)
  WHERE is_active = true;
ALTER TABLE public.devotee_additional_guidance_assignments ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.my_sadhna_can_manage_additional_guidance()
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp AS $function$
DECLARE v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RETURN false; END IF;
  IF public.my_sadhna_is_super_admin() THEN RETURN true; END IF;
  v_id := public.my_sadhna_current_devotee_id();
  IF v_id IS NULL THEN RETURN false; END IF;
  RETURN EXISTS (
    SELECT 1 FROM public.devotee_role_assignments a
    WHERE a.devotee_id = v_id AND a.role_code = 'district_counsellor'
      AND a.is_active AND a.starts_on <= current_date
      AND (a.ends_on IS NULL OR a.ends_on >= current_date)
      AND a.geography_unit_id IS NOT NULL
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_list_additional_guidance_candidates(p_devotee_id uuid)
RETURNS TABLE(guide_devotee_id uuid, guide_name text, guide_role text, role_assignment_id uuid)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $function$
DECLARE v_district uuid; v_is_super boolean;
BEGIN
  v_is_super := public.my_sadhna_is_super_admin();
  IF NOT v_is_super AND NOT public.my_sadhna_can_manage_additional_guidance() THEN
    RAISE EXCEPTION 'Only District Counsellors or Super Admin can manage additional guidance.' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.devotees d WHERE d.id=p_devotee_id AND d.is_active) THEN
    RAISE EXCEPTION 'Active devotee not found.' USING ERRCODE='P0002';
  END IF;
  IF NOT v_is_super THEN
    SELECT a.geography_unit_id INTO v_district
    FROM public.devotee_role_assignments a
    WHERE a.devotee_id=public.my_sadhna_current_devotee_id()
      AND a.role_code='district_counsellor' AND a.is_active
      AND a.starts_on<=current_date AND (a.ends_on IS NULL OR a.ends_on>=current_date)
      AND a.geography_unit_id IS NOT NULL
    ORDER BY a.created_at DESC LIMIT 1;
    IF NOT EXISTS (
      SELECT 1 FROM public.devotees d
      WHERE d.id=p_devotee_id AND d.geography_unit_id IS NOT NULL
        AND public.my_sadhna_geo_is_within(d.geography_unit_id,v_district)
    ) THEN RAISE EXCEPTION 'Devotee is outside your district.' USING ERRCODE='42501'; END IF;
  END IF;
  RETURN QUERY
  SELECT DISTINCT d.id, d.full_name, a.role_code, a.id
  FROM public.devotee_role_assignments a
  JOIN public.devotees d ON d.id=a.devotee_id AND d.is_active
  WHERE a.role_code IN ('counsellor','mentor') AND a.is_active
    AND a.starts_on<=current_date AND (a.ends_on IS NULL OR a.ends_on>=current_date)
    AND a.geography_unit_id IS NOT NULL
    AND (v_is_super OR public.my_sadhna_geo_is_within(a.geography_unit_id,v_district))
    AND d.id <> p_devotee_id
  ORDER BY d.full_name;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_list_devotee_additional_guidance(p_devotee_id uuid)
RETURNS TABLE(id uuid, guide_devotee_id uuid, guide_name text, guide_role text,
              relationship_type text, assigned_on date, assigned_by_name text, notes text, is_active boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $function$
DECLARE v_district uuid; v_super boolean;
BEGIN
  v_super := public.my_sadhna_is_super_admin();
  IF NOT v_super AND NOT public.my_sadhna_can_manage_additional_guidance() THEN
    RAISE EXCEPTION 'Only District Counsellors or Super Admin can view additional guidance assignments.' USING ERRCODE='42501';
  END IF;
  IF NOT v_super THEN
    SELECT a.geography_unit_id INTO v_district FROM public.devotee_role_assignments a
    WHERE a.devotee_id=public.my_sadhna_current_devotee_id() AND a.role_code='district_counsellor'
      AND a.is_active AND a.starts_on<=current_date AND (a.ends_on IS NULL OR a.ends_on>=current_date)
      AND a.geography_unit_id IS NOT NULL ORDER BY a.created_at DESC LIMIT 1;
    IF NOT EXISTS (SELECT 1 FROM public.devotees d WHERE d.id=p_devotee_id
      AND d.geography_unit_id IS NOT NULL AND public.my_sadhna_geo_is_within(d.geography_unit_id,v_district))
    THEN RAISE EXCEPTION 'Devotee is outside your district.' USING ERRCODE='42501'; END IF;
  END IF;
  RETURN QUERY SELECT g.id,g.guide_devotee_id,d.full_name,a.role_code,g.relationship_type,
    g.starts_on,coalesce(p.full_name,'Super Admin'),g.notes,g.is_active
  FROM public.devotee_additional_guidance_assignments g
  JOIN public.devotees d ON d.id=g.guide_devotee_id
  JOIN public.devotee_role_assignments a ON a.id=g.guide_role_assignment_id
  LEFT JOIN public.profiles p ON p.id=g.assigned_by_user_id
  WHERE g.devotee_id=p_devotee_id
    AND (v_super OR g.district_geography_unit_id=v_district)
  ORDER BY g.is_active DESC,g.created_at DESC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_assign_additional_guidance(
  p_devotee_id uuid, p_guide_role_assignment_id uuid,
  p_relationship_type text DEFAULT 'additional_mentor', p_notes text DEFAULT NULL
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $function$
DECLARE v_super boolean; v_district uuid; v_guide uuid; v_role text; v_guide_geo uuid; v_new uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required.' USING ERRCODE='42501'; END IF;
  v_super := public.my_sadhna_is_super_admin();
  IF NOT v_super AND NOT public.my_sadhna_can_manage_additional_guidance() THEN
    RAISE EXCEPTION 'Only District Counsellors or Super Admin can assign additional guidance.' USING ERRCODE='42501';
  END IF;
  IF p_relationship_type NOT IN ('additional_counsellor','additional_mentor') THEN
    RAISE EXCEPTION 'Invalid additional guidance type.' USING ERRCODE='22023';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.devotees d WHERE d.id=p_devotee_id AND d.is_active) THEN
    RAISE EXCEPTION 'Active devotee not found.' USING ERRCODE='P0002';
  END IF;
  IF NOT v_super THEN
    SELECT a.geography_unit_id INTO v_district FROM public.devotee_role_assignments a
    WHERE a.devotee_id=public.my_sadhna_current_devotee_id() AND a.role_code='district_counsellor'
      AND a.is_active AND a.starts_on<=current_date AND (a.ends_on IS NULL OR a.ends_on>=current_date)
      AND a.geography_unit_id IS NOT NULL ORDER BY a.created_at DESC LIMIT 1;
    IF NOT EXISTS (SELECT 1 FROM public.devotees d WHERE d.id=p_devotee_id
      AND d.geography_unit_id IS NOT NULL AND public.my_sadhna_geo_is_within(d.geography_unit_id,v_district))
    THEN RAISE EXCEPTION 'Devotee is outside your district.' USING ERRCODE='42501'; END IF;
  END IF;
  SELECT a.devotee_id,a.role_code,a.geography_unit_id INTO v_guide,v_role,v_guide_geo
  FROM public.devotee_role_assignments a
  WHERE a.id=p_guide_role_assignment_id AND a.is_active
    AND a.starts_on<=current_date AND (a.ends_on IS NULL OR a.ends_on>=current_date)
    AND a.role_code IN ('counsellor','mentor');
  IF v_guide IS NULL THEN RAISE EXCEPTION 'Selected guide is not an active Counsellor or Mentor.' USING ERRCODE='23514'; END IF;
  IF p_relationship_type='additional_counsellor' AND v_role<>'counsellor' THEN
    RAISE EXCEPTION 'Select a Counsellor for additional counsellor assignment.' USING ERRCODE='23514'; END IF;
  IF p_relationship_type='additional_mentor' AND v_role<>'mentor' THEN
    RAISE EXCEPTION 'Select a Mentor for additional mentor assignment.' USING ERRCODE='23514'; END IF;
  IF v_guide=p_devotee_id THEN RAISE EXCEPTION 'A devotee cannot guide themselves.' USING ERRCODE='23514'; END IF;
  IF NOT v_super AND NOT public.my_sadhna_geo_is_within(v_guide_geo,v_district) THEN
    RAISE EXCEPTION 'Selected guide is outside your district.' USING ERRCODE='42501'; END IF;
  INSERT INTO public.devotee_additional_guidance_assignments(
    devotee_id,guide_devotee_id,guide_role_assignment_id,district_geography_unit_id,
    relationship_type,assigned_by_user_id,notes)
  VALUES(p_devotee_id,v_guide,p_guide_role_assignment_id,v_district,
    p_relationship_type,auth.uid(),nullif(btrim(p_notes),'')) RETURNING id INTO v_new;
  RETURN v_new;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_end_additional_guidance(p_assignment_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $function$
DECLARE v_row public.devotee_additional_guidance_assignments%ROWTYPE; v_district uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required.' USING ERRCODE='42501'; END IF;
  SELECT * INTO v_row FROM public.devotee_additional_guidance_assignments WHERE id=p_assignment_id AND is_active FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Active assignment not found.' USING ERRCODE='P0002'; END IF;
  IF NOT public.my_sadhna_is_super_admin() THEN
    IF NOT public.my_sadhna_can_manage_additional_guidance() THEN RAISE EXCEPTION 'District authority required.' USING ERRCODE='42501'; END IF;
    SELECT a.geography_unit_id INTO v_district FROM public.devotee_role_assignments a
    WHERE a.devotee_id=public.my_sadhna_current_devotee_id() AND a.role_code='district_counsellor'
      AND a.is_active AND a.starts_on<=current_date AND (a.ends_on IS NULL OR a.ends_on>=current_date)
      AND a.geography_unit_id IS NOT NULL ORDER BY a.created_at DESC LIMIT 1;
    IF v_row.district_geography_unit_id IS DISTINCT FROM v_district THEN
      RAISE EXCEPTION 'Assignment is outside your district.' USING ERRCODE='42501'; END IF;
  END IF;
  UPDATE public.devotee_additional_guidance_assignments SET is_active=false,
    ends_on=current_date,ended_by_user_id=auth.uid(),ended_at=now(),updated_at=now()
  WHERE id=p_assignment_id;
END;
$function$;

REVOKE ALL ON public.devotee_additional_guidance_assignments FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.devotee_additional_guidance_assignments TO authenticated;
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
