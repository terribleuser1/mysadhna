-- MY SADHNA — SQL19 / BUILD51 / PHASE C2
-- Super Admin role catalogue, permission templates, multi-role assignment and audit.
-- Requires SQL14–SQL18. Run once after confirming Build50/SQL18 completion.

BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.app_roles') IS NULL
     OR to_regclass('public.app_permissions') IS NULL
     OR to_regclass('public.app_role_permissions') IS NULL
     OR to_regclass('public.devotee_role_assignments') IS NULL
     OR to_regclass('public.devotees') IS NULL
     OR to_regclass('public.geographic_units') IS NULL
     OR to_regprocedure('public.my_sadhna_is_super_admin()') IS NULL THEN
    RAISE EXCEPTION 'Build51 preflight failed. Complete SQL14–SQL18 first.';
  END IF;
END;
$preflight$;

CREATE TABLE IF NOT EXISTS public.app_role_admin_audit (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  action_code text NOT NULL CHECK (action_code IN (
    'role_created', 'role_updated', 'permissions_changed',
    'assignment_created', 'assignment_deactivated'
  )),
  role_code text,
  target_devotee_id uuid REFERENCES public.devotees(id) ON DELETE SET NULL,
  target_assignment_id uuid,
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS app_role_admin_audit_created_idx
  ON public.app_role_admin_audit(created_at DESC);
CREATE INDEX IF NOT EXISTS app_role_admin_audit_role_idx
  ON public.app_role_admin_audit(role_code, created_at DESC);

ALTER TABLE public.app_role_admin_audit ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS my_sadhna_app_role_audit_read_super_admin
  ON public.app_role_admin_audit;
CREATE POLICY my_sadhna_app_role_audit_read_super_admin
  ON public.app_role_admin_audit FOR SELECT TO authenticated
  USING (public.my_sadhna_is_super_admin());
REVOKE ALL ON public.app_role_admin_audit FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.app_role_admin_audit TO authenticated;

-- Create an additional custom role. Built-in role codes and privilege-bearing
-- system roles cannot be impersonated through this API.
CREATE OR REPLACE FUNCTION public.my_sadhna_admin_create_role(
  p_role_code text,
  p_display_name text,
  p_role_kind text,
  p_hierarchy_level integer
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_code text := lower(trim(coalesce(p_role_code, '')));
  v_name text := trim(coalesce(p_display_name, ''));
  v_role public.app_roles%ROWTYPE;
BEGIN
  IF NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'Super Admin access is required.' USING ERRCODE = '42501';
  END IF;
  IF v_code !~ '^[a-z][a-z0-9_]{2,47}$' THEN
    RAISE EXCEPTION 'Role code must be 3–48 lowercase letters, numbers or underscores, and start with a letter.';
  END IF;
  IF v_name = '' OR length(v_name) > 80 THEN
    RAISE EXCEPTION 'Enter a role name of 1–80 characters.';
  END IF;
  IF p_role_kind IS NULL OR p_role_kind NOT IN ('hierarchical', 'special') THEN
    RAISE EXCEPTION 'Custom roles must be hierarchical or special. The base devotee role is system-managed.';
  END IF;
  IF p_role_kind = 'hierarchical' AND (p_hierarchy_level IS NULL OR p_hierarchy_level < 1 OR p_hierarchy_level > 949) THEN
    RAISE EXCEPTION 'Hierarchical role level must be between 1 and 949.';
  END IF;
  IF p_role_kind = 'special' AND coalesce(p_hierarchy_level, 0) <> 0 THEN
    RAISE EXCEPTION 'Special-purpose roles must use hierarchy level 0.';
  END IF;
  IF v_code IN ('super_admin', 'devotee', 'administrator') THEN
    RAISE EXCEPTION 'This role code is reserved.';
  END IF;

  INSERT INTO public.app_roles(role_code, display_name, role_kind, hierarchy_level, is_system_role, is_active)
  VALUES (v_code, v_name, p_role_kind, CASE WHEN p_role_kind = 'special' THEN 0 ELSE p_hierarchy_level END, false, true)
  RETURNING * INTO v_role;

  INSERT INTO public.app_role_admin_audit(actor_user_id, action_code, role_code, details)
  VALUES (auth.uid(), 'role_created', v_role.role_code,
    jsonb_build_object('display_name', v_role.display_name, 'role_kind', v_role.role_kind,
      'hierarchy_level', v_role.hierarchy_level));

  RETURN to_jsonb(v_role);
END;
$function$;

-- Only a custom role's display name can always be changed. Its hierarchy level
-- can be changed only before it has any assignment history.
CREATE OR REPLACE FUNCTION public.my_sadhna_admin_update_custom_role(
  p_role_code text,
  p_display_name text,
  p_hierarchy_level integer
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_role public.app_roles%ROWTYPE;
  v_old_level integer;
BEGIN
  IF NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'Super Admin access is required.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_role FROM public.app_roles
  WHERE role_code = p_role_code FOR UPDATE;
  IF NOT FOUND OR v_role.is_system_role OR v_role.role_code = 'super_admin' THEN
    RAISE EXCEPTION 'Only custom roles can be edited here.';
  END IF;
  IF trim(coalesce(p_display_name, '')) = '' OR length(trim(p_display_name)) > 80 THEN
    RAISE EXCEPTION 'Enter a role name of 1–80 characters.';
  END IF;
  v_old_level := v_role.hierarchy_level;
  IF v_role.role_kind = 'hierarchical' THEN
    IF p_hierarchy_level IS NULL OR p_hierarchy_level < 1 OR p_hierarchy_level > 949 THEN
      RAISE EXCEPTION 'Hierarchical role level must be between 1 and 949.';
    END IF;
    IF p_hierarchy_level <> v_old_level AND EXISTS (
      SELECT 1 FROM public.devotee_role_assignments WHERE role_code = p_role_code
    ) THEN
      RAISE EXCEPTION 'Hierarchy level is locked after the role has been assigned. Create a new role to change its rank.';
    END IF;
  ELSE
    p_hierarchy_level := 0;
  END IF;

  UPDATE public.app_roles
  SET display_name = trim(p_display_name), hierarchy_level = p_hierarchy_level, updated_at = now()
  WHERE role_code = p_role_code RETURNING * INTO v_role;

  INSERT INTO public.app_role_admin_audit(actor_user_id, action_code, role_code, details)
  VALUES (auth.uid(), 'role_updated', p_role_code,
    jsonb_build_object('display_name', v_role.display_name,
      'previous_hierarchy_level', v_old_level, 'hierarchy_level', v_role.hierarchy_level));
  RETURN to_jsonb(v_role);
END;
$function$;

-- Replace a role's permission set atomically. System-wide elevation and role
-- catalogue administration remain exclusive to the built-in Super Admin role.
CREATE OR REPLACE FUNCTION public.my_sadhna_admin_save_role_permissions(
  p_role_code text,
  p_permission_codes text[]
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_role public.app_roles%ROWTYPE;
  v_before text[];
  v_after text[] := ARRAY(SELECT DISTINCT unnest(coalesce(p_permission_codes, ARRAY[]::text[])) ORDER BY 1);
BEGIN
  IF NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'Super Admin access is required.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_role FROM public.app_roles WHERE role_code = p_role_code FOR UPDATE;
  IF NOT FOUND OR NOT v_role.is_active THEN
    RAISE EXCEPTION 'Select an active role.';
  END IF;
  IF p_role_code = 'super_admin' THEN
    RAISE EXCEPTION 'The Super Admin permission template cannot be changed.';
  END IF;
  IF 'system.full_access' = ANY(v_after) OR 'roles.manage_catalogue' = ANY(v_after) THEN
    RAISE EXCEPTION 'Full system access and role catalogue administration are reserved for Super Admin.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM unnest(v_after) requested(code)
    LEFT JOIN public.app_permissions p ON p.permission_code = requested.code
    WHERE p.permission_code IS NULL
  ) THEN
    RAISE EXCEPTION 'One or more selected permissions are not in the permission catalogue.';
  END IF;

  SELECT coalesce(array_agg(permission_code ORDER BY permission_code), ARRAY[]::text[])
  INTO v_before FROM public.app_role_permissions WHERE role_code = p_role_code;

  DELETE FROM public.app_role_permissions WHERE role_code = p_role_code;
  INSERT INTO public.app_role_permissions(role_code, permission_code)
  SELECT p_role_code, u.permission_code FROM unnest(v_after) AS u(permission_code);

  INSERT INTO public.app_role_admin_audit(actor_user_id, action_code, role_code, details)
  VALUES (auth.uid(), 'permissions_changed', p_role_code,
    jsonb_build_object('before', v_before, 'after', v_after));
  RETURN jsonb_build_object('role_code', p_role_code, 'permission_codes', v_after);
END;
$function$;

-- Super Admin can assign more than one role to the same canonical devotee.
-- Existing trigger/index protections still prevent cycles and duplicate active assignments.
CREATE OR REPLACE FUNCTION public.my_sadhna_admin_assign_role(
  p_devotee_id uuid,
  p_role_code text,
  p_geography_unit_id uuid DEFAULT NULL,
  p_preacher_circle_id uuid DEFAULT NULL,
  p_supervisor_assignment_id uuid DEFAULT NULL,
  p_starts_on date DEFAULT current_date,
  p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_role public.app_roles%ROWTYPE;
  v_assignment public.devotee_role_assignments%ROWTYPE;
BEGIN
  IF NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'Super Admin access is required.' USING ERRCODE = '42501';
  END IF;
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in is required.' USING ERRCODE = '42501';
  END IF;
  IF p_role_code = 'super_admin' OR p_role_code = 'devotee' THEN
    RAISE EXCEPTION 'Super Admin and base devotee roles are managed through system identity controls.';
  END IF;
  SELECT * INTO v_role FROM public.app_roles WHERE role_code = p_role_code AND is_active = true;
  IF NOT FOUND THEN RAISE EXCEPTION 'Select an active role.'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.devotees WHERE id = p_devotee_id AND is_active = true) THEN
    RAISE EXCEPTION 'The selected devotee is not active.';
  END IF;
  IF v_role.role_kind = 'hierarchical' AND p_geography_unit_id IS NULL AND p_preacher_circle_id IS NULL THEN
    RAISE EXCEPTION 'A hierarchical role requires a geographic area or preacher circle.';
  END IF;
  IF p_starts_on IS NULL THEN p_starts_on := current_date; END IF;

  INSERT INTO public.devotee_role_assignments(
    devotee_id, role_code, supervisor_assignment_id, geography_unit_id,
    preacher_circle_id, is_active, starts_on, assigned_by_user_id, notes
  ) VALUES (
    p_devotee_id, p_role_code, p_supervisor_assignment_id, p_geography_unit_id,
    p_preacher_circle_id, true, p_starts_on, auth.uid(), nullif(trim(coalesce(p_notes, '')), '')
  ) RETURNING * INTO v_assignment;

  INSERT INTO public.app_role_admin_audit(actor_user_id, action_code, role_code, target_devotee_id,
    target_assignment_id, details)
  VALUES (auth.uid(), 'assignment_created', p_role_code, p_devotee_id, v_assignment.id,
    jsonb_build_object('geography_unit_id', p_geography_unit_id,
      'preacher_circle_id', p_preacher_circle_id,
      'supervisor_assignment_id', p_supervisor_assignment_id,
      'starts_on', p_starts_on, 'notes', v_assignment.notes));
  RETURN to_jsonb(v_assignment);
EXCEPTION
  WHEN unique_violation THEN
    RAISE EXCEPTION 'This devotee already has the same active role in the selected scope.';
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_admin_deactivate_role_assignment(
  p_assignment_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_assignment public.devotee_role_assignments%ROWTYPE;
BEGIN
  IF NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'Super Admin access is required.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_assignment FROM public.devotee_role_assignments
  WHERE id = p_assignment_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Role assignment not found.'; END IF;
  IF v_assignment.role_code IN ('super_admin', 'devotee') THEN
    RAISE EXCEPTION 'This system role assignment cannot be deactivated here.';
  END IF;
  IF NOT v_assignment.is_active THEN
    RETURN to_jsonb(v_assignment);
  END IF;

  UPDATE public.devotee_role_assignments
  SET is_active = false, ends_on = greatest(current_date, starts_on), updated_at = now()
  WHERE id = p_assignment_id RETURNING * INTO v_assignment;

  INSERT INTO public.app_role_admin_audit(actor_user_id, action_code, role_code, target_devotee_id,
    target_assignment_id, details)
  VALUES (auth.uid(), 'assignment_deactivated', v_assignment.role_code,
    v_assignment.devotee_id, v_assignment.id,
    jsonb_build_object('ends_on', v_assignment.ends_on));
  RETURN to_jsonb(v_assignment);
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_admin_create_role(text, text, text, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_admin_update_custom_role(text, text, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_admin_save_role_permissions(text, text[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_admin_assign_role(uuid, text, uuid, uuid, uuid, date, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_admin_deactivate_role_assignment(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_admin_create_role(text, text, text, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_admin_update_custom_role(text, text, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_admin_save_role_permissions(text, text[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_admin_assign_role(uuid, text, uuid, uuid, uuid, date, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_admin_deactivate_role_assignment(uuid) TO authenticated;

COMMIT;

-- Read-only verification. Run manually after the migration if desired.
SELECT jsonb_build_object(
  'phase_c2', 'completed',
  'role_audit_table', to_regclass('public.app_role_admin_audit') IS NOT NULL,
  'create_role_rpc', to_regprocedure('public.my_sadhna_admin_create_role(text,text,text,integer)') IS NOT NULL,
  'update_custom_role_rpc', to_regprocedure('public.my_sadhna_admin_update_custom_role(text,text,integer)') IS NOT NULL,
  'save_role_permissions_rpc', to_regprocedure('public.my_sadhna_admin_save_role_permissions(text,text[])') IS NOT NULL,
  'assign_role_rpc', to_regprocedure('public.my_sadhna_admin_assign_role(uuid,text,uuid,uuid,uuid,date,text)') IS NOT NULL,
  'deactivate_assignment_rpc', to_regprocedure('public.my_sadhna_admin_deactivate_role_assignment(uuid)') IS NOT NULL
) AS phase_c2_verification;
