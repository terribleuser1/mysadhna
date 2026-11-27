-- MY SADHNA — PHASE B2 / BUILD 47
-- Login-free devotee creation/editing, area-scoped bulk Sadhana entry, sticky field locks
-- (client-side), and fixed wake-up / bedtime Sukriti scoring.
-- Run AFTER SQL 14 and SQL 15, as ONE complete query.

BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.devotees') IS NULL
     OR to_regclass('public.devotee_role_assignments') IS NULL
     OR to_regclass('public.geographic_units') IS NULL
     OR to_regclass('public.sadhana_entries') IS NULL
     OR to_regclass('public.devotee_saved_sadhana_items') IS NULL
     OR to_regclass('public.devotee_sadhana_entry_items') IS NULL
     OR to_regprocedure('public.my_sadhna_current_devotee_id()') IS NULL
     OR to_regprocedure('public.my_sadhna_has_permission(text)') IS NULL
     OR to_regprocedure('public.my_sadhna_has_geography_scope(uuid,text)') IS NULL
     OR to_regprocedure('public.my_sadhna_can_record_sadhana(uuid)') IS NULL
     OR to_regprocedure('public.my_sadhna_is_super_admin()') IS NULL THEN
    RAISE EXCEPTION 'Build 47 preflight failed. Confirm that SQL 14 and SQL 15 completed first.';
  END IF;
END;
$preflight$;

-- -----------------------------------------------------------------------------
-- 1. Permission-filtered geography selector. Staff cannot browse unrelated areas.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.my_sadhna_list_manageable_geography()
RETURNS TABLE (
  id uuid,
  parent_id uuid,
  unit_type text,
  name text,
  lgd_code text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in required.' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
  SELECT gu.id, gu.parent_id, gu.unit_type, gu.name, gu.lgd_code
  FROM public.geographic_units gu
  WHERE gu.is_active = true
    AND (
      public.my_sadhna_is_super_admin()
      OR public.my_sadhna_has_geography_scope(gu.id, 'devotees.manage')
    )
  ORDER BY gu.unit_type, gu.name;
END;
$function$;
REVOKE ALL ON FUNCTION public.my_sadhna_list_manageable_geography() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_list_manageable_geography() TO authenticated;

-- Return only devotee fields that are appropriate for the caller's authorized scope.
-- The boolean has_login does not expose the linked Auth user ID or email.
CREATE OR REPLACE FUNCTION public.my_sadhna_list_manageable_devotees()
RETURNS TABLE (
  id uuid,
  devotee_code text,
  full_name text,
  geography_unit_id uuid,
  city text,
  state text,
  gender text,
  date_of_birth date,
  profession text,
  education text,
  is_active boolean,
  has_login boolean
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in required.' USING ERRCODE = '42501';
  END IF;
  IF NOT public.my_sadhna_is_super_admin()
     AND NOT public.my_sadhna_has_permission('devotees.view') THEN
    RAISE EXCEPTION 'You do not have permission to view devotee records.' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
  SELECT d.id, d.devotee_code, d.full_name, d.geography_unit_id, d.city, d.state,
         d.gender, d.date_of_birth, d.profession, d.education, d.is_active,
         (d.account_user_id IS NOT NULL) AS has_login
  FROM public.devotees d
  WHERE d.is_active = true
    AND (public.my_sadhna_is_super_admin() OR public.my_sadhna_can_view_devotee(d.id))
  ORDER BY d.full_name
  LIMIT 3000;
END;
$function$;
REVOKE ALL ON FUNCTION public.my_sadhna_list_manageable_devotees() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_list_manageable_devotees() TO authenticated;

-- Find the most local active superior role in the current user's reporting branch
-- that covers the selected unit and has both devotee-management and Sadhana rights.
CREATE OR REPLACE FUNCTION public.my_sadhna_resolve_reporting_parent(p_geography_unit_id uuid)
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_current_devotee uuid;
  v_parent_assignment uuid;
BEGIN
  IF auth.uid() IS NULL OR p_geography_unit_id IS NULL THEN RETURN NULL; END IF;
  IF NOT public.my_sadhna_is_super_admin()
     AND NOT public.my_sadhna_has_geography_scope(p_geography_unit_id, 'devotees.manage') THEN
    RETURN NULL;
  END IF;
  v_current_devotee := public.my_sadhna_current_devotee_id();

  WITH RECURSIVE branch AS (
    SELECT a.id, a.geography_unit_id, a.preacher_circle_id
    FROM public.devotee_role_assignments a
    JOIN public.app_role_permissions rp
      ON rp.role_code = a.role_code AND rp.permission_code = 'devotees.manage'
    WHERE (public.my_sadhna_is_super_admin() OR a.devotee_id = v_current_devotee)
      AND a.is_active = true
      AND a.starts_on <= current_date
      AND (a.ends_on IS NULL OR a.ends_on >= current_date)
      AND (a.geography_unit_id IS NOT NULL OR a.preacher_circle_id IS NOT NULL)
    UNION ALL
    SELECT child.id, child.geography_unit_id, child.preacher_circle_id
    FROM public.devotee_role_assignments child
    JOIN branch parent ON child.supervisor_assignment_id = parent.id
    WHERE child.is_active = true
      AND child.starts_on <= current_date
      AND (child.ends_on IS NULL OR child.ends_on >= current_date)
  )
  SELECT a.id INTO v_parent_assignment
  FROM branch b
  JOIN public.devotee_role_assignments a ON a.id = b.id
  JOIN public.app_roles r ON r.role_code = a.role_code AND r.role_kind = 'hierarchical'
  WHERE EXISTS (
    SELECT 1 FROM public.app_role_permissions rp
    WHERE rp.role_code = a.role_code AND rp.permission_code = 'devotees.manage'
  )
    AND EXISTS (
      SELECT 1 FROM public.app_role_permissions rp
      WHERE rp.role_code = a.role_code AND rp.permission_code = 'sadhana.record_assisted'
    )
    AND (b.geography_unit_id IS NULL OR public.my_sadhna_geo_is_within(p_geography_unit_id, b.geography_unit_id))
    AND (b.preacher_circle_id IS NULL OR public.my_sadhna_circle_covers_geography(b.preacher_circle_id, p_geography_unit_id))
  ORDER BY r.hierarchy_level ASC, a.created_at DESC
  LIMIT 1;

  RETURN v_parent_assignment;
END;
$function$;
REVOKE ALL ON FUNCTION public.my_sadhna_resolve_reporting_parent(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_resolve_reporting_parent(uuid) TO authenticated;

-- Permit a base devotee row to sit below the closest subordinate role in the
-- caller's own active reporting branch. Non-base staff-role assignments remain
-- attachable only directly beneath the caller's own assignment.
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
SET search_path = public, pg_temp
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
  IF NOT public.my_sadhna_has_permission('roles.assign_subordinates') THEN RETURN false; END IF;
  IF p_supervisor_assignment_id IS NULL THEN RETURN false; END IF;

  SELECT hierarchy_level, role_kind INTO v_child_level, v_child_kind
  FROM public.app_roles
  WHERE role_code = p_role_code AND is_active = true;
  IF v_child_level IS NULL THEN RETURN false; END IF;

  IF v_child_kind = 'base' THEN
    RETURN EXISTS (
      WITH RECURSIVE reporting_branch(id) AS (
        SELECT a.id
        FROM public.devotee_role_assignments a
        JOIN public.app_roles root_role ON root_role.role_code = a.role_code
        JOIN public.app_role_permissions root_permission
          ON root_permission.role_code = a.role_code
         AND root_permission.permission_code = 'roles.assign_subordinates'
        WHERE a.devotee_id = public.my_sadhna_current_devotee_id()
          AND root_role.role_kind = 'hierarchical'
          AND a.is_active = true
          AND a.starts_on <= current_date
          AND (a.ends_on IS NULL OR a.ends_on >= current_date)
        UNION
        SELECT child.id
        FROM public.devotee_role_assignments child
        JOIN reporting_branch parent ON child.supervisor_assignment_id = parent.id
        WHERE child.is_active = true
          AND child.starts_on <= current_date
          AND (child.ends_on IS NULL OR child.ends_on >= current_date)
      )
      SELECT 1
      FROM reporting_branch branch
      JOIN public.devotee_role_assignments parent_assignment ON parent_assignment.id = branch.id
      JOIN public.app_roles parent_role ON parent_role.role_code = parent_assignment.role_code
      WHERE parent_assignment.id = p_supervisor_assignment_id
        AND parent_role.role_kind = 'hierarchical'
        AND parent_role.hierarchy_level > v_child_level
        AND EXISTS (
          SELECT 1 FROM public.app_role_permissions rp
          WHERE rp.role_code = parent_assignment.role_code
            AND rp.permission_code = 'devotees.manage'
        )
        AND EXISTS (
          SELECT 1 FROM public.app_role_permissions rp
          WHERE rp.role_code = parent_assignment.role_code
            AND rp.permission_code = 'sadhana.record_assisted'
        )
    );
  END IF;

  -- Staff assignments are always placed directly beneath the person creating them.
  SELECT r.hierarchy_level, a.geography_unit_id, a.preacher_circle_id
    INTO v_parent_level, v_parent_geo, v_parent_circle
  FROM public.devotee_role_assignments a
  JOIN public.app_roles r ON r.role_code = a.role_code
  WHERE a.id = p_supervisor_assignment_id
    AND a.devotee_id = public.my_sadhna_current_devotee_id()
    AND r.role_kind = 'hierarchical'
    AND a.is_active = true
    AND a.starts_on <= current_date
    AND (a.ends_on IS NULL OR a.ends_on >= current_date);
  IF NOT FOUND OR v_child_level >= v_parent_level THEN RETURN false; END IF;

  IF p_geography_unit_id IS NULL AND p_preacher_circle_id IS NULL THEN
    RETURN false;
  END IF;
  IF p_geography_unit_id IS NOT NULL THEN
    IF v_parent_geo IS NOT NULL
       AND NOT public.my_sadhna_geo_is_within(p_geography_unit_id, v_parent_geo) THEN
      RETURN false;
    END IF;
    IF v_parent_circle IS NOT NULL
       AND NOT public.my_sadhna_circle_covers_geography(v_parent_circle, p_geography_unit_id) THEN
      RETURN false;
    END IF;
  END IF;
  IF p_preacher_circle_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.preacher_circle_geography pcg
      WHERE pcg.preacher_circle_id = p_preacher_circle_id AND pcg.is_active = true
    ) THEN RETURN false; END IF;
    IF v_parent_geo IS NOT NULL AND EXISTS (
      SELECT 1 FROM public.preacher_circle_geography child_scope
      WHERE child_scope.preacher_circle_id = p_preacher_circle_id
        AND child_scope.is_active = true
        AND NOT public.my_sadhna_geo_is_within(child_scope.geography_unit_id, v_parent_geo)
    ) THEN RETURN false; END IF;
    IF v_parent_circle IS NOT NULL
       AND NOT public.my_sadhna_circle_is_within(p_preacher_circle_id, v_parent_circle) THEN
      RETURN false;
    END IF;
  END IF;
  RETURN true;
END;
$function$;
REVOKE ALL ON FUNCTION public.my_sadhna_can_assign_role(text,uuid,uuid,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_assign_role(text,uuid,uuid,uuid) TO authenticated;

-- Keep the database trigger's hierarchy/cycle protections and additionally
-- confirm that a base devotee is linked beneath a role that covers that devotee's
-- actual area. This prevents a direct API update from attaching the devotee to
-- a sibling area managed by a different subordinate.
CREATE OR REPLACE FUNCTION public.my_sadhna_validate_role_assignment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_parent_level integer;
  v_child_level integer;
  v_role_kind text;
  v_parent_kind text;
  v_target_geo uuid;
  v_target_circle uuid;
  v_parent_geo uuid;
  v_parent_circle uuid;
BEGIN
  SELECT role_kind INTO v_role_kind
  FROM public.app_roles WHERE role_code = NEW.role_code AND is_active = true;
  IF v_role_kind IS NULL THEN
    RAISE EXCEPTION 'The selected role is not active.' USING ERRCODE = '23514';
  END IF;
  IF NEW.geography_unit_id IS NULL AND NEW.preacher_circle_id IS NULL
     AND v_role_kind NOT IN ('special', 'base') THEN
    RAISE EXCEPTION 'A hierarchical role must have an area or preacher circle.' USING ERRCODE = '23514';
  END IF;
  IF v_role_kind = 'special' AND NEW.supervisor_assignment_id IS NOT NULL THEN
    RAISE EXCEPTION 'Special-purpose permissions do not belong to the preaching hierarchy.' USING ERRCODE = '23514';
  END IF;
  IF NEW.geography_unit_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.geographic_units gu WHERE gu.id = NEW.geography_unit_id AND gu.is_active = true
  ) THEN
    RAISE EXCEPTION 'Role assignments must use an active geographic unit.' USING ERRCODE = '23503';
  END IF;
  IF NEW.preacher_circle_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.preachers pr WHERE pr.id = NEW.preacher_circle_id AND pr.is_active = true
  ) THEN
    RAISE EXCEPTION 'Role assignments must use an active preacher circle.' USING ERRCODE = '23503';
  END IF;

  IF TG_OP = 'UPDATE' AND auth.uid() IS NOT NULL AND NOT public.my_sadhna_is_super_admin() THEN
    IF NEW.devotee_id IS DISTINCT FROM OLD.devotee_id
       OR NEW.role_code IS DISTINCT FROM OLD.role_code
       OR NEW.geography_unit_id IS DISTINCT FROM OLD.geography_unit_id
       OR NEW.preacher_circle_id IS DISTINCT FROM OLD.preacher_circle_id
       OR NEW.starts_on IS DISTINCT FROM OLD.starts_on
       OR NEW.assigned_by_user_id IS DISTINCT FROM OLD.assigned_by_user_id
       OR (NOT OLD.is_active AND NEW.is_active)
       OR (OLD.ends_on IS NOT NULL AND (NEW.ends_on IS NULL OR NEW.ends_on > OLD.ends_on)) THEN
      RAISE EXCEPTION 'Only Super Admin can change role identity, scope, start date or reactivate assignments.' USING ERRCODE = '42501';
    END IF;

    IF NEW.supervisor_assignment_id IS DISTINCT FROM OLD.supervisor_assignment_id THEN
      IF NEW.role_code <> 'devotee'
         OR NEW.supervisor_assignment_id IS NULL
         OR NOT public.my_sadhna_can_assign_role(
           NEW.role_code, NEW.geography_unit_id, NEW.preacher_circle_id,
           NEW.supervisor_assignment_id
         ) THEN
        RAISE EXCEPTION 'Only an authorized superior in the devotee reporting branch can change this link.' USING ERRCODE = '42501';
      END IF;
      SELECT geography_unit_id, preacher_circle_id
        INTO v_target_geo, v_target_circle
      FROM public.devotees WHERE id = NEW.devotee_id AND is_active = true;
      SELECT geography_unit_id, preacher_circle_id
        INTO v_parent_geo, v_parent_circle
      FROM public.devotee_role_assignments
      WHERE id = NEW.supervisor_assignment_id AND is_active = true;
      IF v_target_geo IS NULL
         OR (v_parent_geo IS NOT NULL AND NOT public.my_sadhna_geo_is_within(v_target_geo, v_parent_geo))
         OR (v_parent_circle IS NOT NULL
             AND NOT (v_target_circle = v_parent_circle
                      OR public.my_sadhna_circle_covers_geography(v_parent_circle, v_target_geo))) THEN
        RAISE EXCEPTION 'The selected reporting superior does not cover the devotee area.' USING ERRCODE = '42501';
      END IF;
    END IF;
  END IF;

  IF NEW.supervisor_assignment_id IS NOT NULL THEN
    IF NEW.supervisor_assignment_id = NEW.id THEN
      RAISE EXCEPTION 'A role assignment cannot supervise itself.' USING ERRCODE = '23514';
    END IF;
    IF EXISTS (
      WITH RECURSIVE ancestors(id, supervisor_assignment_id) AS (
        SELECT a.id, a.supervisor_assignment_id
        FROM public.devotee_role_assignments a WHERE a.id = NEW.supervisor_assignment_id
        UNION ALL
        SELECT parent.id, parent.supervisor_assignment_id
        FROM public.devotee_role_assignments parent
        JOIN ancestors child ON parent.id = child.supervisor_assignment_id
      ) SELECT 1 FROM ancestors WHERE id = NEW.id
    ) THEN
      RAISE EXCEPTION 'This assignment would create a reporting hierarchy cycle.' USING ERRCODE = '23514';
    END IF;
    SELECT r.hierarchy_level, r.role_kind INTO v_parent_level, v_parent_kind
    FROM public.devotee_role_assignments a
    JOIN public.app_roles r ON r.role_code = a.role_code
    WHERE a.id = NEW.supervisor_assignment_id;
    SELECT hierarchy_level INTO v_child_level
    FROM public.app_roles WHERE role_code = NEW.role_code;
    IF v_parent_kind IS DISTINCT FROM 'hierarchical'
       OR v_parent_level IS NULL OR v_child_level IS NULL OR v_parent_level <= v_child_level THEN
      RAISE EXCEPTION 'A role may only be assigned beneath a more senior hierarchical role.' USING ERRCODE = '23514';
    END IF;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END;
$function$;

-- -----------------------------------------------------------------------------
-- 2. Create a devotee without an Auth account. The record is permanently identified
--    and attached to the nearest active superior assignment covering the selected area.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.my_sadhna_create_manual_devotee(
  p_full_name text,
  p_geography_unit_id uuid,
  p_phone_number text DEFAULT NULL,
  p_gender text DEFAULT NULL,
  p_date_of_birth date DEFAULT NULL,
  p_profession text DEFAULT NULL,
  p_education text DEFAULT NULL,
  p_address text DEFAULT NULL,
  p_city text DEFAULT NULL,
  p_state text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_devotee_id uuid;
  v_devotee_code text;
  v_parent_assignment uuid;
  v_area_name text;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.' USING ERRCODE = '42501'; END IF;
  IF length(btrim(coalesce(p_full_name,''))) < 2 THEN
    RAISE EXCEPTION 'Enter the devotee full name.' USING ERRCODE = '23514';
  END IF;
  IF p_geography_unit_id IS NULL THEN
    RAISE EXCEPTION 'Select the devotee area.' USING ERRCODE = '23514';
  END IF;
  IF NOT public.my_sadhna_is_super_admin() THEN
    IF NOT public.my_sadhna_has_permission('devotees.manage')
       OR NOT public.my_sadhna_has_geography_scope(p_geography_unit_id, 'devotees.manage') THEN
      RAISE EXCEPTION 'You cannot create devotees outside your assigned areas.' USING ERRCODE = '42501';
    END IF;
  END IF;
  SELECT name INTO v_area_name
  FROM public.geographic_units
  WHERE id = p_geography_unit_id AND is_active = true;
  IF NOT FOUND THEN RAISE EXCEPTION 'The selected area is no longer active.' USING ERRCODE = '23503'; END IF;

  v_parent_assignment := public.my_sadhna_resolve_reporting_parent(p_geography_unit_id);
  IF NOT public.my_sadhna_is_super_admin() AND v_parent_assignment IS NULL THEN
    RAISE EXCEPTION 'No active superior assignment covers this area yet. Ask Super Admin to complete the area assignment.' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.devotees (
    full_name, phone_number, gender, date_of_birth, profession, education,
    address, city, state, geography_unit_id, account_user_id, created_by_user_id
  ) VALUES (
    btrim(p_full_name), nullif(btrim(coalesce(p_phone_number,'')),''),
    nullif(btrim(coalesce(p_gender,'')),''), p_date_of_birth,
    nullif(btrim(coalesce(p_profession,'')),''), nullif(btrim(coalesce(p_education,'')),''),
    nullif(btrim(coalesce(p_address,'')),''),
    coalesce(nullif(btrim(coalesce(p_city,'')),''), v_area_name),
    nullif(btrim(coalesce(p_state,'')),''), p_geography_unit_id, NULL, auth.uid()
  ) RETURNING id, devotee_code INTO v_devotee_id, v_devotee_code;

  -- The devotees AFTER INSERT trigger already creates the one base 'devotee'
  -- assignment. Attach that row to this area's nearest authorized superior;
  -- do not INSERT a duplicate (the active-assignment unique index prevents it).
  IF v_parent_assignment IS NOT NULL THEN
    UPDATE public.devotee_role_assignments
       SET supervisor_assignment_id = v_parent_assignment, updated_at = now()
     WHERE id = (
       SELECT a.id FROM public.devotee_role_assignments a
       WHERE a.devotee_id = v_devotee_id AND a.role_code = 'devotee' AND a.is_active = true
       ORDER BY a.created_at LIMIT 1
     );
    IF NOT FOUND THEN
      RAISE EXCEPTION 'The base devotee assignment could not be linked to its reporting superior.' USING ERRCODE = '23514';
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'devotee_id', v_devotee_id,
    'devotee_code', v_devotee_code,
    'full_name', btrim(p_full_name),
    'area_name', v_area_name,
    'login_linked', false,
    'reporting_assignment_id', v_parent_assignment
  );
END;
$function$;
REVOKE ALL ON FUNCTION public.my_sadhna_create_manual_devotee(text,uuid,text,text,date,text,text,text,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_create_manual_devotee(text,uuid,text,text,date,text,text,text,text,text) TO authenticated;

-- Edit all regular devotee details and move them only to an area the editor manages.
-- Email, Auth ID, role, approval, and permanent devotee code are never editable here.
CREATE OR REPLACE FUNCTION public.my_sadhna_update_manual_devotee(
  p_devotee_id uuid,
  p_full_name text,
  p_geography_unit_id uuid,
  p_phone_number text DEFAULT NULL,
  p_gender text DEFAULT NULL,
  p_date_of_birth date DEFAULT NULL,
  p_profession text DEFAULT NULL,
  p_education text DEFAULT NULL,
  p_address text DEFAULT NULL,
  p_city text DEFAULT NULL,
  p_state text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_parent_assignment uuid;
  v_area_name text;
  v_base_assignment uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.' USING ERRCODE = '42501'; END IF;
  IF length(btrim(coalesce(p_full_name,''))) < 2 OR p_geography_unit_id IS NULL THEN
    RAISE EXCEPTION 'Full name and area are required.' USING ERRCODE = '23514';
  END IF;
  IF NOT public.my_sadhna_is_super_admin() THEN
    IF NOT public.my_sadhna_can_manage_devotee(p_devotee_id)
       OR NOT public.my_sadhna_has_geography_scope(p_geography_unit_id, 'devotees.manage') THEN
      RAISE EXCEPTION 'You can edit this devotee only within your assigned areas.' USING ERRCODE = '42501';
    END IF;
  END IF;
  SELECT name INTO v_area_name FROM public.geographic_units
  WHERE id=p_geography_unit_id AND is_active=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'The selected area is no longer active.'; END IF;

  v_parent_assignment := public.my_sadhna_resolve_reporting_parent(p_geography_unit_id);
  IF NOT public.my_sadhna_is_super_admin() AND v_parent_assignment IS NULL THEN
    RAISE EXCEPTION 'No active superior assignment covers the new area.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.devotees SET
    full_name=btrim(p_full_name),
    phone_number=CASE WHEN p_phone_number IS NULL THEN phone_number ELSE nullif(btrim(p_phone_number),'') END,
    gender=nullif(btrim(coalesce(p_gender,'')),''),
    date_of_birth=p_date_of_birth,
    profession=nullif(btrim(coalesce(p_profession,'')),''),
    education=nullif(btrim(coalesce(p_education,'')),''),
    address=CASE WHEN p_address IS NULL THEN address ELSE nullif(btrim(p_address),'') END,
    city=coalesce(nullif(btrim(coalesce(p_city,'')),''),v_area_name),
    state=nullif(btrim(coalesce(p_state,'')),''),
    geography_unit_id=p_geography_unit_id,
    updated_at=now()
  WHERE id=p_devotee_id AND is_active=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'Devotee not found or inactive.'; END IF;

  SELECT id INTO v_base_assignment
  FROM public.devotee_role_assignments
  WHERE devotee_id=p_devotee_id AND role_code='devotee' AND is_active=true
  ORDER BY created_at LIMIT 1;
  IF v_base_assignment IS NOT NULL THEN
    UPDATE public.devotee_role_assignments
    SET supervisor_assignment_id=v_parent_assignment, updated_at=now()
    WHERE id=v_base_assignment;
  END IF;

  RETURN jsonb_build_object('devotee_id',p_devotee_id,'area_name',v_area_name,'updated',true);
END;
$function$;
REVOKE ALL ON FUNCTION public.my_sadhna_update_manual_devotee(uuid,text,uuid,text,text,date,text,text,text,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_update_manual_devotee(uuid,text,uuid,text,text,date,text,text,text,text,text) TO authenticated;

-- -----------------------------------------------------------------------------
-- 3. Time-based fixed Sukriti rules.
--    Defaults preserve the existing 100-SP Japa ceiling (70 base + 30 early-wake
--    bonus for 16+ rounds) and add 25 SP for a recorded evening bedtime by 9:30 PM.
--    After-midnight times (00:00–11:59) do not count as early bedtime.
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.sadhana_time_scoring_rules (
  rule_code text PRIMARY KEY,
  display_name text NOT NULL,
  cutoff_time time NOT NULL,
  points numeric(12,2) NOT NULL DEFAULT 0 CHECK (points >= 0),
  minimum_rounds integer NOT NULL DEFAULT 0 CHECK (minimum_rounds >= 0),
  is_active boolean NOT NULL DEFAULT true,
  updated_by_user_id uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO public.sadhana_time_scoring_rules(rule_code,display_name,cutoff_time,points,minimum_rounds)
VALUES
  ('wake_up_before_cutoff','Early wake-up bonus','04:30:00',30.00,16),
  ('bed_time_before_cutoff','Early bedtime bonus','21:30:00',25.00,0)
ON CONFLICT(rule_code) DO NOTHING;

ALTER TABLE public.sadhana_entries
  ADD COLUMN IF NOT EXISTS wake_up_sp numeric(12,2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS bed_time_sp numeric(12,2) NOT NULL DEFAULT 0;

ALTER TABLE public.sadhana_time_scoring_rules ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS my_sadhna_time_scoring_rules_read ON public.sadhana_time_scoring_rules;
DROP POLICY IF EXISTS my_sadhna_time_scoring_rules_super_admin_manage ON public.sadhana_time_scoring_rules;
CREATE POLICY my_sadhna_time_scoring_rules_read
ON public.sadhana_time_scoring_rules FOR SELECT TO authenticated USING (true);
CREATE POLICY my_sadhna_time_scoring_rules_super_admin_manage
ON public.sadhana_time_scoring_rules FOR ALL TO authenticated
USING (public.my_sadhna_is_super_admin())
WITH CHECK (public.my_sadhna_is_super_admin());
GRANT SELECT, INSERT, UPDATE, DELETE ON public.sadhana_time_scoring_rules TO authenticated;

CREATE OR REPLACE FUNCTION public.calculate_sadhana_sp()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_japa_base numeric(12,2) := 0;
  v_wake_sp numeric(12,2) := 0;
  v_bed_sp numeric(12,2) := 0;
  v_reading_sp numeric(12,2) := 0;
  v_hearing_sp numeric(12,2) := 0;
  v_shloka_sp numeric(12,2) := 0;
  v_seva_sp numeric(12,2) := 0;
  v_seva_points numeric(12,2) := 25;
  v_seva_unit integer := 30;
  v_wake_cutoff time := '04:30:00';
  v_wake_points numeric(12,2) := 30;
  v_wake_rounds integer := 16;
  v_bed_cutoff time := '21:30:00';
  v_bed_points numeric(12,2) := 25;
BEGIN
  IF coalesce(NEW.is_streak_freeze, false) THEN
    v_japa_base := 50.00;
  ELSE
    v_japa_base := LEAST(coalesce(NEW.chanting_rounds, 0) * 4.375, 70.00);
  END IF;

  SELECT cutoff_time, points, minimum_rounds
    INTO v_wake_cutoff, v_wake_points, v_wake_rounds
  FROM public.sadhana_time_scoring_rules
  WHERE rule_code='wake_up_before_cutoff' AND is_active=true;
  IF FOUND
     AND NOT coalesce(NEW.is_streak_freeze,false)
     AND coalesce(NEW.wake_up_time_recorded,true)
     AND coalesce(NEW.chanting_rounds,0) >= coalesce(v_wake_rounds,16)
     AND NEW.wake_up_time <= coalesce(v_wake_cutoff,'04:30:00'::time) THEN
    v_wake_sp := coalesce(v_wake_points,30.00);
  END IF;

  SELECT cutoff_time, points
    INTO v_bed_cutoff, v_bed_points
  FROM public.sadhana_time_scoring_rules
  WHERE rule_code='bed_time_before_cutoff' AND is_active=true;
  IF FOUND
     AND coalesce(NEW.bed_time_recorded,true)
     AND NEW.bed_time >= '12:00:00'::time
     AND NEW.bed_time <= coalesce(v_bed_cutoff,'21:30:00'::time) THEN
    v_bed_sp := coalesce(v_bed_points,25.00);
  END IF;

  v_reading_sp := (coalesce(NEW.sp_book_reading_minutes,0) / 30.0) * 25.00;
  v_hearing_sp := ((coalesce(NEW.sp_lecture_hearing_minutes,0) + coalesce(NEW.other_hearing_minutes,0)) / 30.0) * 25.00;
  v_shloka_sp := coalesce(NEW.shlokas_memorized,0) * 50.00;

  SELECT points_per_unit, unit_minutes
    INTO v_seva_points, v_seva_unit
  FROM public.sadhana_scoring_rules
  WHERE rule_code='seva_duration' AND is_active=true;
  v_seva_points := coalesce(v_seva_points,25.00);
  v_seva_unit := greatest(coalesce(v_seva_unit,30),1);
  v_seva_sp := (coalesce(NEW.seva_minutes,0)::numeric / v_seva_unit) * v_seva_points;

  NEW.wake_up_sp := round(v_wake_sp,2);
  NEW.bed_time_sp := round(v_bed_sp,2);
  NEW.seva_sp := round(v_seva_sp,2);
  NEW.calculated_score := round(
    v_japa_base + v_wake_sp + v_bed_sp + v_reading_sp + v_hearing_sp + v_shloka_sp + v_seva_sp,
    2
  );
  NEW.last_modified_timestamp := timezone('utc'::text,now());
  RETURN NEW;
END;
$function$;

-- Update guard: the bulk RPC marks newly-created rows as bulk; ordinary staff
-- assisted entries remain 'assisted'. Self-entry date restrictions remain unchanged.
CREATE OR REPLACE FUNCTION public.my_sadhna_guard_sadhana_entry()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_account_user_id uuid;
  v_today date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
BEGIN
  IF auth.uid() IS NULL
     OR current_setting('request.jwt.claim.role', true) = 'service_role'
     OR current_setting('my_sadhna.account_link_sync', true) = 'on' THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.devotee_id IS DISTINCT FROM OLD.devotee_id
       OR NEW.entry_date IS DISTINCT FROM OLD.entry_date THEN
      RAISE EXCEPTION 'A Sadhana record cannot be moved to another devotee or date.' USING ERRCODE = '42501';
    END IF;
    NEW.entry_source := OLD.entry_source;
  END IF;

  SELECT account_user_id INTO v_account_user_id
  FROM public.devotees WHERE id = NEW.devotee_id;

  IF v_account_user_id = auth.uid() THEN
    IF NEW.entry_date < v_today - 1 OR NEW.entry_date > v_today THEN
      RAISE EXCEPTION 'Devotees can submit or edit only today and yesterday.' USING ERRCODE = '42501';
    END IF;
    IF TG_OP = 'INSERT' THEN NEW.entry_source := 'self'; END IF;
  ELSE
    IF NEW.entry_date > v_today THEN
      RAISE EXCEPTION 'Future Sadhana dates cannot be submitted.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.my_sadhna_is_super_admin()
       AND NOT public.my_sadhna_can_record_sadhana(NEW.devotee_id) THEN
      RAISE EXCEPTION 'You do not have permission to record Sadhana for this devotee.' USING ERRCODE = '42501';
    END IF;
    IF NEW.entry_date < v_today - 1
       AND NOT public.my_sadhna_is_super_admin()
       AND NOT public.my_sadhna_can_access_devotee(NEW.devotee_id,'sadhana.edit_history') THEN
      RAISE EXCEPTION 'Historical Sadhana requires the edit-history permission.' USING ERRCODE = '42501';
    END IF;
    IF TG_OP = 'INSERT' THEN
      NEW.entry_source := CASE
        WHEN current_setting('my_sadhna.bulk_mode',true)='on' THEN 'bulk'
        ELSE 'assisted'
      END;
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_save_daily_sadhana_items(
  p_sadhana_entry_id uuid,
  p_items jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_entry public.sadhana_entries%ROWTYPE;
  v_today date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
  v_row jsonb;
  v_type text;
  v_option_id uuid;
  v_label text;
  v_minutes integer;
  v_book_minutes integer;
  v_seva_minutes integer;
  v_seva_sp numeric(12,2);
  v_score numeric(12,2);
  v_old_items jsonb := '[]'::jsonb;
  v_old_label text;
  v_client_label text;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.' USING ERRCODE='42501'; END IF;
  SELECT * INTO v_entry FROM public.sadhana_entries WHERE id=p_sadhana_entry_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Sadhana entry not found.'; END IF;

  IF v_entry.devotee_id = public.my_sadhna_current_devotee_id() THEN
    IF NOT public.my_sadhna_has_permission('sadhana.submit_own') THEN
      RAISE EXCEPTION 'You do not have permission to submit your own Sadhana.' USING ERRCODE='42501';
    END IF;
    IF v_entry.entry_date < v_today - 1 OR v_entry.entry_date > v_today THEN
      RAISE EXCEPTION 'Your own Sadhana can be edited only for today and yesterday.' USING ERRCODE='42501';
    END IF;
  ELSE
    IF NOT public.my_sadhna_is_super_admin()
       AND NOT public.my_sadhna_can_record_sadhana(v_entry.devotee_id) THEN
      RAISE EXCEPTION 'You cannot record Sadhana for this devotee.' USING ERRCODE='42501';
    END IF;
    IF v_entry.entry_date > v_today THEN
      RAISE EXCEPTION 'Future Sadhana is not allowed.' USING ERRCODE='42501';
    END IF;
    IF v_entry.entry_date < v_today - 1
       AND NOT public.my_sadhna_is_super_admin()
       AND NOT public.my_sadhna_can_access_devotee(v_entry.devotee_id, 'sadhana.edit_history') THEN
      RAISE EXCEPTION 'Historical Sadhana permission is required.' USING ERRCODE='42501';
    END IF;
  END IF;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'item_type',item_type,
    'option_value_id',option_value_id,
    'label_snapshot',label_snapshot
  )), '[]'::jsonb)
  INTO v_old_items
  FROM public.devotee_sadhana_entry_items
  WHERE sadhana_entry_id=p_sadhana_entry_id;

  DELETE FROM public.devotee_sadhana_entry_items WHERE sadhana_entry_id=p_sadhana_entry_id;
  FOR v_row IN SELECT value FROM jsonb_array_elements(coalesce(p_items,'[]'::jsonb))
  LOOP
    v_type := v_row->>'item_type';
    v_option_id := nullif(v_row->>'option_value_id','')::uuid;
    v_minutes := greatest(coalesce(nullif(v_row->>'duration_minutes','')::integer,0),0);
    v_client_label := nullif(btrim(v_row->>'label_snapshot'),'');
    IF v_type NOT IN ('book','seva') OR v_option_id IS NULL THEN
      RAISE EXCEPTION 'Each daily book/seva item must have a valid catalogue option.';
    END IF;
    SELECT old_item.item->>'label_snapshot' INTO v_old_label
    FROM jsonb_array_elements(v_old_items) AS old_item(item)
    WHERE old_item.item->>'item_type'=v_type
      AND old_item.item->>'option_value_id'=v_option_id::text
    LIMIT 1;
    SELECT label INTO v_label FROM public.option_values
    WHERE id=v_option_id AND option_set_key=v_type AND is_active=true;
    IF NOT FOUND THEN
      IF v_old_label IS NULL AND v_client_label IS NULL THEN
        RAISE EXCEPTION 'A selected book/seva is no longer active.';
      END IF;
      v_label := coalesce(v_old_label,v_client_label);
    ELSE
      -- The daily record keeps the label that was current when it was first recorded.
      v_label := coalesce(v_old_label,v_label);
    END IF;
    INSERT INTO public.devotee_sadhana_entry_items(
      sadhana_entry_id,devotee_id,item_type,option_value_id,label_snapshot,duration_minutes,recorded_by_user_id
    ) VALUES (
      p_sadhana_entry_id,v_entry.devotee_id,v_type,v_option_id,v_label,v_minutes,auth.uid()
    );
    IF EXISTS (SELECT 1 FROM public.option_values ov
               WHERE ov.id=v_option_id AND ov.option_set_key=v_type AND ov.is_active=true) THEN
      INSERT INTO public.devotee_saved_sadhana_items(
        devotee_id,item_type,option_value_id,label_snapshot,created_by_user_id
      ) VALUES (v_entry.devotee_id,v_type,v_option_id,v_label,auth.uid())
      ON CONFLICT(devotee_id,item_type,option_value_id) DO UPDATE
        SET is_active=true,label_snapshot=(SELECT label FROM public.option_values WHERE id=v_option_id),updated_at=now();
    END IF;
  END LOOP;

  SELECT coalesce(sum(duration_minutes) FILTER (WHERE item_type='book'),0)::integer,
         coalesce(sum(duration_minutes) FILTER (WHERE item_type='seva'),0)::integer
    INTO v_book_minutes,v_seva_minutes
  FROM public.devotee_sadhana_entry_items WHERE sadhana_entry_id=p_sadhana_entry_id;

  UPDATE public.sadhana_entries
  SET sp_book_reading_minutes=v_book_minutes,
      seva_minutes=v_seva_minutes,
      modified_by=auth.uid(),
      last_modified_timestamp=now()
  WHERE id=p_sadhana_entry_id;

  SELECT coalesce(seva_sp,0),coalesce(calculated_score,0)
  INTO v_seva_sp,v_score FROM public.sadhana_entries WHERE id=p_sadhana_entry_id;
  RETURN jsonb_build_object(
    'book_minutes',v_book_minutes,
    'seva_minutes',v_seva_minutes,
    'seva_sp',v_seva_sp,
    'calculated_score',v_score
  );
END;
$function$;
REVOKE ALL ON FUNCTION public.my_sadhna_save_daily_sadhana_items(uuid,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_save_daily_sadhana_items(uuid,jsonb) TO authenticated;

-- -----------------------------------------------------------------------------
-- 4. Atomic bulk upsert for one-date/many-devotees and many-dates/many-devotees.
--    All numeric fields are present/defaulted to zero; every item retains its label.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.my_sadhna_bulk_upsert_sadhana(p_entries jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_row jsonb;
  v_item jsonb;
  v_devotee_id uuid;
  v_entry_date date;
  v_entry_id uuid;
  v_existing_id uuid;
  v_wake_recorded boolean;
  v_bed_recorded boolean;
  v_wake_time time;
  v_bed_time time;
  v_rounds integer;
  v_lecture integer;
  v_other_hearing integer;
  v_shlokas integer;
  v_freeze boolean;
  v_type text;
  v_option_id uuid;
  v_label text;
  v_db_label text;
  v_db_type text;
  v_minutes integer;
  v_book_minutes integer;
  v_seva_minutes integer;
  v_created integer := 0;
  v_updated integer := 0;
  v_total integer;
  v_today date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.' USING ERRCODE='42501'; END IF;
  IF jsonb_typeof(p_entries) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'Bulk Sadhana payload must be an array.' USING ERRCODE='22023';
  END IF;
  v_total := jsonb_array_length(p_entries);
  IF v_total < 1 OR v_total > 200 THEN
    RAISE EXCEPTION 'Submit between 1 and 200 devotee-date rows per batch.' USING ERRCODE='22023';
  END IF;
  PERFORM set_config('my_sadhna.bulk_mode','on',true);

  FOR v_row IN SELECT value FROM jsonb_array_elements(p_entries)
  LOOP
    v_devotee_id := nullif(v_row->>'devotee_id','')::uuid;
    v_entry_date := nullif(v_row->>'entry_date','')::date;
    IF v_devotee_id IS NULL OR v_entry_date IS NULL THEN
      RAISE EXCEPTION 'Every bulk row must have a devotee and date.' USING ERRCODE='23514';
    END IF;

    IF v_devotee_id = public.my_sadhna_current_devotee_id() THEN
      IF NOT public.my_sadhna_has_permission('sadhana.submit_own') THEN
        RAISE EXCEPTION 'You do not have permission to submit your own Sadhana.' USING ERRCODE='42501';
      END IF;
      IF v_entry_date < v_today - 1 OR v_entry_date > v_today THEN
        RAISE EXCEPTION 'Self-entry is limited to today and yesterday.' USING ERRCODE='42501';
      END IF;
    ELSE
      IF NOT public.my_sadhna_is_super_admin()
         AND NOT public.my_sadhna_can_record_sadhana(v_devotee_id) THEN
        RAISE EXCEPTION 'You do not have Sadhana recording permission for devotee %.',v_devotee_id USING ERRCODE='42501';
      END IF;
      IF v_entry_date > v_today THEN
        RAISE EXCEPTION 'Future Sadhana dates cannot be submitted.' USING ERRCODE='42501';
      END IF;
      IF v_entry_date < v_today - 1
         AND NOT public.my_sadhna_is_super_admin()
         AND NOT public.my_sadhna_can_access_devotee(v_devotee_id,'sadhana.edit_history') THEN
        RAISE EXCEPTION 'Historical Sadhana permission is missing for devotee %.',v_devotee_id USING ERRCODE='42501';
      END IF;
    END IF;

    v_wake_recorded := coalesce(nullif(v_row->>'wake_up_time_recorded','')::boolean,false);
    v_bed_recorded := coalesce(nullif(v_row->>'bed_time_recorded','')::boolean,false);
    IF v_wake_recorded AND nullif(v_row->>'wake_up_time','') IS NULL THEN
      RAISE EXCEPTION 'Select wake-up time or mark it as not recorded.' USING ERRCODE='23514';
    END IF;
    IF v_bed_recorded AND nullif(v_row->>'bed_time','') IS NULL THEN
      RAISE EXCEPTION 'Select bedtime or mark it as not recorded.' USING ERRCODE='23514';
    END IF;
    v_wake_time := CASE WHEN v_wake_recorded THEN (v_row->>'wake_up_time')::time ELSE '00:00:00'::time END;
    v_bed_time := CASE WHEN v_bed_recorded THEN (v_row->>'bed_time')::time ELSE '00:00:00'::time END;
    v_rounds := greatest(coalesce(nullif(v_row->>'chanting_rounds','')::integer,0),0);
    v_lecture := greatest(coalesce(nullif(v_row->>'sp_lecture_hearing_minutes','')::integer,0),0);
    v_other_hearing := greatest(coalesce(nullif(v_row->>'other_hearing_minutes','')::integer,0),0);
    v_shlokas := greatest(coalesce(nullif(v_row->>'shlokas_memorized','')::integer,0),0);
    v_freeze := coalesce(nullif(v_row->>'is_streak_freeze','')::boolean,false);

    SELECT id INTO v_existing_id FROM public.sadhana_entries
    WHERE devotee_id=v_devotee_id AND entry_date=v_entry_date;

    INSERT INTO public.sadhana_entries (
      devotee_id, entry_date, wake_up_time, bed_time,
      wake_up_time_recorded, bed_time_recorded,
      chanting_rounds, sp_book_reading_minutes, sp_lecture_hearing_minutes,
      other_hearing_minutes, shlokas_memorized, seva_minutes, is_streak_freeze,
      entry_source, recorded_by, modified_by, last_modified_timestamp
    ) VALUES (
      v_devotee_id, v_entry_date, v_wake_time, v_bed_time,
      v_wake_recorded, v_bed_recorded,
      v_rounds, 0, v_lecture, v_other_hearing, v_shlokas, 0, v_freeze,
      'bulk', auth.uid(), auth.uid(), now()
    )
    ON CONFLICT (devotee_id, entry_date) DO UPDATE SET
      wake_up_time=EXCLUDED.wake_up_time,
      bed_time=EXCLUDED.bed_time,
      wake_up_time_recorded=EXCLUDED.wake_up_time_recorded,
      bed_time_recorded=EXCLUDED.bed_time_recorded,
      chanting_rounds=EXCLUDED.chanting_rounds,
      sp_lecture_hearing_minutes=EXCLUDED.sp_lecture_hearing_minutes,
      other_hearing_minutes=EXCLUDED.other_hearing_minutes,
      shlokas_memorized=EXCLUDED.shlokas_memorized,
      is_streak_freeze=EXCLUDED.is_streak_freeze,
      modified_by=auth.uid(),
      last_modified_timestamp=now()
    RETURNING id INTO v_entry_id;

    -- Replace the itemized books/sevas for this entry with the complete grid values.
    DELETE FROM public.devotee_sadhana_entry_items WHERE sadhana_entry_id=v_entry_id;
    IF v_row ? 'items' AND jsonb_typeof(v_row->'items') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION 'The book/seva item list must be an array.' USING ERRCODE='22023';
    END IF;
    FOR v_item IN SELECT value FROM jsonb_array_elements(coalesce(v_row->'items','[]'::jsonb))
    LOOP
      v_type := v_item->>'item_type';
      v_option_id := nullif(v_item->>'option_value_id','')::uuid;
      v_minutes := greatest(coalesce(nullif(v_item->>'duration_minutes','')::integer,0),0);
      v_label := nullif(btrim(coalesce(v_item->>'label_snapshot','')),'');
      IF v_type NOT IN ('book','seva') THEN
        RAISE EXCEPTION 'Unsupported daily item type.' USING ERRCODE='23514';
      END IF;
      IF v_option_id IS NOT NULL THEN
        SELECT label, option_set_key INTO v_db_label, v_db_type
        FROM public.option_values WHERE id=v_option_id AND is_active=true;
        IF NOT FOUND OR v_db_type IS DISTINCT FROM v_type THEN
          RAISE EXCEPTION 'A selected book/seva option does not match its item type.' USING ERRCODE='23514';
        END IF;
        IF v_label IS NULL THEN v_label := v_db_label; END IF;
      END IF;
      IF v_label IS NULL THEN RAISE EXCEPTION 'A daily book/seva item has no name.' USING ERRCODE='23514'; END IF;

      INSERT INTO public.devotee_sadhana_entry_items(
        sadhana_entry_id,devotee_id,item_type,option_value_id,label_snapshot,duration_minutes,recorded_by_user_id
      ) VALUES (
        v_entry_id,v_devotee_id,v_type,v_option_id,v_label,v_minutes,auth.uid()
      );

      IF v_option_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.option_values ov
        WHERE ov.id=v_option_id AND ov.option_set_key=v_type AND ov.is_active=true
      ) THEN
        INSERT INTO public.devotee_saved_sadhana_items(
          devotee_id,item_type,option_value_id,label_snapshot,created_by_user_id,is_active
        ) VALUES (
          v_devotee_id,v_type,v_option_id,v_label,auth.uid(),true
        ) ON CONFLICT(devotee_id,item_type,option_value_id)
        DO UPDATE SET is_active=true,label_snapshot=EXCLUDED.label_snapshot,updated_at=now();
      END IF;
    END LOOP;

    SELECT coalesce(sum(duration_minutes) FILTER (WHERE item_type='book'),0)::integer,
           coalesce(sum(duration_minutes) FILTER (WHERE item_type='seva'),0)::integer
      INTO v_book_minutes,v_seva_minutes
    FROM public.devotee_sadhana_entry_items WHERE sadhana_entry_id=v_entry_id;

    UPDATE public.sadhana_entries
    SET sp_book_reading_minutes=v_book_minutes,
        seva_minutes=v_seva_minutes,
        modified_by=auth.uid(),
        last_modified_timestamp=now()
    WHERE id=v_entry_id;

    IF v_existing_id IS NULL THEN v_created := v_created + 1; ELSE v_updated := v_updated + 1; END IF;
  END LOOP;

  PERFORM set_config('my_sadhna.bulk_mode','off',true);
  RETURN jsonb_build_object(
    'status','completed',
    'created_rows',v_created,
    'updated_rows',v_updated,
    'total_rows',v_total
  );
END;
$function$;
REVOKE ALL ON FUNCTION public.my_sadhna_bulk_upsert_sadhana(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_bulk_upsert_sadhana(jsonb) TO authenticated;

-- Recalculate existing development entries with the now-explicit time bonuses.
UPDATE public.sadhana_entries SET calculated_score=calculated_score;

-- -----------------------------------------------------------------------------
-- 5. Verification
-- -----------------------------------------------------------------------------
DO $verify$
BEGIN
  IF to_regprocedure('public.my_sadhna_create_manual_devotee(text,uuid,text,text,date,text,text,text,text,text)') IS NULL
     OR to_regprocedure('public.my_sadhna_update_manual_devotee(uuid,text,uuid,text,text,date,text,text,text,text,text)') IS NULL
     OR to_regprocedure('public.my_sadhna_bulk_upsert_sadhana(jsonb)') IS NULL
     OR to_regprocedure('public.my_sadhna_list_manageable_geography()') IS NULL
     OR to_regprocedure('public.my_sadhna_list_manageable_devotees()') IS NULL
     OR to_regprocedure('public.my_sadhna_save_daily_sadhana_items(uuid,jsonb)') IS NULL
     OR NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid='public.sadhana_entries'::regclass AND tgname='my_sadhna_calculate_sadhana_sp' AND NOT tgisinternal)
     OR NOT EXISTS (SELECT 1 FROM public.sadhana_time_scoring_rules WHERE rule_code='wake_up_before_cutoff' AND is_active)
     OR NOT EXISTS (SELECT 1 FROM public.sadhana_time_scoring_rules WHERE rule_code='bed_time_before_cutoff' AND is_active) THEN
    RAISE EXCEPTION 'Build 47 SQL verification failed.';
  END IF;
END;
$verify$;

COMMIT;

SELECT jsonb_pretty(jsonb_build_object(
  'phase_b2','completed',
  'manual_devotee_create_rpc',to_regprocedure('public.my_sadhna_create_manual_devotee(text,uuid,text,text,date,text,text,text,text,text)') IS NOT NULL,
  'manual_devotee_update_rpc',to_regprocedure('public.my_sadhna_update_manual_devotee(uuid,text,uuid,text,text,date,text,text,text,text,text)') IS NOT NULL,
  'bulk_sadhana_rpc',to_regprocedure('public.my_sadhna_bulk_upsert_sadhana(jsonb)') IS NOT NULL,
  'manageable_geography_rpc',to_regprocedure('public.my_sadhna_list_manageable_geography()') IS NOT NULL,
  'manageable_devotees_rpc',to_regprocedure('public.my_sadhna_list_manageable_devotees()') IS NOT NULL,
  'daily_item_save_rpc',to_regprocedure('public.my_sadhna_save_daily_sadhana_items(uuid,jsonb)') IS NOT NULL,
  'sadhana_scoring_trigger_enabled',EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.sadhana_entries'::regclass AND tgname='my_sadhna_calculate_sadhana_sp' AND NOT tgisinternal),
  'reporting_branch_assignment_guard',to_regprocedure('public.my_sadhna_can_assign_role(text,uuid,uuid,uuid)') IS NOT NULL,
  'manual_devotees_supported',true,
  'bulk_row_limit',200,
  'wake_up_sp_column',EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='sadhana_entries' AND column_name='wake_up_sp'),
  'bed_time_sp_column',EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='sadhana_entries' AND column_name='bed_time_sp'),
  'wake_rule',(SELECT jsonb_build_object('cutoff',cutoff_time,'points',points,'minimum_rounds',minimum_rounds) FROM public.sadhana_time_scoring_rules WHERE rule_code='wake_up_before_cutoff'),
  'bed_rule',(SELECT jsonb_build_object('cutoff',cutoff_time,'points',points) FROM public.sadhana_time_scoring_rules WHERE rule_code='bed_time_before_cutoff')
)) AS phase_b2_verification;
