-- Require the selected supervisor assignment to carry delegation permission.
-- Preserve Super Admin bypass, hierarchy checks, and geographic/circle scope.

BEGIN;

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

  -- Staff assignments must be directly beneath the creating user's
  -- own active assignment, and that exact assignment must permit delegation.
  SELECT r.hierarchy_level, a.geography_unit_id, a.preacher_circle_id
    INTO v_parent_level, v_parent_geo, v_parent_circle
  FROM public.devotee_role_assignments a
  JOIN public.app_roles r
    ON r.role_code = a.role_code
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

COMMIT;
