-- My Sadhna SQL35: complete dynamic role lifecycle and permission catalogue.
-- Super Admin only. This does not alter existing assignments or user records.
--
-- Includes:
-- 1. Disabled roles immediately stop granting permission-based access.
-- 2. Super Admin can activate/deactivate roles (except protected core roles).
-- 3. Super Admin can add permission definitions to the catalogue.
--
-- IMPORTANT:
-- Creating a permission definition does not automatically implement its
-- behavior. The corresponding feature/RPC/RLS policy must explicitly check
-- that permission before it can authorize an operation.

BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.app_roles') IS NULL
     OR to_regclass('public.app_permissions') IS NULL
     OR to_regclass('public.app_role_permissions') IS NULL
     OR to_regclass('public.devotee_role_assignments') IS NULL
     OR to_regclass('public.app_role_admin_audit') IS NULL
     OR to_regprocedure('public.my_sadhna_is_super_admin()') IS NULL
     OR to_regprocedure('public.my_sadhna_current_devotee_id()') IS NULL
     OR to_regprocedure('public.my_sadhna_has_permission(text)') IS NULL THEN
    RAISE EXCEPTION
      'SQL35 preflight failed: the role/permission foundation from SQL14 and SQL19 is required.';
  END IF;
END;
$preflight$;

-- Role enable/disable is enforced centrally here, not just in the UI.
CREATE OR REPLACE FUNCTION public.my_sadhna_has_permission(
  p_permission_code text
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT auth.uid() IS NOT NULL AND (
    public.my_sadhna_is_super_admin()
    OR EXISTS (
      SELECT 1
      FROM public.devotee_role_assignments a
      JOIN public.app_roles r
        ON r.role_code = a.role_code
       AND r.is_active = true
      JOIN public.app_role_permissions rp
        ON rp.role_code = a.role_code
      WHERE a.devotee_id = public.my_sadhna_current_devotee_id()
        AND a.is_active = true
        AND a.starts_on <= current_date
        AND (a.ends_on IS NULL OR a.ends_on >= current_date)
        AND rp.permission_code = p_permission_code
    )
  );
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_has_permission(text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_has_permission(text)
  TO authenticated, service_role;

-- Super Admin can disable a role without deleting its assignments or audit trail.
CREATE OR REPLACE FUNCTION public.my_sadhna_admin_set_role_active(
  p_role_code text,
  p_is_active boolean
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_role public.app_roles%ROWTYPE;
  v_previous boolean;
BEGIN
  IF auth.uid() IS NULL OR NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'Super Admin access is required.' USING ERRCODE = '42501';
  END IF;

  IF p_role_code IS NULL OR p_is_active IS NULL THEN
    RAISE EXCEPTION 'Select a role and its desired active state.'
      USING ERRCODE = '22023';
  END IF;

  IF p_role_code IN ('super_admin', 'devotee') THEN
    RAISE EXCEPTION 'The Super Admin and base Devotee roles are protected system roles.'
      USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_role
  FROM public.app_roles
  WHERE role_code = p_role_code
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Role not found.' USING ERRCODE = 'P0002';
  END IF;

  v_previous := v_role.is_active;

  UPDATE public.app_roles
  SET is_active = p_is_active,
      updated_at = now()
  WHERE role_code = p_role_code
  RETURNING * INTO v_role;

  INSERT INTO public.app_role_admin_audit(
    actor_user_id, action_code, role_code, details
  )
  VALUES (
    auth.uid(),
    CASE WHEN p_is_active THEN 'role_activated' ELSE 'role_deactivated' END,
    p_role_code,
    jsonb_build_object(
      'previous_is_active', v_previous,
      'is_active', p_is_active,
      'active_assignment_count',
        (SELECT count(*) FROM public.devotee_role_assignments
         WHERE role_code = p_role_code AND is_active = true)
    )
  );

  RETURN to_jsonb(v_role);
END;
$function$;

-- Super Admin can add a new permission definition to the catalogue.
-- It remains inert until the matching feature is wired to check its code.
CREATE OR REPLACE FUNCTION public.my_sadhna_admin_create_permission(
  p_permission_code text,
  p_display_name text,
  p_description text DEFAULT NULL,
  p_is_sensitive boolean DEFAULT true
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_code text := lower(trim(coalesce(p_permission_code, '')));
  v_name text := trim(coalesce(p_display_name, ''));
  v_description text := nullif(trim(coalesce(p_description, '')), '');
  v_permission public.app_permissions%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'Super Admin access is required.' USING ERRCODE = '42501';
  END IF;

  IF v_code !~ '^[a-z][a-z0-9_]{1,47}(\.[a-z][a-z0-9_]{1,47})+$' THEN
    RAISE EXCEPTION
      'Permission code must use lowercase module.action notation, such as reports.export.'
      USING ERRCODE = '22023';
  END IF;

  IF v_code IN ('system.full_access', 'roles.manage_catalogue') THEN
    RAISE EXCEPTION 'This permission code is reserved for the protected Super Admin role.'
      USING ERRCODE = '42501';
  END IF;

  IF v_name = '' OR length(v_name) > 100 THEN
    RAISE EXCEPTION 'Permission name must contain 1–100 characters.'
      USING ERRCODE = '22023';
  END IF;

  IF length(coalesce(v_description, '')) > 500 THEN
    RAISE EXCEPTION 'Permission description cannot exceed 500 characters.'
      USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.app_permissions(
    permission_code, display_name, description, is_sensitive
  )
  VALUES (v_code, v_name, v_description, coalesce(p_is_sensitive, true))
  RETURNING * INTO v_permission;

  INSERT INTO public.app_role_admin_audit(
    actor_user_id, action_code, details
  )
  VALUES (
    auth.uid(),
    'permission_created',
    jsonb_build_object(
      'permission_code', v_permission.permission_code,
      'display_name', v_permission.display_name,
      'description', v_permission.description,
      'is_sensitive', v_permission.is_sensitive
    )
  );

  RETURN to_jsonb(v_permission);
EXCEPTION
  WHEN unique_violation THEN
    RAISE EXCEPTION 'That permission code already exists.'
      USING ERRCODE = '23505';
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_admin_set_role_active(text, boolean)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_admin_create_permission(text, text, text, boolean)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.my_sadhna_admin_set_role_active(text, boolean)
  TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_admin_create_permission(text, text, text, boolean)
  TO authenticated;

COMMIT;

NOTIFY pgrst, 'reload schema';

-- Read-only verification.
SELECT jsonb_build_object(
  'permission_engine_checks_active_roles',
    position('r.is_active = true' in pg_get_functiondef(
      'public.my_sadhna_has_permission(text)'::regprocedure
    )) > 0,
  'role_activation_rpc_exists',
    to_regprocedure('public.my_sadhna_admin_set_role_active(text,boolean)') IS NOT NULL,
  'permission_creation_rpc_exists',
    to_regprocedure('public.my_sadhna_admin_create_permission(text,text,text,boolean)') IS NOT NULL,
  'role_activation_is_authenticated_executable',
    has_function_privilege(
      'authenticated',
      'public.my_sadhna_admin_set_role_active(text,boolean)',
      'EXECUTE'
    ),
  'permission_creation_is_authenticated_executable',
    has_function_privilege(
      'authenticated',
      'public.my_sadhna_admin_create_permission(text,text,text,boolean)',
      'EXECUTE'
    ),
  'anonymous_cannot_execute_permission_creation',
    NOT has_function_privilege(
      'anon',
      'public.my_sadhna_admin_create_permission(text,text,text,boolean)',
      'EXECUTE'
    )
) AS sql35_verification;
