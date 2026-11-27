-- My Sadhna SQL53: SQL authorization hardening across role hierarchy,
-- additional guidance, personal Sadhana items, area/superior helpers,
-- legacy leaderboard isolation, notification feed, and counselee-creation helper.
--
-- Safe to apply multiple times (idempotent DDL + CREATE OR REPLACE FUNCTION).

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Core admin & super-admin helpers: require active role definitions and
--    business-date-valid assignments rather than trusting stale profile strings.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.my_sadhna_is_super_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT auth.uid() IS NOT NULL AND (
    EXISTS (
      SELECT 1
      FROM public.profiles p
      WHERE p.id = auth.uid()
        AND p.role::text = 'super_admin'
    )
    OR EXISTS (
      SELECT 1
      FROM public.devotee_role_assignments a
      JOIN public.app_roles r
        ON r.role_code = a.role_code
       AND r.is_active = true
      WHERE a.devotee_id = public.my_sadhna_current_devotee_id()
        AND a.role_code = 'super_admin'
        AND a.is_active = true
        AND a.starts_on <= public.my_sadhna_business_date()
        AND (a.ends_on IS NULL OR a.ends_on >= public.my_sadhna_business_date())
    )
  );
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_is_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT auth.uid() IS NOT NULL AND (
    public.my_sadhna_is_super_admin()
    OR EXISTS (
      SELECT 1
      FROM public.devotee_role_assignments a
      JOIN public.app_roles r
        ON r.role_code = a.role_code
       AND r.is_active = true
      WHERE a.devotee_id = public.my_sadhna_current_devotee_id()
        AND a.role_code = 'administrator'
        AND a.is_active = true
        AND a.starts_on <= public.my_sadhna_business_date()
        AND (a.ends_on IS NULL OR a.ends_on >= public.my_sadhna_business_date())
    )
  );
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_is_super_admin() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_is_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_is_super_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_is_admin() TO authenticated;

-- -----------------------------------------------------------------------------
-- 2. my_sadhna_can_assign_role: require r.is_active = true and delegation
--    permission on the selected supervisor assignment in the staff branch.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.my_sadhna_can_assign_role(
  p_role_code text,
  p_geography_unit_id uuid,
  p_preacher_circle_id uuid,
  p_supervisor_assignment_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_parent_level integer;
  v_child_level integer;
  v_child_kind text;
  v_parent_geo uuid;
  v_parent_circle uuid;
BEGIN
  IF auth.uid() IS NULL THEN RETURN false; END IF;
  IF public.my_sadhna_is_super_admin() THEN RETURN true; END IF;
  IF NOT public.my_sadhna_has_permission('roles.assign_subordinates') THEN
    RETURN false;
  END IF;
  IF p_supervisor_assignment_id IS NULL THEN RETURN false; END IF;

  SELECT hierarchy_level, role_kind
    INTO v_child_level, v_child_kind
  FROM public.app_roles
  WHERE role_code = p_role_code AND is_active = true;

  IF v_child_level IS NULL THEN RETURN false; END IF;

  IF v_child_kind = 'base' THEN
    RETURN EXISTS (
      WITH RECURSIVE reporting_branch(id) AS (
        SELECT a.id
        FROM public.devotee_role_assignments a
        JOIN public.app_roles root_role
          ON root_role.role_code = a.role_code
         AND root_role.is_active = true
        JOIN public.app_role_permissions root_permission
          ON root_permission.role_code = a.role_code
         AND root_permission.permission_code = 'roles.assign_subordinates'
        WHERE a.devotee_id = public.my_sadhna_current_devotee_id()
          AND root_role.role_kind = 'hierarchical'
          AND a.is_active = true
          AND a.starts_on <= public.my_sadhna_business_date()
          AND (
            a.ends_on IS NULL
            OR a.ends_on >= public.my_sadhna_business_date()
          )
        UNION
        SELECT child.id
        FROM public.devotee_role_assignments child
        JOIN reporting_branch parent
          ON child.supervisor_assignment_id = parent.id
        JOIN public.app_roles child_role
          ON child_role.role_code = child.role_code
         AND child_role.is_active = true
        WHERE child.is_active = true
          AND child.starts_on <= public.my_sadhna_business_date()
          AND (
            child.ends_on IS NULL
            OR child.ends_on >= public.my_sadhna_business_date()
          )
      )
      SELECT 1
      FROM reporting_branch branch
      JOIN public.devotee_role_assignments parent_assignment
        ON parent_assignment.id = branch.id
      JOIN public.app_roles parent_role
        ON parent_role.role_code = parent_assignment.role_code
       AND parent_role.is_active = true
      JOIN public.app_role_permissions parent_permission
        ON parent_permission.role_code = parent_assignment.role_code
       AND parent_permission.permission_code = 'roles.assign_subordinates'
      WHERE parent_assignment.id = p_supervisor_assignment_id
        AND parent_role.role_kind = 'hierarchical'
        AND parent_role.hierarchy_level > v_child_level
        AND EXISTS (
          SELECT 1
          FROM public.app_role_permissions rp
          WHERE rp.role_code = parent_assignment.role_code
            AND rp.permission_code = 'devotees.manage'
        )
        AND EXISTS (
          SELECT 1
          FROM public.app_role_permissions rp
          WHERE rp.role_code = parent_assignment.role_code
            AND rp.permission_code = 'sadhana.record_assisted'
        )
    );
  END IF;

  -- Staff assignments must be directly beneath the creating user's own active,
  -- enabled hierarchical assignment, and that assignment must permit delegation.
  SELECT r.hierarchy_level, a.geography_unit_id, a.preacher_circle_id
    INTO v_parent_level, v_parent_geo, v_parent_circle
  FROM public.devotee_role_assignments a
  JOIN public.app_roles r
    ON r.role_code = a.role_code
   AND r.is_active = true
  JOIN public.app_role_permissions supervisor_permission
    ON supervisor_permission.role_code = a.role_code
   AND supervisor_permission.permission_code = 'roles.assign_subordinates'
  WHERE a.id = p_supervisor_assignment_id
    AND a.devotee_id = public.my_sadhna_current_devotee_id()
    AND r.role_kind = 'hierarchical'
    AND a.is_active = true
    AND a.starts_on <= public.my_sadhna_business_date()
    AND (
      a.ends_on IS NULL
      OR a.ends_on >= public.my_sadhna_business_date()
    );

  IF NOT FOUND OR v_child_level >= v_parent_level THEN
    RETURN false;
  END IF;

  IF p_geography_unit_id IS NULL AND p_preacher_circle_id IS NULL THEN
    RETURN false;
  END IF;

  IF p_geography_unit_id IS NOT NULL THEN
    IF v_parent_geo IS NOT NULL
       AND NOT public.my_sadhna_geo_is_within(
         p_geography_unit_id,
         v_parent_geo
       ) THEN
      RETURN false;
    END IF;

    IF v_parent_circle IS NOT NULL
       AND NOT public.my_sadhna_circle_covers_geography(
         v_parent_circle,
         p_geography_unit_id
       ) THEN
      RETURN false;
    END IF;
  END IF;

  IF p_preacher_circle_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1
      FROM public.preacher_circle_geography pcg
      WHERE pcg.preacher_circle_id = p_preacher_circle_id
        AND pcg.is_active = true
    ) THEN
      RETURN false;
    END IF;

    IF v_parent_geo IS NOT NULL AND EXISTS (
      SELECT 1
      FROM public.preacher_circle_geography child_scope
      WHERE child_scope.preacher_circle_id = p_preacher_circle_id
        AND child_scope.is_active = true
        AND NOT public.my_sadhna_geo_is_within(
          child_scope.geography_unit_id,
          v_parent_geo
        )
    ) THEN
      RETURN false;
    END IF;

    IF v_parent_circle IS NOT NULL
       AND NOT public.my_sadhna_circle_is_within(
         p_preacher_circle_id,
         v_parent_circle
       ) THEN
      RETURN false;
    END IF;
  END IF;

  RETURN true;
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_can_assign_role(text, uuid, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_assign_role(text, uuid, uuid, uuid) TO authenticated;

-- -----------------------------------------------------------------------------
-- 3. Additional guidance table (idempotent) & all five SQL29 RPCs hardened
--    with app_roles.is_active = true and my_sadhna_business_date().
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.devotee_additional_guidance_assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  devotee_id uuid NOT NULL REFERENCES public.devotees(id) ON DELETE CASCADE,
  guide_devotee_id uuid NOT NULL REFERENCES public.devotees(id) ON DELETE RESTRICT,
  guide_role_assignment_id uuid NOT NULL REFERENCES public.devotee_role_assignments(id) ON DELETE RESTRICT,
  district_geography_unit_id uuid NULL REFERENCES public.geographic_units(id) ON DELETE RESTRICT,
  relationship_type text NOT NULL DEFAULT 'additional_mentor'
    CHECK (relationship_type IN ('additional_counsellor', 'additional_mentor')),
  is_active boolean NOT NULL DEFAULT true,
  starts_on date NOT NULL DEFAULT public.my_sadhna_business_date(),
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
REVOKE ALL ON public.devotee_additional_guidance_assignments FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.my_sadhna_can_manage_additional_guidance()
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_id uuid;
  v_today date := public.my_sadhna_business_date();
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
    JOIN public.app_roles r
      ON r.role_code = a.role_code
     AND r.is_active = true
    JOIN public.geographic_units gu
      ON gu.id = a.geography_unit_id
     AND gu.is_active = true
    WHERE a.devotee_id = v_id
      AND a.role_code = 'district_counsellor'
      AND a.is_active = true
      AND a.starts_on <= v_today
      AND (a.ends_on IS NULL OR a.ends_on >= v_today)
      AND gu.unit_type = 'district'
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_list_additional_guidance_candidates(p_devotee_id uuid)
RETURNS TABLE(guide_devotee_id uuid, guide_name text, guide_role text, role_assignment_id uuid)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_super boolean;
  v_target_geo uuid;
  v_district uuid;
  v_today date := public.my_sadhna_business_date();
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  v_super := public.my_sadhna_is_super_admin();
  IF NOT v_super AND NOT public.my_sadhna_can_manage_additional_guidance() THEN
    RAISE EXCEPTION 'Only District Counsellors or Super Admin can manage additional guidance.' USING ERRCODE = '42501';
  END IF;

  SELECT d.geography_unit_id INTO v_target_geo
  FROM public.devotees d
  WHERE d.id = p_devotee_id AND d.is_active = true;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Active devotee not found.' USING ERRCODE = 'P0002';
  END IF;
  IF v_target_geo IS NULL THEN
    RAISE EXCEPTION 'The devotee must have a geographic area assigned before additional guidance can be assigned.' USING ERRCODE = '23514';
  END IF;

  WITH RECURSIVE ancestry(id, parent_id, unit_type, depth) AS (
    SELECT gu.id, gu.parent_id, gu.unit_type, 0
    FROM public.geographic_units gu WHERE gu.id = v_target_geo
    UNION ALL
    SELECT parent.id, parent.parent_id, parent.unit_type, child.depth + 1
    FROM public.geographic_units parent
    JOIN ancestry child ON parent.id = child.parent_id
  )
  SELECT id INTO v_district
  FROM ancestry
  WHERE unit_type = 'district'
  ORDER BY depth
  LIMIT 1;

  IF v_district IS NULL THEN
    RAISE EXCEPTION 'The devotee geographic area is not linked to a district.' USING ERRCODE = '23514';
  END IF;

  IF NOT v_super AND NOT EXISTS (
    SELECT 1
    FROM public.devotee_role_assignments scope
    JOIN public.app_roles sr
      ON sr.role_code = scope.role_code
     AND sr.is_active = true
    WHERE scope.devotee_id = public.my_sadhna_current_devotee_id()
      AND scope.role_code = 'district_counsellor'
      AND scope.is_active = true
      AND scope.starts_on <= v_today
      AND (scope.ends_on IS NULL OR scope.ends_on >= v_today)
      AND scope.geography_unit_id IS NOT NULL
      AND scope.geography_unit_id = v_district
  ) THEN
    RAISE EXCEPTION 'Devotee is outside your assigned district scope.' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT DISTINCT guide.id, guide.full_name, a.role_code, a.id
  FROM public.devotee_role_assignments a
  JOIN public.app_roles r
    ON r.role_code = a.role_code
   AND r.is_active = true
  JOIN public.devotees guide
    ON guide.id = a.devotee_id
   AND guide.is_active = true
  WHERE a.role_code IN ('counsellor', 'mentor')
    AND a.is_active = true
    AND a.starts_on <= v_today
    AND (a.ends_on IS NULL OR a.ends_on >= v_today)
    AND a.geography_unit_id IS NOT NULL
    AND public.my_sadhna_geo_is_within(a.geography_unit_id, v_district)
    AND guide.id <> p_devotee_id
  ORDER BY guide.full_name;
END;
$function$;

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
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_super boolean;
  v_target_geo uuid;
  v_district uuid;
  v_today date := public.my_sadhna_business_date();
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  v_super := public.my_sadhna_is_super_admin();
  IF NOT v_super AND NOT public.my_sadhna_can_manage_additional_guidance() THEN
    RAISE EXCEPTION 'Only District Counsellors or Super Admin can view additional guidance assignments.' USING ERRCODE = '42501';
  END IF;

  SELECT d.geography_unit_id INTO v_target_geo
  FROM public.devotees d
  WHERE d.id = p_devotee_id AND d.is_active = true;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Active devotee not found.' USING ERRCODE = 'P0002';
  END IF;
  IF v_target_geo IS NULL THEN
    RAISE EXCEPTION 'The devotee has no geographic district scope.' USING ERRCODE = '23514';
  END IF;

  WITH RECURSIVE ancestry(id, parent_id, unit_type, depth) AS (
    SELECT gu.id, gu.parent_id, gu.unit_type, 0
    FROM public.geographic_units gu WHERE gu.id = v_target_geo
    UNION ALL
    SELECT parent.id, parent.parent_id, parent.unit_type, child.depth + 1
    FROM public.geographic_units parent
    JOIN ancestry child ON parent.id = child.parent_id
  )
  SELECT ancestry.id INTO v_district
  FROM ancestry
  WHERE ancestry.unit_type = 'district'
  ORDER BY ancestry.depth
  LIMIT 1;

  IF v_district IS NULL THEN
    RAISE EXCEPTION 'The devotee geographic area is not linked to a district.' USING ERRCODE = '23514';
  END IF;

  IF NOT v_super AND NOT EXISTS (
    SELECT 1
    FROM public.devotee_role_assignments scope
    JOIN public.app_roles sr
      ON sr.role_code = scope.role_code
     AND sr.is_active = true
    WHERE scope.devotee_id = public.my_sadhna_current_devotee_id()
      AND scope.role_code = 'district_counsellor'
      AND scope.is_active = true
      AND scope.starts_on <= v_today
      AND (scope.ends_on IS NULL OR scope.ends_on >= v_today)
      AND scope.geography_unit_id = v_district
  ) THEN
    RAISE EXCEPTION 'Devotee is outside your assigned district scope.' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    g.id,
    g.guide_devotee_id,
    d.full_name,
    a.role_code,
    g.relationship_type,
    g.starts_on,
    coalesce(assigned_by.full_name, 'Super Admin'),
    g.notes,
    g.is_active,
    g.ends_on,
    ended_by.full_name,
    g.ended_at,
    (
      g.is_active
      AND d.is_active
      AND r.is_active
      AND a.is_active
      AND a.starts_on <= v_today
      AND (a.ends_on IS NULL OR a.ends_on >= v_today)
      AND (
        (g.relationship_type = 'additional_counsellor' AND a.role_code = 'counsellor')
        OR
        (g.relationship_type = 'additional_mentor' AND a.role_code = 'mentor')
      )
    ) AS effective_is_active
  FROM public.devotee_additional_guidance_assignments g
  JOIN public.devotees d ON d.id = g.guide_devotee_id
  JOIN public.devotee_role_assignments a ON a.id = g.guide_role_assignment_id
  JOIN public.app_roles r ON r.role_code = a.role_code
  LEFT JOIN public.profiles assigned_by ON assigned_by.id = g.assigned_by_user_id
  LEFT JOIN public.profiles ended_by ON ended_by.id = g.ended_by_user_id
  WHERE g.devotee_id = p_devotee_id
    AND g.district_geography_unit_id = v_district
  ORDER BY
    (
      g.is_active
      AND d.is_active
      AND r.is_active
      AND a.is_active
      AND a.starts_on <= v_today
      AND (a.ends_on IS NULL OR a.ends_on >= v_today)
      AND (
        (g.relationship_type = 'additional_counsellor' AND a.role_code = 'counsellor')
        OR
        (g.relationship_type = 'additional_mentor' AND a.role_code = 'mentor')
      )
    ) DESC,
    g.created_at DESC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_assign_additional_guidance(
  p_devotee_id uuid,
  p_guide_role_assignment_id uuid,
  p_relationship_type text DEFAULT 'additional_mentor',
  p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_super boolean;
  v_target_geo uuid;
  v_district uuid;
  v_guide uuid;
  v_role text;
  v_guide_geo uuid;
  v_new uuid;
  v_today date := public.my_sadhna_business_date();
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  v_super := public.my_sadhna_is_super_admin();
  IF NOT v_super AND NOT public.my_sadhna_can_manage_additional_guidance() THEN
    RAISE EXCEPTION 'Only District Counsellors or Super Admin can assign additional guidance.' USING ERRCODE = '42501';
  END IF;
  IF p_relationship_type IS NULL OR p_relationship_type NOT IN ('additional_counsellor', 'additional_mentor') THEN
    RAISE EXCEPTION 'Invalid additional guidance type.' USING ERRCODE = '22023';
  END IF;

  SELECT d.geography_unit_id INTO v_target_geo
  FROM public.devotees d
  WHERE d.id = p_devotee_id AND d.is_active = true;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Active devotee not found.' USING ERRCODE = 'P0002';
  END IF;
  IF v_target_geo IS NULL THEN
    RAISE EXCEPTION 'The devotee must have a geographic area assigned before additional guidance can be assigned.' USING ERRCODE = '23514';
  END IF;

  WITH RECURSIVE ancestry(id, parent_id, unit_type, depth) AS (
    SELECT gu.id, gu.parent_id, gu.unit_type, 0
    FROM public.geographic_units gu WHERE gu.id = v_target_geo
    UNION ALL
    SELECT parent.id, parent.parent_id, parent.unit_type, child.depth + 1
    FROM public.geographic_units parent
    JOIN ancestry child ON parent.id = child.parent_id
  )
  SELECT id INTO v_district
  FROM ancestry
  WHERE unit_type = 'district'
  ORDER BY depth
  LIMIT 1;

  IF v_district IS NULL THEN
    RAISE EXCEPTION 'The devotee geographic area is not linked to a district.' USING ERRCODE = '23514';
  END IF;

  IF NOT v_super AND NOT EXISTS (
    SELECT 1
    FROM public.devotee_role_assignments scope
    JOIN public.app_roles sr
      ON sr.role_code = scope.role_code
     AND sr.is_active = true
    WHERE scope.devotee_id = public.my_sadhna_current_devotee_id()
      AND scope.role_code = 'district_counsellor'
      AND scope.is_active = true
      AND scope.starts_on <= v_today
      AND (scope.ends_on IS NULL OR scope.ends_on >= v_today)
      AND scope.geography_unit_id IS NOT NULL
      AND scope.geography_unit_id = v_district
  ) THEN
    RAISE EXCEPTION 'Devotee is outside your assigned district scope.' USING ERRCODE = '42501';
  END IF;

  SELECT a.devotee_id, a.role_code, a.geography_unit_id
    INTO v_guide, v_role, v_guide_geo
  FROM public.devotee_role_assignments a
  JOIN public.app_roles r
    ON r.role_code = a.role_code
   AND r.is_active = true
  JOIN public.devotees guide
    ON guide.id = a.devotee_id
   AND guide.is_active = true
  WHERE a.id = p_guide_role_assignment_id
    AND a.is_active = true
    AND a.starts_on <= v_today
    AND (a.ends_on IS NULL OR a.ends_on >= v_today)
    AND a.role_code IN ('counsellor', 'mentor')
    AND a.geography_unit_id IS NOT NULL;

  IF v_guide IS NULL THEN
    RAISE EXCEPTION 'Selected guide must be an active devotee with an active Counsellor or Mentor role and geographic scope.' USING ERRCODE = '23514';
  END IF;
  IF p_relationship_type = 'additional_counsellor' AND v_role <> 'counsellor' THEN
    RAISE EXCEPTION 'Select a Counsellor for additional counsellor assignment.' USING ERRCODE = '23514';
  END IF;
  IF p_relationship_type = 'additional_mentor' AND v_role <> 'mentor' THEN
    RAISE EXCEPTION 'Select a Mentor for additional mentor assignment.' USING ERRCODE = '23514';
  END IF;
  IF v_guide = p_devotee_id THEN
    RAISE EXCEPTION 'A devotee cannot guide themselves.' USING ERRCODE = '23514';
  END IF;
  IF NOT public.my_sadhna_geo_is_within(v_guide_geo, v_district) THEN
    RAISE EXCEPTION 'Selected guide is outside the devotee district.' USING ERRCODE = '23514';
  END IF;

  INSERT INTO public.devotee_additional_guidance_assignments(
    devotee_id, guide_devotee_id, guide_role_assignment_id, district_geography_unit_id,
    relationship_type, starts_on, assigned_by_user_id, notes
  )
  VALUES(
    p_devotee_id, v_guide, p_guide_role_assignment_id, v_district,
    p_relationship_type, v_today, auth.uid(), nullif(btrim(p_notes), '')
  )
  RETURNING id INTO v_new;

  RETURN v_new;
EXCEPTION
  WHEN unique_violation THEN
    RAISE EXCEPTION 'This guide is already actively assigned to this devotee for the selected relationship type.' USING ERRCODE = '23505';
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_end_additional_guidance(p_assignment_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_row public.devotee_additional_guidance_assignments%ROWTYPE;
  v_today date := public.my_sadhna_business_date();
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_row
  FROM public.devotee_additional_guidance_assignments
  WHERE id = p_assignment_id AND is_active = true
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Active assignment not found.' USING ERRCODE = 'P0002';
  END IF;

  IF NOT public.my_sadhna_is_super_admin() THEN
    IF NOT public.my_sadhna_can_manage_additional_guidance() THEN
      RAISE EXCEPTION 'District authority required.' USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (
      SELECT 1
      FROM public.devotee_role_assignments scope
      JOIN public.app_roles sr
        ON sr.role_code = scope.role_code
       AND sr.is_active = true
      WHERE scope.devotee_id = public.my_sadhna_current_devotee_id()
        AND scope.role_code = 'district_counsellor'
        AND scope.is_active = true
        AND scope.starts_on <= v_today
        AND (scope.ends_on IS NULL OR scope.ends_on >= v_today)
        AND scope.geography_unit_id IS NOT NULL
        AND scope.geography_unit_id = v_row.district_geography_unit_id
    ) THEN
      RAISE EXCEPTION 'Assignment is outside your active district authority.' USING ERRCODE = '42501';
    END IF;
  END IF;

  UPDATE public.devotee_additional_guidance_assignments
  SET is_active = false,
      ends_on = v_today,
      ended_by_user_id = auth.uid(),
      ended_at = now(),
      updated_at = now()
  WHERE id = p_assignment_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_can_manage_additional_guidance() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_list_additional_guidance_candidates(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_list_devotee_additional_guidance(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_assign_additional_guidance(uuid, uuid, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_end_additional_guidance(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_manage_additional_guidance() TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_list_additional_guidance_candidates(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_list_devotee_additional_guidance(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_assign_additional_guidance(uuid, uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_end_additional_guidance(uuid) TO authenticated;

-- -----------------------------------------------------------------------------
-- 4. Superior-chain & area-matching helpers: require app_roles.is_active = true
--    on both root and recursive role traversal paths.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.my_sadhna_is_superior_of(p_staff_devotee_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH RECURSIVE assignment_branch(id, devotee_id) AS (
    SELECT a.id, a.devotee_id
    FROM public.devotee_role_assignments a
    JOIN public.app_roles root_role
      ON root_role.role_code = a.role_code
     AND root_role.is_active = true
    WHERE a.devotee_id = public.my_sadhna_current_devotee_id()
      AND root_role.role_kind = 'hierarchical'
      AND (a.geography_unit_id IS NOT NULL OR a.preacher_circle_id IS NOT NULL)
      AND a.is_active = true
      AND a.starts_on <= public.my_sadhna_business_date()
      AND (a.ends_on IS NULL OR a.ends_on >= public.my_sadhna_business_date())
    UNION ALL
    SELECT child.id, child.devotee_id
    FROM public.devotee_role_assignments child
    JOIN assignment_branch parent
      ON child.supervisor_assignment_id = parent.id
    JOIN public.app_roles child_role
      ON child_role.role_code = child.role_code
     AND child_role.is_active = true
    WHERE child.is_active = true
      AND child.starts_on <= public.my_sadhna_business_date()
      AND (child.ends_on IS NULL OR child.ends_on >= public.my_sadhna_business_date())
  )
  SELECT auth.uid() IS NOT NULL AND (
    public.my_sadhna_is_super_admin()
    OR (
      public.my_sadhna_has_permission('comments.view_superior')
      AND EXISTS (
        SELECT 1
        FROM assignment_branch
        WHERE devotee_id = p_staff_devotee_id
          AND devotee_id IS DISTINCT FROM public.my_sadhna_current_devotee_id()
      )
    )
  );
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_user_matches_geography(p_target_geography_unit_id uuid)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_devotee_id uuid;
  v_profile_geo uuid;
BEGIN
  IF auth.uid() IS NULL OR p_target_geography_unit_id IS NULL THEN RETURN false; END IF;
  IF public.my_sadhna_is_super_admin() THEN RETURN true; END IF;
  v_devotee_id := public.my_sadhna_current_devotee_id();
  IF v_devotee_id IS NULL THEN RETURN false; END IF;

  SELECT d.geography_unit_id INTO v_profile_geo
  FROM public.devotees d
  WHERE d.id = v_devotee_id AND d.is_active = true;
  IF v_profile_geo IS NOT NULL
     AND public.my_sadhna_geo_is_within(v_profile_geo, p_target_geography_unit_id) THEN
    RETURN true;
  END IF;

  RETURN EXISTS (
    WITH RECURSIVE viewer_assignments AS (
      SELECT a.id, a.supervisor_assignment_id, a.geography_unit_id, a.preacher_circle_id
      FROM public.devotee_role_assignments a
      JOIN public.app_roles root_role
        ON root_role.role_code = a.role_code
       AND root_role.is_active = true
      WHERE a.devotee_id = v_devotee_id
        AND a.is_active = true
        AND a.starts_on <= public.my_sadhna_business_date()
        AND (a.ends_on IS NULL OR a.ends_on >= public.my_sadhna_business_date())
      UNION ALL
      SELECT parent.id, parent.supervisor_assignment_id, parent.geography_unit_id, parent.preacher_circle_id
      FROM public.devotee_role_assignments parent
      JOIN viewer_assignments child
        ON child.supervisor_assignment_id = parent.id
      JOIN public.app_roles parent_role
        ON parent_role.role_code = parent.role_code
       AND parent_role.is_active = true
      WHERE parent.is_active = true
        AND parent.starts_on <= public.my_sadhna_business_date()
        AND (parent.ends_on IS NULL OR parent.ends_on >= public.my_sadhna_business_date())
    )
    SELECT 1
    FROM viewer_assignments a
    WHERE (
      a.geography_unit_id IS NOT NULL AND (
        public.my_sadhna_geo_is_within(a.geography_unit_id, p_target_geography_unit_id)
        OR public.my_sadhna_geo_is_within(p_target_geography_unit_id, a.geography_unit_id)
      )
    ) OR (
      a.preacher_circle_id IS NOT NULL
      AND public.my_sadhna_circle_covers_geography(a.preacher_circle_id, p_target_geography_unit_id)
    )
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_user_matches_area_announcement(
  p_target_geography_unit_id uuid,
  p_target_role_assignment_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_current_devotee uuid;
BEGIN
  IF auth.uid() IS NULL THEN RETURN false; END IF;
  IF public.my_sadhna_is_super_admin() THEN RETURN true; END IF;
  v_current_devotee := public.my_sadhna_current_devotee_id();
  IF v_current_devotee IS NULL THEN RETURN false; END IF;

  IF p_target_role_assignment_id IS NOT NULL THEN
    RETURN EXISTS (
      WITH RECURSIVE target_branch(id, devotee_id) AS (
        SELECT a.id, a.devotee_id
        FROM public.devotee_role_assignments a
        JOIN public.app_roles root_role
          ON root_role.role_code = a.role_code
         AND root_role.is_active = true
        WHERE a.id = p_target_role_assignment_id
          AND a.is_active = true
          AND a.starts_on <= public.my_sadhna_business_date()
          AND (a.ends_on IS NULL OR a.ends_on >= public.my_sadhna_business_date())
        UNION ALL
        SELECT child.id, child.devotee_id
        FROM public.devotee_role_assignments child
        JOIN target_branch parent
          ON child.supervisor_assignment_id = parent.id
        JOIN public.app_roles child_role
          ON child_role.role_code = child.role_code
         AND child_role.is_active = true
        WHERE child.is_active = true
          AND child.starts_on <= public.my_sadhna_business_date()
          AND (child.ends_on IS NULL OR child.ends_on >= public.my_sadhna_business_date())
      )
      SELECT 1 FROM target_branch WHERE devotee_id = v_current_devotee
    );
  END IF;

  RETURN public.my_sadhna_user_matches_geography(p_target_geography_unit_id);
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_is_superior_of(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_user_matches_geography(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_user_matches_area_announcement(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_is_superior_of(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_user_matches_geography(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_user_matches_area_announcement(uuid, uuid) TO authenticated;

-- -----------------------------------------------------------------------------
-- 5. Personal Sadhana item RPCs: explicit auth.uid() IS NULL rejection and
--    IS DISTINCT FROM identity comparisons.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.my_sadhna_save_personal_sadhana_item(
  p_item_type text,
  p_option_value_id uuid,
  p_devotee_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_current_devotee_id uuid;
  v_devotee uuid;
  v_label text;
  v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  v_current_devotee_id := public.my_sadhna_current_devotee_id();
  v_devotee := coalesce(p_devotee_id, v_current_devotee_id);
  IF v_devotee IS NULL THEN
    RAISE EXCEPTION 'Devotee identity is unavailable.' USING ERRCODE = '42501';
  END IF;

  IF v_devotee IS DISTINCT FROM v_current_devotee_id
     AND NOT public.my_sadhna_can_record_sadhana(v_devotee)
     AND NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'You cannot manage Sadhana selections for this devotee.' USING ERRCODE = '42501';
  END IF;

  IF p_item_type NOT IN ('book', 'seva') THEN
    RAISE EXCEPTION 'Unsupported Sadhana item type.' USING ERRCODE = '22023';
  END IF;

  SELECT label INTO v_label
  FROM public.option_values
  WHERE id = p_option_value_id
    AND option_set_key = p_item_type
    AND is_active = true;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The selected option is no longer active.' USING ERRCODE = 'P0002';
  END IF;

  INSERT INTO public.devotee_saved_sadhana_items(
    devotee_id, item_type, option_value_id, label_snapshot, created_by_user_id
  )
  VALUES(v_devotee, p_item_type, p_option_value_id, v_label, auth.uid())
  ON CONFLICT(devotee_id, item_type, option_value_id) DO UPDATE
    SET is_active = true, label_snapshot = EXCLUDED.label_snapshot, updated_at = now();

  SELECT id INTO v_id
  FROM public.devotee_saved_sadhana_items
  WHERE devotee_id = v_devotee
    AND item_type = p_item_type
    AND option_value_id = p_option_value_id;
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_remove_personal_sadhana_item(
  p_saved_item_id uuid,
  p_devotee_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_current_devotee_id uuid;
  v_devotee uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  v_current_devotee_id := public.my_sadhna_current_devotee_id();
  v_devotee := coalesce(p_devotee_id, v_current_devotee_id);
  IF v_devotee IS NULL THEN
    RAISE EXCEPTION 'Devotee identity is unavailable.' USING ERRCODE = '42501';
  END IF;

  IF v_devotee IS DISTINCT FROM v_current_devotee_id
     AND NOT public.my_sadhna_can_record_sadhana(v_devotee)
     AND NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'You cannot change this devotee''s saved Sadhana items.'
      USING ERRCODE = '42501';
  END IF;

  UPDATE public.devotee_saved_sadhana_items
  SET is_active = false, updated_at = now()
  WHERE id = p_saved_item_id
    AND devotee_id = v_devotee;
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_save_personal_sadhana_item(text, uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_remove_personal_sadhana_item(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_save_personal_sadhana_item(text, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_remove_personal_sadhana_item(uuid, uuid) TO authenticated;

-- -----------------------------------------------------------------------------
-- 6. get_top_rankings: preserve legacy APK signature & compatibility while
--    enforcing circle-scoped authorization equivalent to
--    my_sadhna_get_leaderboard_page.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_top_rankings(
  p_period_type text,
  p_preacher_id uuid DEFAULT NULL::uuid
)
RETURNS TABLE(
  rank bigint,
  user_id uuid,
  devotee_name text,
  preacher_id uuid,
  preacher_title text,
  preacher_suffix text,
  total_sp numeric,
  total_rounds bigint,
  is_current_user boolean,
  avatar_badge text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_today date := public.my_sadhna_business_date();
  v_start_date date;
  v_current_devotee_id uuid;
  v_current_circle_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.'
      USING ERRCODE = '42501';
  END IF;

  IF p_period_type = 'weekly' THEN
    v_start_date := date_trunc('week', v_today::timestamp)::date;
  ELSIF p_period_type = 'monthly' THEN
    v_start_date := date_trunc('month', v_today::timestamp)::date;
  ELSE
    RAISE EXCEPTION 'Invalid period type. Use weekly or monthly.'
      USING ERRCODE = '22023';
  END IF;

  SELECT p.devotee_id, d.preacher_circle_id
    INTO v_current_devotee_id, v_current_circle_id
  FROM public.profiles p
  LEFT JOIN public.devotees d ON d.id = p.devotee_id
  WHERE p.id = auth.uid();

  IF NOT public.my_sadhna_is_admin() THEN
    IF v_current_circle_id IS NULL THEN
      RETURN;
    END IF;
    IF p_preacher_id IS NOT NULL
       AND p_preacher_id IS DISTINCT FROM v_current_circle_id THEN
      RAISE EXCEPTION 'You may only view your own preacher circle leaderboard.'
        USING ERRCODE = '42501';
    END IF;
    p_preacher_id := v_current_circle_id;
  END IF;

  RETURN QUERY
  WITH eligible AS (
    SELECT d.id AS devotee_id,
           d.account_user_id,
           d.full_name,
           d.preacher_circle_id,
           d.avatar_badge,
           d.hide_name_on_leaderboard
    FROM public.devotees d
    WHERE d.is_active = true
      AND d.is_approved = true
      AND d.account_user_id IS NOT NULL
      AND EXISTS (
        SELECT 1
        FROM public.devotee_role_assignments dra
        JOIN public.app_roles ar
          ON ar.role_code = dra.role_code
         AND ar.is_active = true
        WHERE dra.devotee_id = d.id
          AND dra.role_code = 'devotee'
          AND dra.is_active = true
          AND dra.starts_on <= v_today
          AND (dra.ends_on IS NULL OR dra.ends_on >= v_today)
      )
      AND (p_preacher_id IS NULL OR d.preacher_circle_id = p_preacher_id)
  ),
  user_stats AS (
    SELECT
      e.devotee_id,
      e.account_user_id,
      e.full_name,
      e.preacher_circle_id,
      e.avatar_badge,
      e.hide_name_on_leaderboard,
      COALESCE(SUM(se.calculated_score), 0)::numeric AS calc_sp,
      COALESCE(SUM(se.chanting_rounds), 0)::bigint AS calc_rounds
    FROM eligible e
    JOIN public.sadhana_entries se
      ON se.devotee_id = e.devotee_id
     AND se.entry_date >= v_start_date
     AND se.entry_date <= v_today
    GROUP BY e.devotee_id, e.account_user_id, e.full_name,
             e.preacher_circle_id, e.avatar_badge, e.hide_name_on_leaderboard
  ),
  ranked AS (
    SELECT
      DENSE_RANK() OVER (
        ORDER BY us.calc_sp DESC, us.calc_rounds DESC
      )::bigint AS item_rank,
      us.account_user_id AS item_user_id,
      CASE
        WHEN us.hide_name_on_leaderboard = true
             AND us.devotee_id IS DISTINCT FROM v_current_devotee_id
          THEN SUBSTRING(COALESCE(us.full_name::text, 'Devotee') FROM 1 FOR 1) || '***'
        ELSE COALESCE(us.full_name::text, 'Devotee')
      END::text AS item_devotee_name,
      us.preacher_circle_id AS item_preacher_id,
      COALESCE(pr.display_title::text, 'General Circle')::text AS item_preacher_title,
      COALESCE(pr.code_suffix::text, 'GEN')::text AS item_preacher_suffix,
      us.calc_sp AS item_total_sp,
      us.calc_rounds AS item_total_rounds,
      (us.devotee_id = v_current_devotee_id)::boolean AS item_is_current_user,
      COALESCE(us.avatar_badge::text, '📿')::text AS item_avatar_badge
    FROM user_stats us
    LEFT JOIN public.preachers pr ON pr.id = us.preacher_circle_id
    WHERE us.calc_sp > 0
  )
  SELECT
    r.item_rank,
    r.item_user_id,
    r.item_devotee_name,
    r.item_preacher_id,
    r.item_preacher_title,
    r.item_preacher_suffix,
    r.item_total_sp,
    r.item_total_rounds,
    r.item_is_current_user,
    r.item_avatar_badge
  FROM ranked AS r
  WHERE r.item_rank <= 10 OR r.item_is_current_user = true
  ORDER BY r.item_rank ASC, r.item_total_sp DESC, r.item_total_rounds DESC;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_top_rankings(text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_top_rankings(text, uuid) TO authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 7. Notification feed & commentable devotees cleanup: respect active roles
--    and IS DISTINCT FROM comparisons.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_user_notification_feed()
RETURNS TABLE(
  id uuid,
  title text,
  body text,
  sender_name text,
  created_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_devotee_id uuid;
  v_preacher_id uuid;
  v_is_admin boolean;
  v_is_active_preacher boolean;
  v_is_active_devotee boolean;
  v_today date := public.my_sadhna_business_date();
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  SELECT p.devotee_id, COALESCE(d.preacher_circle_id, p.preacher_id)
    INTO v_devotee_id, v_preacher_id
  FROM public.profiles p
  LEFT JOIN public.devotees d ON d.id = p.devotee_id
  WHERE p.id = auth.uid();

  IF v_devotee_id IS NULL THEN
    RAISE EXCEPTION 'Profile not found.' USING ERRCODE = '42501';
  END IF;

  v_is_admin := public.my_sadhna_is_admin();

  SELECT EXISTS (
    SELECT 1
    FROM public.devotee_role_assignments a
    JOIN public.app_roles r
      ON r.role_code = a.role_code
     AND r.is_active = true
    WHERE a.devotee_id = v_devotee_id
      AND a.role_code = 'sub_preacher'
      AND a.is_active = true
      AND a.starts_on <= v_today
      AND (a.ends_on IS NULL OR a.ends_on >= v_today)
  ) INTO v_is_active_preacher;

  SELECT EXISTS (
    SELECT 1
    FROM public.devotee_role_assignments a
    JOIN public.app_roles r
      ON r.role_code = a.role_code
     AND r.is_active = true
    WHERE a.devotee_id = v_devotee_id
      AND a.role_code = 'devotee'
      AND a.is_active = true
      AND a.starts_on <= v_today
      AND (a.ends_on IS NULL OR a.ends_on >= v_today)
  ) INTO v_is_active_devotee;

  RETURN QUERY
  SELECT feed.id, feed.title, feed.body, feed.sender_name, feed.created_at
  FROM (
    SELECT nb.id,
           nb.title::text,
           nb.body::text,
           coalesce(sender.full_name::text, 'My Sadhna')::text AS sender_name,
           nb.created_at
    FROM public.notification_broadcasts nb
    LEFT JOIN public.profiles sender ON sender.id = nb.sender_id
    WHERE nb.sender_id = auth.uid()
      OR v_is_admin
      OR nb.target_group = 'all'
      OR (nb.target_group = 'all_preachers' AND v_is_active_preacher)
      OR (nb.target_group = 'all_counsellees' AND v_is_active_devotee)
      OR (
        nb.target_group IN ('specific_preacher_counsellees', 'my_counsellees')
        AND v_is_active_devotee
        AND v_preacher_id = nb.target_preacher_id
      )

    UNION ALL

    SELECT a.id,
           a.title::text,
           a.message::text,
           coalesce(d.full_name, 'Area coordinator')::text,
           a.created_at
    FROM public.my_sadhna_area_announcements a
    LEFT JOIN public.devotees d ON d.id = a.created_by_devotee_id
    WHERE a.is_active = true
      AND (a.valid_until IS NULL OR a.valid_until >= v_today)
      AND public.my_sadhna_user_matches_area_announcement(
        a.target_geography_unit_id, a.target_role_assignment_id
      )

    UNION ALL

    SELECT e.id,
           ('Local event: ' || e.title)::text,
           concat_ws(
             E'\n',
             nullif(e.description, ''),
             to_char(e.starts_at AT TIME ZONE 'Asia/Kolkata', 'Dy, DD Mon YYYY HH12:MI AM'),
             nullif(e.venue, ''),
             nullif(e.location_details, '')
           )::text,
           coalesce(d.full_name, 'Area coordinator')::text,
           e.created_at
    FROM public.my_sadhna_area_events e
    LEFT JOIN public.devotees d ON d.id = e.created_by_devotee_id
    WHERE e.is_cancelled = false
      AND e.starts_at >= now() - interval '7 days'
      AND e.starts_at <= now() + interval '90 days'
      AND public.my_sadhna_user_matches_geography(e.target_geography_unit_id)
  ) AS feed
  ORDER BY feed.created_at DESC
  LIMIT 50;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_list_commentable_devotees()
RETURNS TABLE(devotee_id uuid, devotee_code text, full_name text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  IF NOT public.my_sadhna_is_super_admin()
     AND NOT public.my_sadhna_has_permission('comments.create') THEN
    RAISE EXCEPTION 'Private comment permission is required.' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
  SELECT d.id, d.devotee_code, d.full_name
  FROM public.devotees d
  WHERE d.is_active = true
    AND d.id IS DISTINCT FROM public.my_sadhna_current_devotee_id()
    AND (public.my_sadhna_is_super_admin() OR public.my_sadhna_can_manage_devotee(d.id))
  ORDER BY d.full_name
  LIMIT 2000;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_user_notification_feed() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_list_commentable_devotees() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_user_notification_feed() TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_list_commentable_devotees() TO authenticated;

-- -----------------------------------------------------------------------------
-- 8. Counselee-creation authorization & reporting-parent RPC for
--    create-counselee Edge Function (Batch 2).
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.my_sadhna_can_create_counselee(
  p_target_circle_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_today date := public.my_sadhna_business_date();
  v_current_devotee_id uuid;
  v_is_super_admin boolean := false;
  v_is_active_admin boolean := false;
  v_has_manage_permission boolean := false;
  v_resolved_circle_id uuid := p_target_circle_id;
  v_reporting_parent_id uuid := NULL;
  v_circle_active boolean := false;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN jsonb_build_object(
      'allowed', false,
      'reason', 'Authentication required.'
    );
  END IF;

  v_current_devotee_id := public.my_sadhna_current_devotee_id();
  v_is_super_admin := public.my_sadhna_is_super_admin();
  v_is_active_admin := public.my_sadhna_is_admin();
  v_has_manage_permission := v_is_super_admin OR public.my_sadhna_has_permission('devotees.manage');

  IF NOT v_has_manage_permission THEN
    RETURN jsonb_build_object(
      'allowed', false,
      'is_super_admin', false,
      'is_admin', false,
      'can_reassign_circle', false,
      'reason', 'Only authorized staff with devotee-management permission can add counselees.'
    );
  END IF;

  IF v_is_super_admin OR v_is_active_admin THEN
    IF v_resolved_circle_id IS NOT NULL THEN
      SELECT EXISTS (
        SELECT 1 FROM public.preachers pr
        WHERE pr.id = v_resolved_circle_id AND pr.is_active = true
      ) INTO v_circle_active;

      IF NOT v_circle_active THEN
        RETURN jsonb_build_object(
          'allowed', false,
          'is_super_admin', v_is_super_admin,
          'is_admin', v_is_active_admin,
          'can_reassign_circle', true,
          'reason', 'The selected preacher circle is not active.'
        );
      END IF;

      SELECT a.id INTO v_reporting_parent_id
      FROM public.devotee_role_assignments a
      JOIN public.app_roles r
        ON r.role_code = a.role_code
       AND r.is_active = true
       AND r.role_kind = 'hierarchical'
      JOIN public.app_role_permissions rp1
        ON rp1.role_code = a.role_code
       AND rp1.permission_code = 'devotees.manage'
      JOIN public.app_role_permissions rp2
        ON rp2.role_code = a.role_code
       AND rp2.permission_code = 'sadhana.record_assisted'
      WHERE a.is_active = true
        AND a.starts_on <= v_today
        AND (a.ends_on IS NULL OR a.ends_on >= v_today)
        AND a.preacher_circle_id = v_resolved_circle_id
      ORDER BY r.hierarchy_level ASC, a.created_at DESC
      LIMIT 1;
    END IF;

    RETURN jsonb_build_object(
      'allowed', true,
      'is_super_admin', v_is_super_admin,
      'is_admin', v_is_active_admin,
      'can_reassign_circle', true,
      'authorized_circle_id', v_resolved_circle_id,
      'reporting_parent_assignment_id', v_reporting_parent_id
    );
  END IF;

  -- Non-admin staff: must hold an active, enabled role assignment with
  -- devotees.manage covering the target circle (directly, via nested circle,
  -- or via geography-mapped circle coverage).
  IF v_current_devotee_id IS NULL THEN
    RETURN jsonb_build_object(
      'allowed', false,
      'is_super_admin', false,
      'is_admin', false,
      'can_reassign_circle', false,
      'reason', 'Caller devotee identity is missing.'
    );
  END IF;

  IF v_resolved_circle_id IS NULL THEN
    SELECT a.preacher_circle_id INTO v_resolved_circle_id
    FROM public.devotee_role_assignments a
    JOIN public.app_roles r
      ON r.role_code = a.role_code
     AND r.is_active = true
    JOIN public.app_role_permissions rp
      ON rp.role_code = a.role_code
     AND rp.permission_code = 'devotees.manage'
    JOIN public.preachers pr
      ON pr.id = a.preacher_circle_id
     AND pr.is_active = true
    WHERE a.devotee_id = v_current_devotee_id
      AND a.is_active = true
      AND a.starts_on <= v_today
      AND (a.ends_on IS NULL OR a.ends_on >= v_today)
      AND a.preacher_circle_id IS NOT NULL
    ORDER BY r.hierarchy_level ASC, a.starts_on DESC, a.created_at DESC
    LIMIT 1;

    IF v_resolved_circle_id IS NULL THEN
      RETURN jsonb_build_object(
        'allowed', false,
        'is_super_admin', false,
        'is_admin', false,
        'can_reassign_circle', false,
        'reason', 'Your active role is not linked to an active circle. Choose a circle or ask Super Admin to assign your circle.'
      );
    END IF;
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.preachers pr
    WHERE pr.id = v_resolved_circle_id AND pr.is_active = true
  ) INTO v_circle_active;

  IF NOT v_circle_active THEN
    RETURN jsonb_build_object(
      'allowed', false,
      'is_super_admin', false,
      'is_admin', false,
      'can_reassign_circle', false,
      'reason', 'The selected preacher circle is not active.'
    );
  END IF;

  IF NOT EXISTS (
    WITH RECURSIVE caller_branch(id, role_code, geography_unit_id, preacher_circle_id) AS (
      SELECT a.id, a.role_code, a.geography_unit_id, a.preacher_circle_id
      FROM public.devotee_role_assignments a
      JOIN public.app_roles r
        ON r.role_code = a.role_code
       AND r.is_active = true
      JOIN public.app_role_permissions rp
        ON rp.role_code = a.role_code
       AND rp.permission_code = 'devotees.manage'
      WHERE a.devotee_id = v_current_devotee_id
        AND a.is_active = true
        AND a.starts_on <= v_today
        AND (a.ends_on IS NULL OR a.ends_on >= v_today)
      UNION ALL
      SELECT child.id, child.role_code, child.geography_unit_id, child.preacher_circle_id
      FROM public.devotee_role_assignments child
      JOIN caller_branch parent
        ON child.supervisor_assignment_id = parent.id
      JOIN public.app_roles child_role
        ON child_role.role_code = child.role_code
       AND child_role.is_active = true
      WHERE child.is_active = true
        AND child.starts_on <= v_today
        AND (child.ends_on IS NULL OR child.ends_on >= v_today)
    )
    SELECT 1
    FROM caller_branch cb
    WHERE (
      cb.preacher_circle_id IS NOT NULL
      AND (
        cb.preacher_circle_id = v_resolved_circle_id
        OR public.my_sadhna_circle_is_within(v_resolved_circle_id, cb.preacher_circle_id)
      )
    )
    OR (
      cb.geography_unit_id IS NOT NULL
      AND EXISTS (
        SELECT 1
        FROM public.preacher_circle_geography pcg
        WHERE pcg.preacher_circle_id = v_resolved_circle_id
          AND pcg.is_active = true
      )
      AND NOT EXISTS (
        SELECT 1
        FROM public.preacher_circle_geography pcg
        WHERE pcg.preacher_circle_id = v_resolved_circle_id
          AND pcg.is_active = true
          AND NOT public.my_sadhna_geo_is_within(pcg.geography_unit_id, cb.geography_unit_id)
      )
    )
  ) THEN
    RETURN jsonb_build_object(
      'allowed', false,
      'is_super_admin', false,
      'is_admin', false,
      'can_reassign_circle', false,
      'reason', 'The requested preacher circle is outside your active role scope.'
    );
  END IF;

  -- Resolve the most local active hierarchical assignment in the caller's branch
  -- that covers this circle and has devotee + Sadhana permissions.
  WITH RECURSIVE caller_branch(id, role_code, geography_unit_id, preacher_circle_id) AS (
    SELECT a.id, a.role_code, a.geography_unit_id, a.preacher_circle_id
    FROM public.devotee_role_assignments a
    JOIN public.app_roles r
      ON r.role_code = a.role_code
     AND r.is_active = true
    JOIN public.app_role_permissions rp
      ON rp.role_code = a.role_code
     AND rp.permission_code = 'devotees.manage'
    WHERE a.devotee_id = v_current_devotee_id
      AND a.is_active = true
      AND a.starts_on <= v_today
      AND (a.ends_on IS NULL OR a.ends_on >= v_today)
    UNION ALL
    SELECT child.id, child.role_code, child.geography_unit_id, child.preacher_circle_id
    FROM public.devotee_role_assignments child
    JOIN caller_branch parent
      ON child.supervisor_assignment_id = parent.id
    JOIN public.app_roles child_role
      ON child_role.role_code = child.role_code
     AND child_role.is_active = true
    WHERE child.is_active = true
      AND child.starts_on <= v_today
      AND (child.ends_on IS NULL OR child.ends_on >= v_today)
  )
  SELECT cb.id INTO v_reporting_parent_id
  FROM caller_branch cb
  JOIN public.app_roles r
    ON r.role_code = cb.role_code
   AND r.is_active = true
   AND r.role_kind = 'hierarchical'
  JOIN public.app_role_permissions rp1
    ON rp1.role_code = cb.role_code
   AND rp1.permission_code = 'devotees.manage'
  JOIN public.app_role_permissions rp2
    ON rp2.role_code = cb.role_code
   AND rp2.permission_code = 'sadhana.record_assisted'
  WHERE cb.preacher_circle_id = v_resolved_circle_id
  ORDER BY r.hierarchy_level ASC, cb.id DESC
  LIMIT 1;

  RETURN jsonb_build_object(
    'allowed', true,
    'is_super_admin', false,
    'is_admin', false,
    'can_reassign_circle', false,
    'authorized_circle_id', v_resolved_circle_id,
    'reporting_parent_assignment_id', v_reporting_parent_id
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_can_create_counselee(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_create_counselee(uuid) TO authenticated;

COMMIT;

NOTIFY pgrst, 'reload schema';
