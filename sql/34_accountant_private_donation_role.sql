-- My Sadhna SQL34: Accountant role for the private donation ledger.
-- No payment collection or payment-gateway integration is introduced.
-- Existing RLS policies continue to use my_sadhna_can_manage_donations().
-- Super Admin and the legacy explicitly appointed Donation Manager remain
-- compatible during transition. Accountant access is assignable to multiple
-- selected users through devotee_role_assignments.

BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.app_roles') IS NULL
     OR to_regclass('public.app_permissions') IS NULL
     OR to_regclass('public.app_role_permissions') IS NULL
     OR to_regclass('public.devotee_role_assignments') IS NULL
     OR to_regprocedure('public.my_sadhna_has_permission(text)') IS NULL
     OR to_regprocedure('public.my_sadhna_is_super_admin()') IS NULL
     OR to_regclass('public.devotee_donations') IS NULL THEN
    RAISE EXCEPTION
      'SQL34 preflight failed: role catalogue, permission engine, or donation ledger is missing.';
  END IF;
END;
$preflight$;

INSERT INTO public.app_permissions (
  permission_code, display_name, description, is_sensitive
)
VALUES (
  'donations.manage',
  'Manage private donation ledger',
  'View, record and correct internal donation history. Never grants payment collection or access to ordinary mentors/counsellors.',
  true
)
ON CONFLICT (permission_code) DO UPDATE
SET display_name = EXCLUDED.display_name,
    description = EXCLUDED.description,
    is_sensitive = true;

INSERT INTO public.app_roles (
  role_code, display_name, role_kind, hierarchy_level,
  is_system_role, is_active
)
VALUES (
  'accountant', 'Accountant', 'special', 0, true, true
)
ON CONFLICT (role_code) DO UPDATE
SET display_name = EXCLUDED.display_name,
    role_kind = 'special',
    hierarchy_level = 0,
    is_system_role = true,
    is_active = true,
    updated_at = now();

INSERT INTO public.app_role_permissions (role_code, permission_code)
VALUES ('accountant', 'donations.manage')
ON CONFLICT (role_code, permission_code) DO NOTHING;

-- RLS on devotee_donations already uses this function for SELECT/INSERT/UPDATE.
-- The role permission is evaluated through the existing assignment engine.
-- Keep the legacy single-manager assignment temporarily for backward compatibility.
CREATE OR REPLACE FUNCTION public.my_sadhna_can_manage_donations()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT auth.uid() IS NOT NULL AND (
    public.my_sadhna_is_super_admin()
    OR public.my_sadhna_has_permission('donations.manage')
    OR EXISTS (
      SELECT 1
      FROM public.donation_manager_assignment dma
      JOIN public.devotees d ON d.id = dma.devotee_id
      WHERE dma.singleton_id = 1
        AND d.account_user_id = auth.uid()
        AND d.is_active = true
    )
  );
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_can_manage_donations()
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_manage_donations()
  TO authenticated, service_role;

COMMIT;

NOTIFY pgrst, 'reload schema';

-- Read-only verification. Accountant assignments are deliberately not created
-- automatically; Super Admin assigns only selected verified accounts.
SELECT jsonb_build_object(
  'accountant_role',
    EXISTS (
      SELECT 1 FROM public.app_roles
      WHERE role_code = 'accountant'
        AND display_name = 'Accountant'
        AND role_kind = 'special'
        AND is_active = true
    ),
  'sensitive_permission',
    EXISTS (
      SELECT 1 FROM public.app_permissions
      WHERE permission_code = 'donations.manage'
        AND is_sensitive = true
    ),
  'accountant_permission_link',
    EXISTS (
      SELECT 1 FROM public.app_role_permissions
      WHERE role_code = 'accountant'
        AND permission_code = 'donations.manage'
    ),
  'accountant_assignments',
    (SELECT count(*) FROM public.devotee_role_assignments
     WHERE role_code = 'accountant' AND is_active = true),
  'donation_rls_select_policy',
    EXISTS (
      SELECT 1 FROM pg_policies
      WHERE schemaname = 'public'
        AND tablename = 'devotee_donations'
        AND cmd = 'SELECT'
        AND qual ILIKE '%my_sadhna_can_manage_donations%'
    )
) AS sql34_verification;
