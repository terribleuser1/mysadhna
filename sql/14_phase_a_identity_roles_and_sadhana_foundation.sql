-- MY SADHNA — PHASE A FOUNDATION (Build 45)
-- Canonical devotee identity, multi-role / multi-area assignments, assisted Sadhana,
-- configurable seva Sukriti points, private comments, and strict D1 donation access.
--
-- Run AFTER SQL 08/09/10/11/12 and SQL 13 audit have succeeded.
-- Additive migration: does not delete profiles, Auth users, Sadhana rows, activity,
-- follow-up, note, or donation rows. The legacy profiles/user_id columns remain
-- available for Build 44 compatibility while the next app phase is developed.
--
-- IMPORTANT: run as one complete query in Supabase SQL Editor. If it errors,
-- PostgreSQL rolls the transaction back. Do not run fragments separately.

BEGIN;

-- -----------------------------------------------------------------------------
-- 0. PREFLIGHT
-- -----------------------------------------------------------------------------
DO $preflight$
BEGIN
  IF to_regclass('public.profiles') IS NULL
     OR to_regclass('public.sadhana_entries') IS NULL
     OR to_regclass('public.preachers') IS NULL
     OR to_regclass('public.geographic_units') IS NULL
     OR to_regclass('public.devotee_activity_records') IS NULL
     OR to_regclass('public.devotee_followups') IS NULL
     OR to_regclass('public.devotee_donations') IS NULL
     OR to_regclass('public.counselor_notes') IS NULL
     OR to_regclass('public.sadhana_audit_logs') IS NULL
     OR to_regclass('public.staff_assignments') IS NULL
     OR to_regclass('public.preacher_circle_geography') IS NULL THEN
    RAISE EXCEPTION 'Phase A preflight failed. Required Build 44 tables are missing. Run SQL 08–13 first.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'profiles'
      AND column_name IN ('geography_unit_id','preacher_id','full_name','role')
    GROUP BY table_name HAVING count(*) = 4
  ) THEN
    RAISE EXCEPTION 'Phase A preflight failed: expected Build 38 profile columns are missing.';
  END IF;
  IF to_regprocedure('public.my_sadhna_is_super_admin()') IS NULL THEN
    RAISE EXCEPTION 'Phase A preflight failed: my_sadhna_is_super_admin() is missing.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.full_name IS NULL OR btrim(p.full_name) = ''
  ) THEN
    RAISE EXCEPTION 'Phase A preflight failed: a profile has no full_name. Correct that profile first.';
  END IF;
END;
$preflight$;

-- -----------------------------------------------------------------------------
-- 1. CANONICAL DEVOTEE IDENTITY
--    A devotee exists independently of Auth. account_user_id is optional.
-- -----------------------------------------------------------------------------
CREATE SEQUENCE IF NOT EXISTS public.my_sadhna_devotee_code_seq
  AS bigint START WITH 1 INCREMENT BY 1 NO CYCLE;

CREATE TABLE IF NOT EXISTS public.devotees (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  devotee_code text NOT NULL UNIQUE
    DEFAULT ('MSD-' || lpad(nextval('public.my_sadhna_devotee_code_seq')::text, 8, '0')),
  account_user_id uuid NULL UNIQUE REFERENCES auth.users(id) ON DELETE SET NULL,
  full_name text NOT NULL CHECK (length(btrim(full_name)) > 0),
  phone_number text,
  contact_email text,
  gender text,
  age smallint,
  date_of_birth date,
  profession text,
  education text,
  address text,
  city text,
  state text,
  geography_unit_id uuid NULL REFERENCES public.geographic_units(id) ON DELETE SET NULL,
  preacher_circle_id uuid NULL REFERENCES public.preachers(id) ON DELETE SET NULL,
  avatar_url text,
  avatar_badge text NOT NULL DEFAULT '',
  target_rounds integer NOT NULL DEFAULT 16 CHECK (target_rounds >= 0),
  hide_name_on_leaderboard boolean NOT NULL DEFAULT false,
  is_approved boolean NOT NULL DEFAULT true,
  is_active boolean NOT NULL DEFAULT true,
  created_by_user_id uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS devotees_name_search_idx
  ON public.devotees (lower(full_name));
CREATE INDEX IF NOT EXISTS devotees_geography_active_idx
  ON public.devotees (geography_unit_id, is_active)
  WHERE geography_unit_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS devotees_preacher_circle_active_idx
  ON public.devotees (preacher_circle_id, is_active)
  WHERE preacher_circle_id IS NOT NULL;

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS devotee_id uuid NULL;

-- Existing signed-in profiles retain their UUID as their permanent devotee ID.
-- This keeps every current Sadhana/history foreign key stable.
INSERT INTO public.devotees (
  id, account_user_id, full_name, phone_number, contact_email, gender, age, date_of_birth,
  profession, education, address, city, state, geography_unit_id,
  preacher_circle_id, avatar_url, avatar_badge, target_rounds,
  hide_name_on_leaderboard, is_approved, created_at, updated_at
)
SELECT
  p.id, p.id, p.full_name, p.phone_number, p.email, p.gender, p.age, p.date_of_birth,
  p.profession, p.education, p.address, p.city, p.state, p.geography_unit_id,
  p.preacher_id, p.avatar_url, coalesce(p.avatar_badge, ''),
  coalesce(p.target_rounds, 16), coalesce(p.hide_name_on_leaderboard, false),
  coalesce(p.is_approved, true), p.created_at, p.updated_at
FROM public.profiles p
ON CONFLICT (id) DO UPDATE SET
  account_user_id = coalesce(public.devotees.account_user_id, EXCLUDED.account_user_id),
  full_name = EXCLUDED.full_name,
  phone_number = EXCLUDED.phone_number,
  contact_email = EXCLUDED.contact_email,
  gender = EXCLUDED.gender,
  age = EXCLUDED.age,
  date_of_birth = EXCLUDED.date_of_birth,
  profession = EXCLUDED.profession,
  education = EXCLUDED.education,
  address = EXCLUDED.address,
  city = EXCLUDED.city,
  state = EXCLUDED.state,
  geography_unit_id = EXCLUDED.geography_unit_id,
  preacher_circle_id = EXCLUDED.preacher_circle_id,
  avatar_url = EXCLUDED.avatar_url,
  avatar_badge = EXCLUDED.avatar_badge,
  target_rounds = EXCLUDED.target_rounds,
  hide_name_on_leaderboard = EXCLUDED.hide_name_on_leaderboard,
  is_approved = EXCLUDED.is_approved,
  updated_at = now();

UPDATE public.profiles SET devotee_id = id WHERE devotee_id IS NULL;
ALTER TABLE public.profiles ALTER COLUMN devotee_id SET NOT NULL;

DO $constraints$
BEGIN
  IF EXISTS (SELECT 1 FROM public.profiles WHERE devotee_id IS NULL) THEN
    RAISE EXCEPTION 'Phase A could not map every login profile to a devotee record.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.profiles'::regclass
      AND conname = 'profiles_devotee_id_fkey'
  ) THEN
    ALTER TABLE public.profiles
      ADD CONSTRAINT profiles_devotee_id_fkey
      FOREIGN KEY (devotee_id) REFERENCES public.devotees(id) ON DELETE RESTRICT;
  END IF;
END;
$constraints$;

CREATE UNIQUE INDEX IF NOT EXISTS profiles_devotee_id_uq
  ON public.profiles (devotee_id);

CREATE OR REPLACE FUNCTION public.my_sadhna_current_devotee_id()
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT p.devotee_id
  FROM public.profiles p
  WHERE p.id = auth.uid()
  LIMIT 1;
$function$;

-- Keep old Build 44 profile writes mirrored into the canonical devotee row.
-- The reverse-sync flag prevents loops when the new canonical UI updates a profile.
CREATE OR REPLACE FUNCTION public.my_sadhna_sync_profile_to_devotee()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_devotee_id uuid;
BEGIN
  -- Protect legacy profile privilege fields as well as the canonical devotee link.
  -- Normal users and scoped staff may edit permitted personal details, but only
  -- Super Admin (or a trusted service-role workflow) may change role/approval,
  -- preacher-circle, Auth email, or the profile-to-devotee identity link.
  IF TG_OP = 'UPDATE'
     AND auth.uid() IS NOT NULL
     AND NOT public.my_sadhna_is_super_admin()
     AND current_setting('my_sadhna.profile_sync', true) IS DISTINCT FROM 'on'
     AND (
       NEW.id IS DISTINCT FROM OLD.id
       OR NEW.role IS DISTINCT FROM OLD.role
       OR NEW.is_approved IS DISTINCT FROM OLD.is_approved
       OR (
         NEW.preacher_id IS DISTINCT FROM OLD.preacher_id
         AND current_setting('my_sadhna.allow_account_claim', true) IS DISTINCT FROM 'on'
       )
       OR (
         NEW.email IS DISTINCT FROM OLD.email
         AND current_setting('my_sadhna.allow_account_claim', true) IS DISTINCT FROM 'on'
       )
       OR (
         NEW.devotee_id IS DISTINCT FROM OLD.devotee_id
         AND current_setting('my_sadhna.allow_account_claim', true) IS DISTINCT FROM 'on'
       )
     ) THEN
    RAISE EXCEPTION 'Role, approval, preacher assignment, Auth email and devotee identity can only be changed by an authorized system workflow.'
      USING ERRCODE = '42501';
  END IF;

  IF current_setting('my_sadhna.profile_sync', true) = 'on' THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE'
     AND NEW.devotee_id IS DISTINCT FROM OLD.devotee_id
     AND current_setting('my_sadhna.allow_account_claim', true) IS DISTINCT FROM 'on'
     AND NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'A login can only be linked to another devotee record through the verified account-claim workflow.'
      USING ERRCODE = '42501';
  END IF;

  v_devotee_id := NEW.devotee_id;
  IF v_devotee_id IS NULL THEN
    SELECT d.id INTO v_devotee_id
    FROM public.devotees d
    WHERE d.account_user_id = NEW.id
    LIMIT 1;
    v_devotee_id := coalesce(v_devotee_id, NEW.id);
    NEW.devotee_id := v_devotee_id;
  END IF;

  INSERT INTO public.devotees (
    id, account_user_id, full_name, phone_number, contact_email, gender, age, date_of_birth,
    profession, education, address, city, state, geography_unit_id,
    preacher_circle_id, avatar_url, avatar_badge, target_rounds,
    hide_name_on_leaderboard, is_approved, created_at, updated_at
  ) VALUES (
    v_devotee_id, NEW.id, NEW.full_name, NEW.phone_number, NEW.email, NEW.gender, NEW.age,
    NEW.date_of_birth, NEW.profession, NEW.education, NEW.address, NEW.city,
    NEW.state, NEW.geography_unit_id, NEW.preacher_id, NEW.avatar_url,
    coalesce(NEW.avatar_badge, ''), coalesce(NEW.target_rounds, 16),
    coalesce(NEW.hide_name_on_leaderboard, false), coalesce(NEW.is_approved, true),
    coalesce(NEW.created_at, now()), coalesce(NEW.updated_at, now())
  )
  ON CONFLICT (id) DO UPDATE SET
    account_user_id = EXCLUDED.account_user_id,
    full_name = EXCLUDED.full_name,
    phone_number = EXCLUDED.phone_number,
    contact_email = EXCLUDED.contact_email,
    gender = EXCLUDED.gender,
    age = EXCLUDED.age,
    date_of_birth = EXCLUDED.date_of_birth,
    profession = EXCLUDED.profession,
    education = EXCLUDED.education,
    address = EXCLUDED.address,
    city = EXCLUDED.city,
    state = EXCLUDED.state,
    geography_unit_id = EXCLUDED.geography_unit_id,
    preacher_circle_id = EXCLUDED.preacher_circle_id,
    avatar_url = EXCLUDED.avatar_url,
    avatar_badge = EXCLUDED.avatar_badge,
    target_rounds = EXCLUDED.target_rounds,
    hide_name_on_leaderboard = EXCLUDED.hide_name_on_leaderboard,
    is_approved = EXCLUDED.is_approved,
    updated_at = now();

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS my_sadhna_sync_profile_to_devotee ON public.profiles;
CREATE TRIGGER my_sadhna_sync_profile_to_devotee
BEFORE INSERT OR UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_sync_profile_to_devotee();

CREATE OR REPLACE FUNCTION public.my_sadhna_sync_devotee_to_profile()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NEW.account_user_id IS NULL THEN
    RETURN NEW;
  END IF;

  PERFORM set_config('my_sadhna.profile_sync', 'on', true);
  UPDATE public.profiles p SET
    full_name = NEW.full_name,
    phone_number = NEW.phone_number,
    gender = NEW.gender,
    age = NEW.age,
    date_of_birth = NEW.date_of_birth,
    profession = NEW.profession,
    education = NEW.education,
    address = NEW.address,
    city = NEW.city,
    state = NEW.state,
    geography_unit_id = NEW.geography_unit_id,
    avatar_url = NEW.avatar_url,
    avatar_badge = NEW.avatar_badge,
    target_rounds = NEW.target_rounds,
    hide_name_on_leaderboard = NEW.hide_name_on_leaderboard,
    updated_at = now()
  WHERE p.id = NEW.account_user_id
    AND p.devotee_id = NEW.id;
  PERFORM set_config('my_sadhna.profile_sync', 'off', true);
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS my_sadhna_sync_devotee_to_profile ON public.devotees;
CREATE TRIGGER my_sadhna_sync_devotee_to_profile
AFTER UPDATE ON public.devotees
FOR EACH ROW
WHEN (
  OLD.full_name IS DISTINCT FROM NEW.full_name OR
  OLD.phone_number IS DISTINCT FROM NEW.phone_number OR
  OLD.gender IS DISTINCT FROM NEW.gender OR
  OLD.age IS DISTINCT FROM NEW.age OR
  OLD.date_of_birth IS DISTINCT FROM NEW.date_of_birth OR
  OLD.profession IS DISTINCT FROM NEW.profession OR
  OLD.education IS DISTINCT FROM NEW.education OR
  OLD.address IS DISTINCT FROM NEW.address OR
  OLD.city IS DISTINCT FROM NEW.city OR
  OLD.state IS DISTINCT FROM NEW.state OR
  OLD.geography_unit_id IS DISTINCT FROM NEW.geography_unit_id OR
  OLD.avatar_url IS DISTINCT FROM NEW.avatar_url OR
  OLD.avatar_badge IS DISTINCT FROM NEW.avatar_badge OR
  OLD.target_rounds IS DISTINCT FROM NEW.target_rounds OR
  OLD.hide_name_on_leaderboard IS DISTINCT FROM NEW.hide_name_on_leaderboard
)
EXECUTE FUNCTION public.my_sadhna_sync_devotee_to_profile();

CREATE OR REPLACE FUNCTION public.my_sadhna_guard_devotee_identity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL
     OR current_setting('request.jwt.claim.role', true) = 'service_role'
     OR current_setting('my_sadhna.allow_account_claim', true) = 'on'
     OR public.my_sadhna_is_super_admin() THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.account_user_id IS NOT NULL AND NEW.account_user_id <> auth.uid() THEN
      RAISE EXCEPTION 'Staff cannot attach another person's login to a newly created devotee.' USING ERRCODE = '42501';
    END IF;
    IF NEW.preacher_circle_id IS NOT NULL THEN
      RAISE EXCEPTION 'Preacher circles are assigned automatically by the reporting hierarchy.' USING ERRCODE = '42501';
    END IF;
    IF NEW.created_by_user_id IS NULL THEN
      NEW.created_by_user_id := auth.uid();
    ELSIF NEW.created_by_user_id <> auth.uid() THEN
      RAISE EXCEPTION 'The creator of a manually entered devotee must be the signed-in staff member.' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.devotee_code IS DISTINCT FROM OLD.devotee_code THEN
    RAISE EXCEPTION 'Permanent devotee identity fields cannot be changed.' USING ERRCODE = '42501';
  END IF;
  IF NEW.account_user_id IS DISTINCT FROM OLD.account_user_id THEN
    RAISE EXCEPTION 'Login linking must use the verified account-claim workflow.' USING ERRCODE = '42501';
  END IF;
  IF NEW.preacher_circle_id IS DISTINCT FROM OLD.preacher_circle_id
     AND current_setting('my_sadhna.allow_preacher_reassignment', true) IS DISTINCT FROM 'on' THEN
    RAISE EXCEPTION 'Preacher-circle assignment is controlled by the area reporting hierarchy.' USING ERRCODE = '42501';
  END IF;
  IF NEW.is_approved IS DISTINCT FROM OLD.is_approved
     OR NEW.is_active IS DISTINCT FROM OLD.is_active
     OR NEW.created_by_user_id IS DISTINCT FROM OLD.created_by_user_id THEN
    RAISE EXCEPTION 'Only Super Admin can change approval, active status or creator.' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS my_sadhna_guard_devotee_identity ON public.devotees;
CREATE TRIGGER my_sadhna_guard_devotee_identity
BEFORE INSERT OR UPDATE ON public.devotees
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_guard_devotee_identity();

-- -----------------------------------------------------------------------------
-- 2. FLEXIBLE ROLE AND PERMISSION CATALOGUE
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.app_roles (
  role_code text PRIMARY KEY,
  display_name text NOT NULL,
  role_kind text NOT NULL DEFAULT 'hierarchical'
    CHECK (role_kind IN ('hierarchical', 'special', 'base')),
  hierarchy_level integer NOT NULL DEFAULT 0,
  is_system_role boolean NOT NULL DEFAULT false,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.app_permissions (
  permission_code text PRIMARY KEY,
  display_name text NOT NULL,
  description text,
  is_sensitive boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.app_role_permissions (
  role_code text NOT NULL REFERENCES public.app_roles(role_code) ON DELETE CASCADE,
  permission_code text NOT NULL REFERENCES public.app_permissions(permission_code) ON DELETE CASCADE,
  granted_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (role_code, permission_code)
);

INSERT INTO public.app_roles (role_code, display_name, role_kind, hierarchy_level, is_system_role) VALUES
  ('super_admin', 'Super Admin', 'special', 1000, true),
  ('administrator', 'Administrator', 'hierarchical', 950, true),
  ('district_counsellor', 'District Counsellor', 'hierarchical', 900, true),
  ('counsellor', 'Counsellor', 'hierarchical', 800, true),
  ('sub_preacher', 'Sub-Preacher', 'hierarchical', 700, true),
  ('mentor', 'Mentor / Group Leader', 'hierarchical', 500, true),
  ('caretaker', 'Caretaker / Calling Coordinator', 'hierarchical', 300, true),
  ('devotee', 'Devotee', 'base', 0, true)
ON CONFLICT (role_code) DO NOTHING;

INSERT INTO public.app_permissions (permission_code, display_name, description, is_sensitive) VALUES
  ('devotees.view', 'View devotees', 'View devotees within assigned scope.', false),
  ('devotees.manage', 'Manage devotees', 'Create and edit devotees within assigned scope.', true),
  ('devotees.view_phone', 'View phone numbers', 'View devotee phone numbers within assigned scope.', true),
  ('devotees.view_address', 'View postal address', 'View devotee addresses within assigned scope.', true),
  ('devotees.view_email', 'View email addresses', 'View devotee email addresses within assigned scope.', true),
  ('devotees.export', 'Export devotee data', 'Export permitted devotee fields and rows.', true),
  ('sadhana.view', 'View Sadhana', 'View Sadhana within assigned scope.', false),
  ('sadhana.submit_own', 'Submit own Sadhana', 'Submit own Sadhana for today and yesterday.', false),
  ('sadhana.record_assisted', 'Record assisted Sadhana', 'Record Sadhana for assigned devotees.', true),
  ('sadhana.edit_history', 'Edit Sadhana history', 'Create or correct historical Sadhana within assigned scope.', true),
  ('sadhana.export', 'Export Sadhana', 'Export permitted Sadhana reports.', true),
  ('life_journey.view', 'View lifetime activity', 'View lifetime reading, hearing, seva and outreach records within scope.', true),
  ('life_journey.manage', 'Manage lifetime activity', 'Record or correct lifetime activity within scope.', true),
  ('followups.view', 'View follow-ups', 'View follow-ups assigned within the reporting scope.', true),
  ('followups.manage', 'Manage follow-ups', 'Create and update follow-ups within the reporting scope.', true),
  ('roles.assign_subordinates', 'Assign subordinate roles', 'Assign lower-level roles within assigned scope.', true),
  ('roles.manage_catalogue', 'Manage roles and permissions', 'Create roles and manage permission grants.', true),
  ('geography.manage', 'Manage geography', 'Manage geographic units within assigned scope.', true),
  ('catalog.manage', 'Manage books and seva catalogue', 'Approve global book and seva options.', true),
  ('announcements.create', 'Create area announcements', 'Send announcements to assigned areas/subordinate circles.', true),
  ('calendar.events.create', 'Create area calendar events', 'Create calendar events within assigned scope.', true),
  ('comments.create', 'Create private comments', 'Write private comments about assigned devotees.', true),
  ('comments.view_superior', 'View superior comments', 'View comments written by subordinate staff in the reporting tree.', true),
  ('calendar.view', 'View Vaishnava calendar', 'View cached location-specific calendar.', false),
  ('profile.manage_own', 'Manage own profile', 'Edit own permitted profile details.', false),
  ('system.full_access', 'Full system access', 'Super Admin only.', true)
ON CONFLICT (permission_code) DO NOTHING;

-- Default templates are seeded once. Super Admin can later edit role_permissions.
INSERT INTO public.app_role_permissions (role_code, permission_code)
SELECT 'super_admin', p.permission_code FROM public.app_permissions p
ON CONFLICT DO NOTHING;

INSERT INTO public.app_role_permissions (role_code, permission_code)
SELECT r.role_code, p.permission_code
FROM public.app_roles r
CROSS JOIN public.app_permissions p
WHERE r.role_code IN ('administrator','district_counsellor','counsellor','sub_preacher','mentor','caretaker')
  AND p.permission_code IN (
    'devotees.view','devotees.manage','devotees.view_phone','devotees.view_address','devotees.view_email','devotees.export',
    'sadhana.view','sadhana.record_assisted','sadhana.edit_history','sadhana.export',
    'life_journey.view','life_journey.manage','followups.view','followups.manage',
    'roles.assign_subordinates',
    'announcements.create','calendar.events.create','comments.create',
    'comments.view_superior','calendar.view','profile.manage_own'
  )
ON CONFLICT DO NOTHING;

INSERT INTO public.app_role_permissions (role_code, permission_code)
VALUES ('administrator','geography.manage')
ON CONFLICT DO NOTHING;

INSERT INTO public.app_role_permissions (role_code, permission_code) VALUES
  ('devotee','sadhana.submit_own'),
  ('devotee','calendar.view'),
  ('devotee','profile.manage_own')
ON CONFLICT DO NOTHING;

-- -----------------------------------------------------------------------------
-- 3. MULTI-ROLE / MULTI-AREA ASSIGNMENTS
--    One row = one role in one area and one place in the reporting tree.
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.devotee_role_assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  devotee_id uuid NOT NULL REFERENCES public.devotees(id) ON DELETE CASCADE,
  role_code text NOT NULL REFERENCES public.app_roles(role_code) ON DELETE RESTRICT,
  supervisor_assignment_id uuid NULL
    REFERENCES public.devotee_role_assignments(id) ON DELETE RESTRICT,
  geography_unit_id uuid NULL REFERENCES public.geographic_units(id) ON DELETE RESTRICT,
  preacher_circle_id uuid NULL REFERENCES public.preachers(id) ON DELETE RESTRICT,
  is_active boolean NOT NULL DEFAULT true,
  starts_on date NOT NULL DEFAULT current_date,
  ends_on date,
  assigned_by_user_id uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT devotee_role_assignments_ends_on_check CHECK (ends_on IS NULL OR ends_on >= starts_on)
);

-- Remove only the old auto-named geographic-scope check, preserving date validation.
DO $role_scope_constraint$
DECLARE c record;
BEGIN
  FOR c IN
    SELECT conname, pg_get_constraintdef(oid) AS definition
    FROM pg_constraint
    WHERE conrelid = 'public.devotee_role_assignments'::regclass AND contype = 'c'
  LOOP
    IF c.definition ILIKE '%geography_unit_id IS NOT NULL%'
       AND c.definition ILIKE '%preacher_circle_id IS NOT NULL%'
       AND c.definition ILIKE '%role_code%' THEN
      EXECUTE format('ALTER TABLE public.devotee_role_assignments DROP CONSTRAINT %I', c.conname);
    END IF;
  END LOOP;
END;
$role_scope_constraint$;
ALTER TABLE public.devotee_role_assignments
  VALIDATE CONSTRAINT devotee_role_assignments_ends_on_check;
-- Scope validity for custom roles is enforced by the role-kind-aware trigger below.

CREATE INDEX IF NOT EXISTS devotee_role_assignments_devotee_active_idx
  ON public.devotee_role_assignments (devotee_id, is_active, role_code);
CREATE INDEX IF NOT EXISTS devotee_role_assignments_parent_idx
  ON public.devotee_role_assignments (supervisor_assignment_id)
  WHERE supervisor_assignment_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS devotee_role_assignments_geo_idx
  ON public.devotee_role_assignments (geography_unit_id, is_active)
  WHERE geography_unit_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS devotee_role_assignments_circle_idx
  ON public.devotee_role_assignments (preacher_circle_id, is_active)
  WHERE preacher_circle_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS devotee_role_assignments_active_unique_uq
  ON public.devotee_role_assignments (
    devotee_id, role_code,
    coalesce(geography_unit_id, '00000000-0000-0000-0000-000000000000'::uuid),
    coalesce(preacher_circle_id, '00000000-0000-0000-0000-000000000000'::uuid),
    coalesce(supervisor_assignment_id, '00000000-0000-0000-0000-000000000000'::uuid)
  ) WHERE is_active = true;

-- Existing logins get a base devotee role. Existing staff/circle roles are mapped
-- into the new model while legacy profiles.role and staff_assignments remain intact.
INSERT INTO public.devotee_role_assignments (devotee_id, role_code, assigned_by_user_id)
SELECT p.devotee_id, 'devotee', p.id
FROM public.profiles p
WHERE NOT EXISTS (
  SELECT 1 FROM public.devotee_role_assignments a
  WHERE a.devotee_id = p.devotee_id AND a.role_code = 'devotee' AND a.is_active
);

INSERT INTO public.devotee_role_assignments (devotee_id, role_code, assigned_by_user_id)
SELECT p.devotee_id, 'super_admin', p.id
FROM public.profiles p
WHERE p.role::text = 'super_admin'
  AND NOT EXISTS (
    SELECT 1 FROM public.devotee_role_assignments a
    WHERE a.devotee_id = p.devotee_id AND a.role_code = 'super_admin' AND a.is_active
  );

-- Legacy preacher circles retain their exact preachers.id scope.
INSERT INTO public.devotee_role_assignments (
  devotee_id, role_code, preacher_circle_id, assigned_by_user_id
)
SELECT p.devotee_id, 'sub_preacher', p.preacher_id, p.id
FROM public.profiles p
WHERE p.role::text = 'preacher' AND p.preacher_id IS NOT NULL
  AND NOT EXISTS (
    SELECT 1 FROM public.devotee_role_assignments a
    WHERE a.devotee_id = p.devotee_id
      AND a.role_code = 'sub_preacher'
      AND a.preacher_circle_id = p.preacher_id
      AND a.is_active
  );

-- Convert the existing geography-based staff assignments without removing them.
INSERT INTO public.devotee_role_assignments (
  devotee_id, role_code, geography_unit_id, preacher_circle_id,
  is_active, starts_on, ends_on, assigned_by_user_id, notes
)
SELECT
  p.devotee_id,
  CASE sa.assignment_role
    WHEN 'district_admin' THEN 'district_counsellor'
    WHEN 'subdivision_admin' THEN 'counsellor'
    WHEN 'tehsil_admin' THEN 'counsellor'
    WHEN 'block_admin' THEN 'counsellor'
    WHEN 'town_zone_admin' THEN 'counsellor'
    WHEN 'gram_panchayat_admin' THEN 'sub_preacher'
    WHEN 'mentor' THEN 'mentor'
    WHEN 'caretaker' THEN 'caretaker'
  END,
  sa.geography_unit_id, sa.preacher_circle_id,
  sa.is_active, sa.valid_from, sa.valid_until, sa.assigned_by, sa.notes
FROM public.staff_assignments sa
JOIN public.profiles p ON p.id = sa.user_id
WHERE sa.assignment_role IN (
  'district_admin','subdivision_admin','tehsil_admin','block_admin',
  'town_zone_admin','gram_panchayat_admin','mentor','caretaker'
)
AND NOT EXISTS (
  SELECT 1 FROM public.devotee_role_assignments a
  WHERE a.devotee_id = p.devotee_id
    AND a.role_code = CASE sa.assignment_role
      WHEN 'district_admin' THEN 'district_counsellor'
      WHEN 'subdivision_admin' THEN 'counsellor'
      WHEN 'tehsil_admin' THEN 'counsellor'
      WHEN 'block_admin' THEN 'counsellor'
      WHEN 'town_zone_admin' THEN 'counsellor'
      WHEN 'gram_panchayat_admin' THEN 'sub_preacher'
      WHEN 'mentor' THEN 'mentor'
      WHEN 'caretaker' THEN 'caretaker'
    END
    AND a.geography_unit_id IS NOT DISTINCT FROM sa.geography_unit_id
    AND a.preacher_circle_id IS NOT DISTINCT FROM sa.preacher_circle_id
    AND a.is_active = sa.is_active
);

-- The legacy profile flag remains a migration bridge; the canonical assignment
-- keeps Super Admin rights after role assignments become the source of truth.
CREATE OR REPLACE FUNCTION public.my_sadhna_is_super_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT auth.uid() IS NOT NULL AND (
    EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = auth.uid() AND p.role::text = 'super_admin'
    )
    OR EXISTS (
      SELECT 1 FROM public.devotee_role_assignments a
      WHERE a.devotee_id = public.my_sadhna_current_devotee_id()
        AND a.role_code = 'super_admin'
        AND a.is_active = true
        AND a.starts_on <= current_date
        AND (a.ends_on IS NULL OR a.ends_on >= current_date)
    )
  );
$function$;

-- Every canonical devotee, including manually created no-login records, gets
-- the base devotee role automatically. This supersedes the profile-only trigger.
CREATE OR REPLACE FUNCTION public.my_sadhna_assign_base_devotee_role()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  INSERT INTO public.devotee_role_assignments (devotee_id, role_code, assigned_by_user_id)
  VALUES (NEW.id, 'devotee', coalesce(NEW.created_by_user_id, NEW.account_user_id))
  ON CONFLICT DO NOTHING;
  RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS my_sadhna_assign_new_profile_base_role ON public.profiles;
DROP TRIGGER IF EXISTS my_sadhna_assign_base_devotee_role ON public.devotees;
CREATE TRIGGER my_sadhna_assign_base_devotee_role
AFTER INSERT ON public.devotees
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_assign_base_devotee_role();

-- -----------------------------------------------------------------------------
-- 4. PERMISSION / SCOPE HELPERS
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.my_sadhna_has_permission(p_permission_code text)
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
      JOIN public.app_role_permissions rp ON rp.role_code = a.role_code
      WHERE a.devotee_id = public.my_sadhna_current_devotee_id()
        AND a.is_active = true
        AND a.starts_on <= current_date
        AND (a.ends_on IS NULL OR a.ends_on >= current_date)
        AND rp.permission_code = p_permission_code
    )
  );
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_geo_is_within(
  p_geography_unit_id uuid,
  p_parent_geography_unit_id uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  WITH RECURSIVE ancestors(id, parent_id) AS (
    SELECT gu.id, gu.parent_id
    FROM public.geographic_units gu
    WHERE gu.id = p_geography_unit_id
    UNION ALL
    SELECT parent.id, parent.parent_id
    FROM public.geographic_units parent
    JOIN ancestors child ON parent.id = child.parent_id
  )
  SELECT p_geography_unit_id IS NOT NULL
     AND p_parent_geography_unit_id IS NOT NULL
     AND EXISTS (SELECT 1 FROM ancestors WHERE id = p_parent_geography_unit_id);
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_circle_covers_geography(
  p_preacher_circle_id uuid,
  p_geography_unit_id uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT p_preacher_circle_id IS NOT NULL
     AND p_geography_unit_id IS NOT NULL
     AND EXISTS (
       SELECT 1
       FROM public.preacher_circle_geography pcg
       WHERE pcg.preacher_circle_id = p_preacher_circle_id
         AND pcg.is_active = true
         AND public.my_sadhna_geo_is_within(p_geography_unit_id, pcg.geography_unit_id)
     );
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_circle_is_within(
  p_child_preacher_circle_id uuid,
  p_parent_preacher_circle_id uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT p_child_preacher_circle_id IS NOT NULL
     AND p_parent_preacher_circle_id IS NOT NULL
     AND (
       p_child_preacher_circle_id = p_parent_preacher_circle_id
       OR (
         EXISTS (
           SELECT 1 FROM public.preacher_circle_geography child
           WHERE child.preacher_circle_id = p_child_preacher_circle_id AND child.is_active = true
         )
         AND NOT EXISTS (
           SELECT 1
           FROM public.preacher_circle_geography child
           WHERE child.preacher_circle_id = p_child_preacher_circle_id AND child.is_active = true
             AND NOT EXISTS (
               SELECT 1
               FROM public.preacher_circle_geography parent
               WHERE parent.preacher_circle_id = p_parent_preacher_circle_id
                 AND parent.is_active = true
                 AND public.my_sadhna_geo_is_within(child.geography_unit_id, parent.geography_unit_id)
             )
         )
       )
     );
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_has_geography_scope(
  p_geography_unit_id uuid,
  p_permission_code text DEFAULT 'devotees.view'
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE v_devotee_id uuid;
BEGIN
  IF auth.uid() IS NULL OR p_geography_unit_id IS NULL THEN RETURN false; END IF;
  IF public.my_sadhna_is_super_admin() THEN RETURN true; END IF;
  v_devotee_id := public.my_sadhna_current_devotee_id();
  IF v_devotee_id IS NULL THEN RETURN false; END IF;

  RETURN EXISTS (
    WITH RECURSIVE assignment_branch AS (
      SELECT a.id, a.geography_unit_id, a.preacher_circle_id
      FROM public.devotee_role_assignments a
      JOIN public.app_role_permissions rp ON rp.role_code = a.role_code
      WHERE a.devotee_id = v_devotee_id
        AND a.is_active = true
        AND a.starts_on <= current_date
        AND (a.ends_on IS NULL OR a.ends_on >= current_date)
        AND (a.geography_unit_id IS NOT NULL OR a.preacher_circle_id IS NOT NULL)
        AND rp.permission_code = p_permission_code
      UNION ALL
      SELECT child.id, child.geography_unit_id, child.preacher_circle_id
      FROM public.devotee_role_assignments child
      JOIN assignment_branch parent ON child.supervisor_assignment_id = parent.id
      WHERE child.is_active = true
        AND child.starts_on <= current_date
        AND (child.ends_on IS NULL OR child.ends_on >= current_date)
        AND (child.geography_unit_id IS NOT NULL OR child.preacher_circle_id IS NOT NULL)
    )
    SELECT 1
    FROM assignment_branch a
    WHERE (a.geography_unit_id IS NULL OR public.my_sadhna_geo_is_within(p_geography_unit_id, a.geography_unit_id))
      AND (a.preacher_circle_id IS NULL OR public.my_sadhna_circle_covers_geography(a.preacher_circle_id, p_geography_unit_id))
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_can_access_devotee(
  p_target_devotee_id uuid,
  p_permission_code text DEFAULT 'devotees.view'
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_current_devotee_id uuid;
  v_target_geo uuid;
  v_target_circle uuid;
BEGIN
  IF auth.uid() IS NULL OR p_target_devotee_id IS NULL THEN RETURN false; END IF;
  v_current_devotee_id := public.my_sadhna_current_devotee_id();
  IF p_target_devotee_id = v_current_devotee_id THEN
    RETURN p_permission_code IN ('devotees.view', 'sadhana.view');
  END IF;
  IF public.my_sadhna_is_super_admin() THEN RETURN true; END IF;

  SELECT d.geography_unit_id, d.preacher_circle_id
    INTO v_target_geo, v_target_circle
  FROM public.devotees d
  WHERE d.id = p_target_devotee_id AND d.is_active = true;
  IF NOT FOUND THEN RETURN false; END IF;

  RETURN EXISTS (
    WITH RECURSIVE assignment_branch AS (
      SELECT a.id, a.geography_unit_id, a.preacher_circle_id
      FROM public.devotee_role_assignments a
      JOIN public.app_role_permissions rp ON rp.role_code = a.role_code
      WHERE a.devotee_id = v_current_devotee_id
        AND a.is_active = true
        AND a.starts_on <= current_date
        AND (a.ends_on IS NULL OR a.ends_on >= current_date)
        AND (a.geography_unit_id IS NOT NULL OR a.preacher_circle_id IS NOT NULL)
        AND rp.permission_code = p_permission_code
      UNION ALL
      SELECT child.id, child.geography_unit_id, child.preacher_circle_id
      FROM public.devotee_role_assignments child
      JOIN assignment_branch parent ON child.supervisor_assignment_id = parent.id
      WHERE child.is_active = true
        AND child.starts_on <= current_date
        AND (child.ends_on IS NULL OR child.ends_on >= current_date)
        AND (child.geography_unit_id IS NOT NULL OR child.preacher_circle_id IS NOT NULL)
    )
    SELECT 1 FROM assignment_branch a
    WHERE (a.geography_unit_id IS NULL OR public.my_sadhna_geo_is_within(v_target_geo, a.geography_unit_id))
      AND (
        a.preacher_circle_id IS NULL
        OR (v_target_circle = a.preacher_circle_id)
        OR public.my_sadhna_circle_covers_geography(a.preacher_circle_id, v_target_geo)
      )
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_can_view_devotee(p_target_devotee_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT public.my_sadhna_can_access_devotee(p_target_devotee_id, 'devotees.view');
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_can_manage_devotee(p_target_devotee_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT public.my_sadhna_can_access_devotee(p_target_devotee_id, 'devotees.manage');
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_can_record_sadhana(p_target_devotee_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT public.my_sadhna_can_access_devotee(p_target_devotee_id, 'sadhana.record_assisted');
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_is_superior_of(p_staff_devotee_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  -- The base 'devotee' assignment may have no area of its own: it inherits
  -- scope from supervisor_assignment_id. Include those leaf assignments so
  -- authors' superior chain remains visible for login-free devotees as well.
  WITH RECURSIVE assignment_branch(id, devotee_id) AS (
    SELECT a.id, a.devotee_id
    FROM public.devotee_role_assignments a
    JOIN public.app_roles root_role ON root_role.role_code = a.role_code
    WHERE a.devotee_id = public.my_sadhna_current_devotee_id()
      AND root_role.role_kind = 'hierarchical'
      AND (a.geography_unit_id IS NOT NULL OR a.preacher_circle_id IS NOT NULL)
      AND a.is_active = true
      AND a.starts_on <= current_date
      AND (a.ends_on IS NULL OR a.ends_on >= current_date)
    UNION ALL
    SELECT child.id, child.devotee_id
    FROM public.devotee_role_assignments child
    JOIN assignment_branch parent ON child.supervisor_assignment_id = parent.id
    WHERE child.is_active = true
      AND child.starts_on <= current_date
      AND (child.ends_on IS NULL OR child.ends_on >= current_date)
  )
  SELECT public.my_sadhna_is_super_admin()
    OR (
      public.my_sadhna_has_permission('comments.view_superior')
      AND EXISTS (SELECT 1 FROM assignment_branch WHERE devotee_id = p_staff_devotee_id
                  AND devotee_id <> public.my_sadhna_current_devotee_id())
    );
$function$;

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
  v_child_circle_has_coverage boolean;
BEGIN
  IF auth.uid() IS NULL THEN RETURN false; END IF;
  IF public.my_sadhna_is_super_admin() THEN RETURN true; END IF;
  IF NOT public.my_sadhna_has_permission('roles.assign_subordinates') THEN RETURN false; END IF;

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
  IF NOT FOUND THEN RETURN false; END IF;

  SELECT hierarchy_level, role_kind
    INTO v_child_level, v_child_kind
  FROM public.app_roles
  WHERE role_code = p_role_code AND is_active = true;
  IF v_child_level IS NULL OR v_child_level >= v_parent_level THEN RETURN false; END IF;

  -- A base devotee assignment may inherit its area from the supervisor row.
  -- The INSERT policy separately verifies that the target devotee is inside
  -- the caller's scope with my_sadhna_can_manage_devotee(devotee_id).
  IF p_geography_unit_id IS NULL AND p_preacher_circle_id IS NULL THEN
    RETURN v_child_kind = 'base' AND p_supervisor_assignment_id IS NOT NULL;
  END IF;

  -- A child geographic scope must fit both parent geographic and circle limits.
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

  -- A child preacher circle must have mapped coverage, and every mapped unit
  -- must fit every geographic/circle limit held by the supervisor.
  IF p_preacher_circle_id IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1 FROM public.preacher_circle_geography pcg
      WHERE pcg.preacher_circle_id = p_preacher_circle_id AND pcg.is_active = true
    ) INTO v_child_circle_has_coverage;
    IF NOT v_child_circle_has_coverage THEN RETURN false; END IF;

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

    IF p_geography_unit_id IS NOT NULL
       AND NOT public.my_sadhna_circle_covers_geography(p_preacher_circle_id, p_geography_unit_id) THEN
      RETURN false;
    END IF;
  END IF;

  RETURN true;
END;
$function$;

-- Upgrade the legacy profile-scope helper so existing Build 44 queries use the
-- canonical devotee scope and still work for login-backed devotees.
CREATE OR REPLACE FUNCTION public.my_sadhna_can_view_profile(p_target_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT CASE
    WHEN p_target_user_id = auth.uid() THEN true
    ELSE EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = p_target_user_id
        AND public.my_sadhna_can_access_devotee(p.devotee_id, 'devotees.view_phone')
        AND public.my_sadhna_can_access_devotee(p.devotee_id, 'devotees.view_address')
        AND public.my_sadhna_can_access_devotee(p.devotee_id, 'devotees.view_email')
    )
  END;
$function$;

-- Contact fields are not granted by direct table SELECT. This RPC returns each
-- sensitive field only when its corresponding permission is present.
CREATE OR REPLACE FUNCTION public.my_sadhna_get_devotee_contact(p_target_devotee_id uuid)
RETURNS TABLE (
  devotee_id uuid,
  full_name text,
  phone_number text,
  contact_email text,
  address text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_self boolean := p_target_devotee_id = public.my_sadhna_current_devotee_id();
BEGIN
  IF auth.uid() IS NULL OR NOT (
    v_self
    OR public.my_sadhna_can_access_devotee(p_target_devotee_id, 'devotees.view_phone')
    OR public.my_sadhna_can_access_devotee(p_target_devotee_id, 'devotees.view_email')
    OR public.my_sadhna_can_access_devotee(p_target_devotee_id, 'devotees.view_address')
    OR public.my_sadhna_is_super_admin()
  ) THEN
    RAISE EXCEPTION 'You do not have permission to view this devotee contact record.' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    d.id,
    d.full_name,
    CASE WHEN v_self OR public.my_sadhna_can_access_devotee(d.id, 'devotees.view_phone')
         OR public.my_sadhna_is_super_admin() THEN d.phone_number ELSE NULL END,
    CASE WHEN v_self OR public.my_sadhna_can_access_devotee(d.id, 'devotees.view_email')
         OR public.my_sadhna_is_super_admin() THEN d.contact_email ELSE NULL END,
    CASE WHEN v_self OR public.my_sadhna_can_access_devotee(d.id, 'devotees.view_address')
         OR public.my_sadhna_is_super_admin() THEN d.address ELSE NULL END
  FROM public.devotees d
  WHERE d.id = p_target_devotee_id AND d.is_active = true;
END;
$function$;

-- -----------------------------------------------------------------------------
-- 5. RLS FOR IDENTITY AND ROLE CONFIGURATION
-- -----------------------------------------------------------------------------
ALTER TABLE public.devotees ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_role_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.devotee_role_assignments ENABLE ROW LEVEL SECURITY;

DO $drop_policies$
DECLARE pol record;
BEGIN
  FOR pol IN
    SELECT schemaname, tablename, policyname
    FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename IN ('devotees','app_roles','app_permissions','app_role_permissions','devotee_role_assignments')
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON %I.%I', pol.policyname, pol.schemaname, pol.tablename);
  END LOOP;
END;
$drop_policies$;

CREATE POLICY my_sadhna_devotees_read_scoped
ON public.devotees FOR SELECT TO authenticated
USING (id = public.my_sadhna_current_devotee_id() OR public.my_sadhna_can_view_devotee(id));

CREATE POLICY my_sadhna_devotees_insert_scoped
ON public.devotees FOR INSERT TO authenticated
WITH CHECK (
  public.my_sadhna_is_super_admin()
  OR (
    created_by_user_id = auth.uid()
    AND geography_unit_id IS NOT NULL
    AND EXISTS (SELECT 1 FROM public.geographic_units gu WHERE gu.id = geography_unit_id AND gu.is_active = true)
    AND public.my_sadhna_has_geography_scope(geography_unit_id, 'devotees.manage')
  )
);

CREATE POLICY my_sadhna_devotees_update_scoped
ON public.devotees FOR UPDATE TO authenticated
USING (id = public.my_sadhna_current_devotee_id() OR public.my_sadhna_can_manage_devotee(id))
WITH CHECK (
  public.my_sadhna_is_super_admin()
  OR (
    id = public.my_sadhna_current_devotee_id()
    AND (geography_unit_id IS NULL OR EXISTS (
      SELECT 1 FROM public.geographic_units gu
      WHERE gu.id = geography_unit_id AND gu.is_active = true
    ))
  )
  OR (
    public.my_sadhna_can_manage_devotee(id)
    AND (geography_unit_id IS NULL OR public.my_sadhna_has_geography_scope(geography_unit_id, 'devotees.manage'))
  )
);

CREATE POLICY my_sadhna_devotees_delete_super_admin
ON public.devotees FOR DELETE TO authenticated
USING (public.my_sadhna_is_super_admin());

CREATE POLICY my_sadhna_app_roles_read
ON public.app_roles FOR SELECT TO authenticated
USING (public.my_sadhna_is_super_admin() OR public.my_sadhna_has_permission('roles.assign_subordinates'));
CREATE POLICY my_sadhna_app_roles_manage
ON public.app_roles FOR ALL TO authenticated
USING (public.my_sadhna_is_super_admin())
WITH CHECK (public.my_sadhna_is_super_admin());

CREATE POLICY my_sadhna_app_permissions_read
ON public.app_permissions FOR SELECT TO authenticated USING (public.my_sadhna_is_super_admin());
CREATE POLICY my_sadhna_app_permissions_manage
ON public.app_permissions FOR ALL TO authenticated
USING (public.my_sadhna_is_super_admin())
WITH CHECK (public.my_sadhna_is_super_admin());

CREATE POLICY my_sadhna_role_permissions_read
ON public.app_role_permissions FOR SELECT TO authenticated USING (public.my_sadhna_is_super_admin());
CREATE POLICY my_sadhna_role_permissions_manage
ON public.app_role_permissions FOR ALL TO authenticated
USING (public.my_sadhna_is_super_admin())
WITH CHECK (public.my_sadhna_is_super_admin());

CREATE POLICY my_sadhna_role_assignments_read_scoped
ON public.devotee_role_assignments FOR SELECT TO authenticated
USING (
  devotee_id = public.my_sadhna_current_devotee_id()
  OR public.my_sadhna_can_view_devotee(devotee_id)
  OR public.my_sadhna_is_super_admin()
);
CREATE POLICY my_sadhna_role_assignments_insert_scoped
ON public.devotee_role_assignments FOR INSERT TO authenticated
WITH CHECK (
  (public.my_sadhna_is_super_admin())
  OR (
    assigned_by_user_id = auth.uid()
    AND devotee_id <> public.my_sadhna_current_devotee_id()
    AND public.my_sadhna_can_manage_devotee(devotee_id)
    AND public.my_sadhna_can_assign_role(role_code, geography_unit_id, preacher_circle_id, supervisor_assignment_id)
  )
);
CREATE POLICY my_sadhna_role_assignments_update_scoped
ON public.devotee_role_assignments FOR UPDATE TO authenticated
USING (
  public.my_sadhna_is_super_admin()
  OR (
    public.my_sadhna_has_permission('roles.assign_subordinates')
    AND public.my_sadhna_can_manage_devotee(devotee_id)
  )
)
WITH CHECK (
  public.my_sadhna_is_super_admin()
  OR (
    public.my_sadhna_has_permission('roles.assign_subordinates')
    AND public.my_sadhna_can_manage_devotee(devotee_id)
    AND public.my_sadhna_can_assign_role(role_code, geography_unit_id, preacher_circle_id, supervisor_assignment_id)
  )
);
CREATE POLICY my_sadhna_role_assignments_delete_super_admin
ON public.devotee_role_assignments FOR DELETE TO authenticated
USING (public.my_sadhna_is_super_admin());

-- Validate that a reporting tree cannot contain cycles or assign upward/equal rank.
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
BEGIN
  SELECT role_kind INTO v_role_kind FROM public.app_roles WHERE role_code = NEW.role_code AND is_active = true;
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
      RAISE EXCEPTION 'Only Super Admin can change role identity, scope, start date or reactivate assignments. A superior may shorten or deactivate an assignment within their scope.' USING ERRCODE = '42501';
    END IF;

    -- The automatically-created base devotee assignment may be attached or
    -- reassigned to a valid superior assignment by staff who manage that devotee.
    -- Other reporting-tree links remain Super Admin controlled.
    IF NEW.supervisor_assignment_id IS DISTINCT FROM OLD.supervisor_assignment_id
       AND (
         NEW.role_code <> 'devotee'
         OR NEW.supervisor_assignment_id IS NULL
         OR NOT public.my_sadhna_can_assign_role(
           NEW.role_code, NEW.geography_unit_id, NEW.preacher_circle_id,
           NEW.supervisor_assignment_id
         )
       ) THEN
      RAISE EXCEPTION 'Only a valid superior within the devotee area can attach or reassign the base devotee reporting link.' USING ERRCODE = '42501';
    END IF;
  END IF;
  IF NEW.supervisor_assignment_id IS NOT NULL THEN
    IF NEW.supervisor_assignment_id = NEW.id THEN
      RAISE EXCEPTION 'A role assignment cannot supervise itself.' USING ERRCODE = '23514';
    END IF;
    IF EXISTS (
      WITH RECURSIVE ancestors(id, supervisor_assignment_id) AS (
        SELECT a.id, a.supervisor_assignment_id
        FROM public.devotee_role_assignments a
        WHERE a.id = NEW.supervisor_assignment_id
        UNION ALL
        SELECT parent.id, parent.supervisor_assignment_id
        FROM public.devotee_role_assignments parent
        JOIN ancestors child ON parent.id = child.supervisor_assignment_id
      )
      SELECT 1 FROM ancestors WHERE id = NEW.id
    ) THEN
      RAISE EXCEPTION 'This assignment would create a reporting hierarchy cycle.' USING ERRCODE = '23514';
    END IF;
    SELECT r.hierarchy_level, r.role_kind
      INTO v_parent_level, v_parent_kind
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

DROP TRIGGER IF EXISTS my_sadhna_validate_role_assignment ON public.devotee_role_assignments;
CREATE TRIGGER my_sadhna_validate_role_assignment
BEFORE INSERT OR UPDATE ON public.devotee_role_assignments
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_validate_role_assignment();

-- -----------------------------------------------------------------------------
-- 6. D1 PRIVATE DONATION MANAGER, PURPOSE CATALOGUE AND AREA ASSOCIATION
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.donation_manager_assignment (
  singleton_id smallint PRIMARY KEY DEFAULT 1 CHECK (singleton_id = 1),
  devotee_id uuid NOT NULL REFERENCES public.devotees(id) ON DELETE RESTRICT,
  assigned_by_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  assigned_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.donation_purposes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  purpose_name text NOT NULL UNIQUE,
  is_active boolean NOT NULL DEFAULT true,
  created_by_user_id uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.donation_purposes (purpose_name) VALUES
  ('Nitya Seva'), ('General'), ('Annadaan'), ('Life Membership'), ('Festival'), ('Other')
ON CONFLICT (purpose_name) DO NOTHING;

ALTER TABLE public.devotee_donations
  ADD COLUMN IF NOT EXISTS primary_geography_unit_id uuid NULL,
  ADD COLUMN IF NOT EXISTS detail_geography_unit_id uuid NULL,
  ADD COLUMN IF NOT EXISTS preacher_circle_id uuid NULL;
ALTER TABLE public.devotee_donations ALTER COLUMN purpose SET DEFAULT 'General';

DO $donation_fk$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.devotee_donations'::regclass
      AND conname = 'devotee_donations_primary_geography_unit_fkey'
  ) THEN
    ALTER TABLE public.devotee_donations
      ADD CONSTRAINT devotee_donations_primary_geography_unit_fkey
      FOREIGN KEY (primary_geography_unit_id) REFERENCES public.geographic_units(id) ON DELETE RESTRICT;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.devotee_donations'::regclass
      AND conname = 'devotee_donations_detail_geography_unit_fkey'
  ) THEN
    ALTER TABLE public.devotee_donations
      ADD CONSTRAINT devotee_donations_detail_geography_unit_fkey
      FOREIGN KEY (detail_geography_unit_id) REFERENCES public.geographic_units(id) ON DELETE RESTRICT;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.devotee_donations'::regclass
      AND conname = 'devotee_donations_preacher_circle_fkey'
  ) THEN
    ALTER TABLE public.devotee_donations
      ADD CONSTRAINT devotee_donations_preacher_circle_fkey
      FOREIGN KEY (preacher_circle_id) REFERENCES public.preachers(id) ON DELETE SET NULL;
  END IF;
END;
$donation_fk$;

ALTER TABLE public.devotee_donations ALTER COLUMN devotee_id DROP NOT NULL;

-- Replace only the donor FK; anonymous contributions are represented by NULL.
DO $donor_fk$
DECLARE c record;
BEGIN
  FOR c IN
    SELECT conname
    FROM pg_constraint
    WHERE conrelid = 'public.devotee_donations'::regclass
      AND contype = 'f'
      AND pg_get_constraintdef(oid) ILIKE 'FOREIGN KEY (devotee_id) REFERENCES profiles(id)%'
  LOOP
    EXECUTE format('ALTER TABLE public.devotee_donations DROP CONSTRAINT %I', c.conname);
  END LOOP;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.devotee_donations'::regclass
      AND conname = 'devotee_donations_devotee_id_fkey'
  ) THEN
    ALTER TABLE public.devotee_donations
      ADD CONSTRAINT devotee_donations_devotee_id_fkey
      FOREIGN KEY (devotee_id) REFERENCES public.devotees(id) ON DELETE SET NULL;
  END IF;
END;
$donor_fk$;

CREATE OR REPLACE FUNCTION public.my_sadhna_can_manage_donations()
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
      FROM public.donation_manager_assignment dma
      JOIN public.devotees d ON d.id = dma.devotee_id
      WHERE dma.singleton_id = 1
        AND d.account_user_id = auth.uid()
        AND d.is_active = true
    )
  );
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_validate_donation_manager()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.devotees d
    JOIN auth.users u ON u.id = d.account_user_id
    WHERE d.id = NEW.devotee_id
      AND d.account_user_id IS NOT NULL
      AND d.is_active = true
      AND u.email_confirmed_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'The Donation Manager must be an active devotee with a verified login account.' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS my_sadhna_validate_donation_manager ON public.donation_manager_assignment;
CREATE TRIGGER my_sadhna_validate_donation_manager
BEFORE INSERT OR UPDATE ON public.donation_manager_assignment
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_validate_donation_manager();

CREATE OR REPLACE FUNCTION public.my_sadhna_validate_donation_entry()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_primary_active boolean;
  v_primary_type text;
  v_donor_circle uuid;
BEGIN
  IF NEW.devotee_id IS NOT NULL THEN
    SELECT preacher_circle_id INTO v_donor_circle FROM public.devotees WHERE id = NEW.devotee_id;
    IF NEW.preacher_circle_id IS NULL THEN NEW.preacher_circle_id := v_donor_circle; END IF;
  END IF;
  IF TG_OP = 'INSERT' AND NEW.primary_geography_unit_id IS NULL THEN
    RAISE EXCEPTION 'Select the mandatory city/district area for this donation.' USING ERRCODE = '23514';
  END IF;
  IF TG_OP = 'UPDATE' AND OLD.primary_geography_unit_id IS NOT NULL
     AND NEW.primary_geography_unit_id IS NULL THEN
    RAISE EXCEPTION 'The primary donation area cannot be cleared.' USING ERRCODE = '23514';
  END IF;
  IF NEW.primary_geography_unit_id IS NOT NULL THEN
    SELECT is_active, unit_type INTO v_primary_active, v_primary_type
    FROM public.geographic_units WHERE id = NEW.primary_geography_unit_id;
    IF coalesce(v_primary_active, false) = false THEN
      RAISE EXCEPTION 'Select an active primary geographic area.' USING ERRCODE = '23503';
    END IF;
    IF v_primary_type NOT IN ('district','subdivision','tehsil','urban_local_body','town_zone') THEN
      RAISE EXCEPTION 'The primary donation area must be a district, subdivision, tehsil, town or urban local body.' USING ERRCODE = '23514';
    END IF;
  END IF;
  IF NEW.detail_geography_unit_id IS NOT NULL AND NOT EXISTS (
    WITH RECURSIVE descendants(id) AS (
      SELECT gu.id FROM public.geographic_units gu WHERE gu.parent_id = NEW.primary_geography_unit_id
      UNION ALL
      SELECT child.id FROM public.geographic_units child
      JOIN descendants d ON child.parent_id = d.id
    )
    SELECT 1 FROM descendants WHERE id = NEW.detail_geography_unit_id
  ) THEN
    RAISE EXCEPTION 'The detailed donation area must be inside the selected primary area.' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS my_sadhna_validate_donation_entry ON public.devotee_donations;
CREATE TRIGGER my_sadhna_validate_donation_entry
BEFORE INSERT OR UPDATE ON public.devotee_donations
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_validate_donation_entry();

CREATE OR REPLACE FUNCTION public.my_sadhna_search_donation_devotees(p_query text DEFAULT NULL)
RETURNS TABLE (
  devotee_id uuid,
  devotee_code text,
  full_name text,
  city text,
  geography_unit_id uuid,
  preacher_circle_id uuid
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE v_query text := nullif(btrim(coalesce(p_query, '')), '');
BEGIN
  IF NOT public.my_sadhna_can_manage_donations() THEN
    RAISE EXCEPTION 'Only the Donation Manager or Super Admin can search donor identities.' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
  SELECT d.id, d.devotee_code, d.full_name, d.city, d.geography_unit_id, d.preacher_circle_id
  FROM public.devotees d
  WHERE d.is_active = true
    AND (
      v_query IS NULL
      OR d.full_name ILIKE '%' || v_query || '%'
      OR d.devotee_code ILIKE '%' || v_query || '%'
    )
  ORDER BY d.full_name
  LIMIT 50;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_capture_donation_purpose()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  NEW.purpose := coalesce(nullif(btrim(NEW.purpose), ''), 'General');
  INSERT INTO public.donation_purposes (purpose_name, created_by_user_id)
  VALUES (NEW.purpose, auth.uid())
  ON CONFLICT (purpose_name) DO NOTHING;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS my_sadhna_capture_donation_purpose ON public.devotee_donations;
CREATE TRIGGER my_sadhna_capture_donation_purpose
BEFORE INSERT OR UPDATE OF purpose ON public.devotee_donations
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_capture_donation_purpose();

ALTER TABLE public.donation_manager_assignment ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.donation_purposes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.devotee_donations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.devotee_donations FROM PUBLIC, anon;

DO $drop_donation_policies$
DECLARE pol record;
BEGIN
  FOR pol IN
    SELECT schemaname, tablename, policyname
    FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename IN ('devotee_donations','donation_manager_assignment','donation_purposes')
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON %I.%I', pol.policyname, pol.schemaname, pol.tablename);
  END LOOP;
END;
$drop_donation_policies$;

-- No own-donation SELECT: only Super Admin and the single private manager can see it.
CREATE POLICY my_sadhna_donations_d1_select
ON public.devotee_donations FOR SELECT TO authenticated
USING (public.my_sadhna_can_manage_donations());
CREATE POLICY my_sadhna_donations_d1_insert
ON public.devotee_donations FOR INSERT TO authenticated
WITH CHECK (public.my_sadhna_can_manage_donations() AND recorded_by = auth.uid());
CREATE POLICY my_sadhna_donations_d1_update
ON public.devotee_donations FOR UPDATE TO authenticated
USING (public.my_sadhna_can_manage_donations())
WITH CHECK (public.my_sadhna_can_manage_donations());

CREATE POLICY my_sadhna_donation_manager_super_admin
ON public.donation_manager_assignment FOR ALL TO authenticated
USING (public.my_sadhna_is_super_admin())
WITH CHECK (public.my_sadhna_is_super_admin());

CREATE POLICY my_sadhna_donation_purposes_manager_read
ON public.donation_purposes FOR SELECT TO authenticated
USING (public.my_sadhna_can_manage_donations());
CREATE POLICY my_sadhna_donation_purposes_manager_insert
ON public.donation_purposes FOR INSERT TO authenticated
WITH CHECK (public.my_sadhna_can_manage_donations());
CREATE POLICY my_sadhna_donation_purposes_manager_update
ON public.donation_purposes FOR UPDATE TO authenticated
USING (public.my_sadhna_can_manage_donations())
WITH CHECK (public.my_sadhna_can_manage_donations());

-- -----------------------------------------------------------------------------
-- 7. REPOINT LIFETIME RECORD FOREIGN KEYS TO DEVOTEES (IDs remain unchanged).
-- -----------------------------------------------------------------------------
DO $life_fks$
DECLARE t text; c record;
BEGIN
  FOREACH t IN ARRAY ARRAY['devotee_activity_records','devotee_followups','counselor_notes'] LOOP
    IF to_regclass('public.' || t) IS NOT NULL THEN
      FOR c IN
        SELECT conname
        FROM pg_constraint
        WHERE conrelid = to_regclass('public.' || t)
          AND contype = 'f'
          AND pg_get_constraintdef(oid) ILIKE 'FOREIGN KEY (devotee_id) REFERENCES profiles(id)%'
      LOOP
        EXECUTE format('ALTER TABLE public.%I DROP CONSTRAINT %I', t, c.conname);
      END LOOP;
      IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = to_regclass('public.' || t)
          AND conname = t || '_devotee_id_canonical_fkey'
      ) THEN
        EXECUTE format(
          'ALTER TABLE public.%I ADD CONSTRAINT %I FOREIGN KEY (devotee_id) REFERENCES public.devotees(id) ON DELETE RESTRICT',
          t, t || '_devotee_id_canonical_fkey'
        );
      END IF;
    END IF;
  END LOOP;
END;
$life_fks$;

-- -----------------------------------------------------------------------------
-- 8. S A D H A N A — LOGIN AND LOGIN-FREE DEVOTEES SHARE ONE DAILY TABLE
-- -----------------------------------------------------------------------------
ALTER TABLE public.sadhana_entries
  ADD COLUMN IF NOT EXISTS devotee_id uuid NULL,
  ADD COLUMN IF NOT EXISTS recorded_by uuid NULL,
  ADD COLUMN IF NOT EXISTS modified_by uuid NULL,
  ADD COLUMN IF NOT EXISTS entry_source text NOT NULL DEFAULT 'self',
  ADD COLUMN IF NOT EXISTS seva_minutes integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS seva_sp numeric(12,2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS wake_up_time_recorded boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS bed_time_recorded boolean NOT NULL DEFAULT true;

UPDATE public.sadhana_entries se
SET devotee_id = p.devotee_id,
    recorded_by = coalesce(se.recorded_by, se.user_id),
    modified_by = coalesce(se.modified_by, se.user_id)
FROM public.profiles p
WHERE p.id = se.user_id
  AND (se.devotee_id IS NULL OR se.recorded_by IS NULL OR se.modified_by IS NULL);

ALTER TABLE public.sadhana_entries ALTER COLUMN user_id DROP NOT NULL;

DO $sadhana_constraints$
BEGIN
  IF EXISTS (SELECT 1 FROM public.sadhana_entries WHERE devotee_id IS NULL) THEN
    RAISE EXCEPTION 'Phase A could not map all existing Sadhana rows to a devotee. Review user_id/profile mapping.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.sadhana_entries'::regclass
      AND conname = 'sadhana_entries_devotee_id_fkey'
  ) THEN
    ALTER TABLE public.sadhana_entries
      ADD CONSTRAINT sadhana_entries_devotee_id_fkey
      FOREIGN KEY (devotee_id) REFERENCES public.devotees(id) ON DELETE RESTRICT;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.sadhana_entries'::regclass
      AND conname = 'sadhana_entries_entry_source_check'
  ) THEN
    ALTER TABLE public.sadhana_entries
      ADD CONSTRAINT sadhana_entries_entry_source_check
      CHECK (entry_source IN ('self','assisted','bulk','import','admin_correction'));
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.sadhana_entries'::regclass
      AND conname = 'sadhana_entries_seva_minutes_check'
  ) THEN
    ALTER TABLE public.sadhana_entries
      ADD CONSTRAINT sadhana_entries_seva_minutes_check CHECK (seva_minutes >= 0);
  END IF;
END;
$sadhana_constraints$;

DO $sadhana_actor_fks$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public.sadhana_entries'::regclass AND conname='sadhana_entries_recorded_by_fkey') THEN
    ALTER TABLE public.sadhana_entries ADD CONSTRAINT sadhana_entries_recorded_by_fkey
      FOREIGN KEY (recorded_by) REFERENCES auth.users(id) ON DELETE SET NULL;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public.sadhana_entries'::regclass AND conname='sadhana_entries_modified_by_fkey') THEN
    ALTER TABLE public.sadhana_entries ADD CONSTRAINT sadhana_entries_modified_by_fkey
      FOREIGN KEY (modified_by) REFERENCES auth.users(id) ON DELETE SET NULL;
  END IF;
END;
$sadhana_actor_fks$;

CREATE UNIQUE INDEX IF NOT EXISTS sadhana_entries_devotee_date_uq
  ON public.sadhana_entries (devotee_id, entry_date);
CREATE INDEX IF NOT EXISTS sadhana_entries_devotee_date_desc_idx
  ON public.sadhana_entries (devotee_id, entry_date DESC);

-- Scoring parameters are configurable by Super Admin. The initial seva rate
-- matches the app's current reading-rate convention: 25 SP per 30 minutes.
CREATE TABLE IF NOT EXISTS public.sadhana_scoring_rules (
  rule_code text PRIMARY KEY,
  display_name text NOT NULL,
  points_per_unit numeric(12,2) NOT NULL CHECK (points_per_unit >= 0),
  unit_minutes integer NOT NULL CHECK (unit_minutes > 0),
  is_active boolean NOT NULL DEFAULT true,
  updated_by_user_id uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO public.sadhana_scoring_rules (rule_code, display_name, points_per_unit, unit_minutes)
VALUES ('seva_duration', 'Seva duration', 25.00, 30)
ON CONFLICT (rule_code) DO NOTHING;
ALTER TABLE public.sadhana_scoring_rules ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS my_sadhna_scoring_rules_read ON public.sadhana_scoring_rules;
DROP POLICY IF EXISTS my_sadhna_scoring_rules_super_admin_manage ON public.sadhana_scoring_rules;
CREATE POLICY my_sadhna_scoring_rules_read
ON public.sadhana_scoring_rules FOR SELECT TO authenticated USING (true);
CREATE POLICY my_sadhna_scoring_rules_super_admin_manage
ON public.sadhana_scoring_rules FOR ALL TO authenticated
USING (public.my_sadhna_is_super_admin())
WITH CHECK (public.my_sadhna_is_super_admin());

CREATE OR REPLACE FUNCTION public.calculate_sadhana_sp()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_japa_sp numeric(12,2) := 0;
  v_reading_sp numeric(12,2) := 0;
  v_hearing_sp numeric(12,2) := 0;
  v_shloka_sp numeric(12,2) := 0;
  v_seva_sp numeric(12,2) := 0;
  v_seva_points numeric(12,2) := 25;
  v_seva_unit integer := 30;
BEGIN
  IF coalesce(NEW.wake_up_time_recorded, true)
     AND coalesce(NEW.chanting_rounds, 0) >= 16
     AND NEW.wake_up_time <= '04:30:00'::time THEN
    v_japa_sp := 100.00;
  ELSE
    v_japa_sp := LEAST(coalesce(NEW.chanting_rounds, 0) * 4.375, 70.00);
  END IF;

  v_reading_sp := (coalesce(NEW.sp_book_reading_minutes, 0) / 30.0) * 25.00;
  v_hearing_sp := ((coalesce(NEW.sp_lecture_hearing_minutes, 0) + coalesce(NEW.other_hearing_minutes, 0)) / 30.0) * 25.00;
  v_shloka_sp := coalesce(NEW.shlokas_memorized, 0) * 50.00;

  SELECT points_per_unit, unit_minutes
    INTO v_seva_points, v_seva_unit
  FROM public.sadhana_scoring_rules
  WHERE rule_code = 'seva_duration' AND is_active = true;
  v_seva_points := coalesce(v_seva_points, 25.00);
  v_seva_unit := greatest(coalesce(v_seva_unit, 30), 1);
  v_seva_sp := (coalesce(NEW.seva_minutes, 0)::numeric / v_seva_unit) * v_seva_points;

  NEW.seva_sp := round(v_seva_sp, 2);
  NEW.calculated_score := round(v_japa_sp + v_reading_sp + v_hearing_sp + v_shloka_sp + v_seva_sp, 2);
  NEW.last_modified_timestamp := timezone('utc'::text, now());
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_sync_sadhana_identity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE v_account_user_id uuid;
BEGIN
  IF NEW.devotee_id IS NULL AND NEW.user_id IS NOT NULL THEN
    SELECT p.devotee_id INTO NEW.devotee_id
    FROM public.profiles p WHERE p.id = NEW.user_id;
  END IF;
  IF NEW.devotee_id IS NULL THEN
    RAISE EXCEPTION 'A Sadhana entry must belong to a devotee.' USING ERRCODE = '23502';
  END IF;

  SELECT d.account_user_id INTO v_account_user_id
  FROM public.devotees d WHERE d.id = NEW.devotee_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The selected devotee does not exist.' USING ERRCODE = '23503';
  END IF;

  IF NEW.user_id IS NULL THEN
    NEW.user_id := v_account_user_id;
  ELSIF NEW.user_id IS DISTINCT FROM v_account_user_id THEN
    RAISE EXCEPTION 'The login user does not match the selected devotee.' USING ERRCODE = '23514';
  END IF;

  IF current_setting('request.jwt.claim.role', true) = 'service_role' OR auth.uid() IS NULL THEN
    IF TG_OP = 'INSERT' THEN
      NEW.recorded_by := coalesce(NEW.recorded_by, auth.uid());
      NEW.modified_by := coalesce(NEW.modified_by, auth.uid());
    ELSE
      NEW.recorded_by := coalesce(OLD.recorded_by, NEW.recorded_by);
      NEW.modified_by := coalesce(NEW.modified_by, OLD.modified_by);
    END IF;
  ELSIF TG_OP = 'INSERT' THEN
    NEW.recorded_by := auth.uid();
    NEW.modified_by := auth.uid();
  ELSE
    NEW.recorded_by := coalesce(OLD.recorded_by, auth.uid());
    NEW.modified_by := auth.uid();
  END IF;
  RETURN NEW;
END;
$function$;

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
      RAISE EXCEPTION 'A Sadhana record cannot be moved to another devotee or date. Correct the fields within the original record.' USING ERRCODE = '42501';
    END IF;
    NEW.entry_source := OLD.entry_source;
  END IF;

  SELECT account_user_id INTO v_account_user_id
  FROM public.devotees WHERE id = NEW.devotee_id;

  IF v_account_user_id = auth.uid() AND NOT public.my_sadhna_is_super_admin() THEN
    IF NEW.entry_date < v_today - 1 OR NEW.entry_date > v_today THEN
      RAISE EXCEPTION 'Devotees can submit or edit only today and yesterday.' USING ERRCODE = '42501';
    END IF;
    IF TG_OP = 'INSERT' THEN
      NEW.entry_source := 'self';
    END IF;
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
       AND NOT public.my_sadhna_can_access_devotee(NEW.devotee_id, 'sadhana.edit_history') THEN
      RAISE EXCEPTION 'Historical Sadhana requires the edit-history permission.' USING ERRCODE = '42501';
    END IF;
    IF TG_OP = 'INSERT' THEN
      NEW.entry_source := CASE
        WHEN current_setting('request.jwt.claim.role', true) = 'service_role' THEN NEW.entry_source
        ELSE 'assisted'
      END;
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS a_my_sadhna_sync_sadhana_identity ON public.sadhana_entries;
CREATE TRIGGER a_my_sadhna_sync_sadhana_identity
BEFORE INSERT OR UPDATE ON public.sadhana_entries
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_sync_sadhana_identity();

DROP TRIGGER IF EXISTS b_my_sadhna_guard_sadhana_entry ON public.sadhana_entries;
CREATE TRIGGER b_my_sadhna_guard_sadhana_entry
BEFORE INSERT OR UPDATE ON public.sadhana_entries
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_guard_sadhana_entry();

-- Append an audit row for every changed Sadhana field.
CREATE OR REPLACE FUNCTION public.my_sadhna_audit_sadhana_changes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE r record;
BEGIN
  IF auth.uid() IS NULL THEN RETURN NEW; END IF;
  FOR r IN
    SELECT k, old_data->>k AS old_value, new_data->>k AS new_value
    FROM jsonb_object_keys(to_jsonb(OLD)) AS keys(k)
    CROSS JOIN LATERAL (SELECT to_jsonb(OLD) AS old_data, to_jsonb(NEW) AS new_data) j
    WHERE k IN (
      'entry_date','wake_up_time','bed_time','chanting_rounds',
      'sp_book_reading_minutes','sp_lecture_hearing_minutes','other_hearing_minutes',
      'seva_minutes','seva_sp','shlokas_memorized','is_streak_freeze','is_locked'
    )
      AND old_data->>k IS DISTINCT FROM new_data->>k
  LOOP
    INSERT INTO public.sadhana_audit_logs (
      sadhana_entry_id, modified_by, modified_at, field_name, original_value, new_value
    ) VALUES (
      NEW.id, auth.uid(), now(), left(r.k, 50), coalesce(r.old_value, ''), coalesce(r.new_value, '')
    );
  END LOOP;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS my_sadhna_audit_sadhana_changes ON public.sadhana_entries;
CREATE TRIGGER my_sadhna_audit_sadhana_changes
AFTER UPDATE ON public.sadhana_entries
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_audit_sadhana_changes();

-- Replace the old broad/legacy Sadhana policies with devotee-identity scope.
DO $drop_sadhana_policies$
DECLARE pol record;
BEGIN
  FOR pol IN
    SELECT policyname FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'sadhana_entries'
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.sadhana_entries', pol.policyname);
  END LOOP;
END;
$drop_sadhana_policies$;

CREATE POLICY my_sadhna_entries_select_devotee_scope
ON public.sadhana_entries FOR SELECT TO authenticated
USING (
  devotee_id = public.my_sadhna_current_devotee_id()
  OR public.my_sadhna_can_access_devotee(devotee_id, 'sadhana.view')
);
CREATE POLICY my_sadhna_entries_insert_self_or_assisted
ON public.sadhana_entries FOR INSERT TO authenticated
WITH CHECK (
  (devotee_id = public.my_sadhna_current_devotee_id() AND user_id = auth.uid())
  OR public.my_sadhna_can_record_sadhana(devotee_id)
  OR public.my_sadhna_is_super_admin()
);
CREATE POLICY my_sadhna_entries_update_self_or_assisted
ON public.sadhana_entries FOR UPDATE TO authenticated
USING (
  devotee_id = public.my_sadhna_current_devotee_id()
  OR public.my_sadhna_can_record_sadhana(devotee_id)
  OR public.my_sadhna_is_super_admin()
)
WITH CHECK (
  devotee_id = public.my_sadhna_current_devotee_id()
  OR public.my_sadhna_can_record_sadhana(devotee_id)
  OR public.my_sadhna_is_super_admin()
);
CREATE POLICY my_sadhna_entries_delete_super_admin
ON public.sadhana_entries FOR DELETE TO authenticated
USING (public.my_sadhna_is_super_admin());

ALTER TABLE public.sadhana_audit_logs ENABLE ROW LEVEL SECURITY;
DO $drop_sadhana_audit_policies$
DECLARE pol record;
BEGIN
  FOR pol IN
    SELECT policyname FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'sadhana_audit_logs'
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.sadhana_audit_logs', pol.policyname);
  END LOOP;
END;
$drop_sadhana_audit_policies$;
CREATE POLICY my_sadhna_sadhana_audit_read_scoped
ON public.sadhana_audit_logs FOR SELECT TO authenticated
USING (
  public.my_sadhna_is_super_admin()
  OR EXISTS (
    SELECT 1 FROM public.sadhana_entries se
    WHERE se.id = sadhana_audit_logs.sadhana_entry_id
      AND (
        se.devotee_id = public.my_sadhna_current_devotee_id()
        OR public.my_sadhna_can_access_devotee(se.devotee_id, 'sadhana.view')
      )
  )
);
-- Audit inserts are made only by the SECURITY DEFINER update trigger above.

-- -----------------------------------------------------------------------------
-- 9. PRIVATE COUNSELLING COMMENTS (author + superior chain only)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.devotee_private_comments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  target_devotee_id uuid NOT NULL REFERENCES public.devotees(id) ON DELETE RESTRICT,
  author_devotee_id uuid NOT NULL REFERENCES public.devotees(id) ON DELETE RESTRICT,
  author_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  comment_text text NOT NULL CHECK (length(btrim(comment_text)) > 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  edited_at timestamptz
);
CREATE INDEX IF NOT EXISTS devotee_donations_primary_area_idx
  ON public.devotee_donations (primary_geography_unit_id, donation_date DESC);
CREATE INDEX IF NOT EXISTS devotee_donations_circle_idx
  ON public.devotee_donations (preacher_circle_id, donation_date DESC)
  WHERE preacher_circle_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS devotee_private_comments_target_created_idx
  ON public.devotee_private_comments (target_devotee_id, created_at DESC);
CREATE INDEX IF NOT EXISTS devotee_private_comments_author_created_idx
  ON public.devotee_private_comments (author_devotee_id, created_at DESC);
ALTER TABLE public.devotee_private_comments ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS my_sadhna_private_comments_read_author_superiors ON public.devotee_private_comments;
DROP POLICY IF EXISTS my_sadhna_private_comments_insert_scoped ON public.devotee_private_comments;
DROP POLICY IF EXISTS my_sadhna_private_comments_update_author ON public.devotee_private_comments;
CREATE OR REPLACE FUNCTION public.my_sadhna_guard_private_comment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.author_user_id IS DISTINCT FROM auth.uid()
       OR NEW.author_devotee_id IS DISTINCT FROM public.my_sadhna_current_devotee_id()
       OR NEW.target_devotee_id = NEW.author_devotee_id
       OR NOT public.my_sadhna_has_permission('comments.create')
       OR NOT public.my_sadhna_can_manage_devotee(NEW.target_devotee_id) THEN
      RAISE EXCEPTION 'You can only write a private comment for a devotee under your authority.' USING ERRCODE = '42501';
    END IF;
  ELSE
    IF NOT public.my_sadhna_is_super_admin()
       AND (
         NEW.target_devotee_id IS DISTINCT FROM OLD.target_devotee_id
         OR NEW.author_devotee_id IS DISTINCT FROM OLD.author_devotee_id
         OR NEW.author_user_id IS DISTINCT FROM OLD.author_user_id
         OR NEW.author_user_id IS DISTINCT FROM auth.uid()
         OR NOT public.my_sadhna_can_manage_devotee(NEW.target_devotee_id)
       ) THEN
      RAISE EXCEPTION 'Comment identity is fixed; only the author may edit the text within their assigned scope.' USING ERRCODE = '42501';
    END IF;
  END IF;
  NEW.updated_at := now();
  NEW.edited_at := now();
  RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS my_sadhna_guard_private_comment ON public.devotee_private_comments;
CREATE TRIGGER my_sadhna_guard_private_comment
BEFORE INSERT OR UPDATE ON public.devotee_private_comments
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_guard_private_comment();
CREATE POLICY my_sadhna_private_comments_read_author_superiors
ON public.devotee_private_comments FOR SELECT TO authenticated
USING (
  author_user_id = auth.uid()
  OR public.my_sadhna_is_super_admin()
  OR public.my_sadhna_is_superior_of(author_devotee_id)
);
CREATE POLICY my_sadhna_private_comments_insert_scoped
ON public.devotee_private_comments FOR INSERT TO authenticated
WITH CHECK (
  author_user_id = auth.uid()
  AND author_devotee_id = public.my_sadhna_current_devotee_id()
  AND target_devotee_id <> author_devotee_id
  AND public.my_sadhna_has_permission('comments.create')
  AND public.my_sadhna_can_manage_devotee(target_devotee_id)
);
CREATE POLICY my_sadhna_private_comments_update_author
ON public.devotee_private_comments FOR UPDATE TO authenticated
USING (author_user_id = auth.uid() OR public.my_sadhna_is_super_admin())
WITH CHECK (author_user_id = auth.uid() OR public.my_sadhna_is_super_admin());

-- -----------------------------------------------------------------------------
-- 10. ASSISTED LIFE-JOURNEY POLICIES AND COMMENT VISIBILITY FOR OLD NOTES
-- -----------------------------------------------------------------------------
DO $life_policies$
DECLARE t text; pol record;
BEGIN
  FOREACH t IN ARRAY ARRAY['devotee_activity_records','devotee_followups','counselor_notes'] LOOP
    IF to_regclass('public.' || t) IS NOT NULL THEN
      FOR pol IN
        SELECT policyname FROM pg_policies
        WHERE schemaname = 'public' AND tablename = t
      LOOP
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', pol.policyname, t);
      END LOOP;
    END IF;
  END LOOP;
END;
$life_policies$;

CREATE POLICY my_sadhna_activity_read_devotee_scope
ON public.devotee_activity_records FOR SELECT TO authenticated
USING (
  devotee_id = public.my_sadhna_current_devotee_id()
  OR (
    public.my_sadhna_has_permission('life_journey.view')
    AND public.my_sadhna_can_view_devotee(devotee_id)
  )
);
CREATE POLICY my_sadhna_activity_insert_devotee_scope
ON public.devotee_activity_records FOR INSERT TO authenticated
WITH CHECK (
  recorded_by = auth.uid()
  AND public.my_sadhna_has_permission('life_journey.manage')
  AND public.my_sadhna_can_manage_devotee(devotee_id)
  AND is_verified = false AND verified_by IS NULL AND verified_at IS NULL
);

CREATE POLICY my_sadhna_followups_read_devotee_scope
ON public.devotee_followups FOR SELECT TO authenticated
USING (
  public.my_sadhna_has_permission('followups.view')
  AND public.my_sadhna_can_view_devotee(devotee_id)
);
CREATE POLICY my_sadhna_followups_insert_devotee_scope
ON public.devotee_followups FOR INSERT TO authenticated
WITH CHECK (
  assigned_by = auth.uid()
  AND public.my_sadhna_has_permission('followups.manage')
  AND public.my_sadhna_can_manage_devotee(devotee_id)
);
CREATE POLICY my_sadhna_followups_update_devotee_scope
ON public.devotee_followups FOR UPDATE TO authenticated
USING (
  public.my_sadhna_has_permission('followups.manage')
  AND (assigned_to = auth.uid() OR assigned_by = auth.uid() OR public.my_sadhna_is_super_admin())
  AND public.my_sadhna_can_view_devotee(devotee_id)
)
WITH CHECK (
  public.my_sadhna_has_permission('followups.manage')
  AND public.my_sadhna_can_manage_devotee(devotee_id)
  AND (assigned_to = auth.uid() OR assigned_by = auth.uid() OR public.my_sadhna_is_super_admin())
);

-- Existing monthly notes are private to their author and that author's superiors.
CREATE POLICY my_sadhna_notes_read_author_superiors
ON public.counselor_notes FOR SELECT TO authenticated
USING (
  preacher_id = auth.uid()
  OR public.my_sadhna_is_super_admin()
  OR EXISTS (
    SELECT 1 FROM public.profiles author_profile
    WHERE author_profile.id = counselor_notes.preacher_id
      AND public.my_sadhna_is_superior_of(author_profile.devotee_id)
  )
);
CREATE POLICY my_sadhna_notes_insert_scoped
ON public.counselor_notes FOR INSERT TO authenticated
WITH CHECK (
  preacher_id = auth.uid()
  AND public.my_sadhna_can_manage_devotee(devotee_id)
);
CREATE POLICY my_sadhna_notes_update_author
ON public.counselor_notes FOR UPDATE TO authenticated
USING (preacher_id = auth.uid() OR public.my_sadhna_is_super_admin())
WITH CHECK (public.my_sadhna_is_super_admin() OR (preacher_id = auth.uid() AND public.my_sadhna_can_manage_devotee(devotee_id)));

-- -----------------------------------------------------------------------------
-- 11. AUTH SIGNUP: DEFAULT TO DEVOTEE, NEVER TRUST ROLE METADATA
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  INSERT INTO public.profiles (id, email, full_name, role, preacher_id, created_at, updated_at)
  VALUES (
    NEW.id,
    NEW.email,
    coalesce(
      nullif(btrim(NEW.raw_user_meta_data->>'full_name'), ''),
      nullif(btrim(NEW.raw_user_meta_data->>'name'), ''),
      nullif(split_part(coalesce(NEW.email, ''), '@', 1), ''),
      'Devotee'
    ),
    'counselee'::public.user_role,
    NULL,
    now(), now()
  )
  ON CONFLICT (id) DO UPDATE SET
    email = EXCLUDED.email,
    full_name = coalesce(nullif(public.profiles.full_name, ''), EXCLUDED.full_name),
    updated_at = now();
  RETURN NEW;
END;
$function$;

-- This is a trigger-only function. Auth's existing trigger continues to invoke it;
-- direct execution by anon/authenticated is not needed.
REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 12. ACCOUNT CLAIM FOUNDATION
--     Edge Function in the next app phase creates one-time hashed tokens and sends
--     an email/in-app handover link. Passwords are never stored or set by staff.
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.devotee_account_claims (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  devotee_id uuid NOT NULL REFERENCES public.devotees(id) ON DELETE CASCADE,
  requested_email text NOT NULL,
  token_hash text NOT NULL UNIQUE,
  requested_by_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  expires_at timestamptz NOT NULL,
  claimed_by_user_id uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  claimed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (claimed_at IS NULL OR claimed_by_user_id IS NOT NULL)
);
CREATE UNIQUE INDEX IF NOT EXISTS devotee_account_claims_pending_email_uq
  ON public.devotee_account_claims (devotee_id, lower(requested_email))
  WHERE claimed_at IS NULL;
ALTER TABLE public.devotee_account_claims ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.devotee_account_claims FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.devotee_account_claims TO service_role;

CREATE OR REPLACE FUNCTION public.my_sadhna_complete_devotee_account_claim(
  p_claim_id uuid,
  p_user_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $function$
DECLARE
  v_claim public.devotee_account_claims%ROWTYPE;
  v_target public.devotees%ROWTYPE;
  v_profile public.profiles%ROWTYPE;
  v_placeholder_id uuid;
  v_email text;
  v_email_confirmed_at timestamptz;
BEGIN
  SELECT u.email, u.email_confirmed_at
    INTO v_email, v_email_confirmed_at
  FROM auth.users u
  WHERE u.id = p_user_id;
  IF NOT FOUND OR v_email IS NULL OR v_email_confirmed_at IS NULL THEN
    RAISE EXCEPTION 'The login account must have a verified email before claiming a devotee record.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_claim
  FROM public.devotee_account_claims c
  WHERE c.id = p_claim_id
  FOR UPDATE;
  IF NOT FOUND OR v_claim.claimed_at IS NOT NULL OR v_claim.expires_at <= now() THEN
    RAISE EXCEPTION 'The account-claim request is missing, expired or already used.' USING ERRCODE = '42501';
  END IF;
  IF lower(v_claim.requested_email) <> lower(v_email) THEN
    RAISE EXCEPTION 'The verified email does not match the email invited by the devotee coordinator.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_target
  FROM public.devotees d
  WHERE d.id = v_claim.devotee_id AND d.is_active = true
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The invited devotee record is not active.' USING ERRCODE = '23503';
  END IF;
  IF v_target.account_user_id IS NOT NULL AND v_target.account_user_id <> p_user_id THEN
    RAISE EXCEPTION 'This devotee record is already linked to another login.' USING ERRCODE = '23505';
  END IF;

  SELECT * INTO v_profile
  FROM public.profiles p
  WHERE p.id = p_user_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The verified login does not have an application profile yet. Complete normal registration first.' USING ERRCODE = '23503';
  END IF;
  v_placeholder_id := v_profile.devotee_id;
  IF EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.devotee_id = v_target.id AND p.id <> p_user_id
  ) THEN
    RAISE EXCEPTION 'The permanent devotee record is already linked to another login profile.' USING ERRCODE = '23505';
  END IF;

  IF v_placeholder_id = v_target.id THEN
    UPDATE public.devotees
    SET account_user_id = p_user_id, contact_email = v_email, updated_at = now()
    WHERE id = v_target.id;
    UPDATE public.devotee_account_claims
    SET claimed_by_user_id = p_user_id, claimed_at = now()
    WHERE id = p_claim_id;
    RETURN v_target.id;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.devotees d
    WHERE d.id = v_placeholder_id AND d.account_user_id = p_user_id
  ) THEN
    RAISE EXCEPTION 'The current login is not linked to its temporary registration record.' USING ERRCODE = '23514';
  END IF;

  -- This flag is transaction-local. It permits only this trusted service-role
  -- claim routine to move a login from its empty registration record.
  PERFORM set_config('my_sadhna.allow_account_claim', 'on', true);

  -- Detach the temporary row first, then link the account to the permanent row.
  -- Temporarily null the old Sadhana user_id values so daily uniqueness cannot
  -- collide while records from both identities are merged below.
  UPDATE public.devotees
  SET account_user_id = NULL, updated_at = now()
  WHERE id = v_placeholder_id;
  UPDATE public.devotees
  SET account_user_id = p_user_id, contact_email = v_email, updated_at = now()
  WHERE id = v_target.id;
  UPDATE public.sadhana_entries
  SET user_id = NULL
  WHERE devotee_id = v_placeholder_id;

  -- Preserve historical Sadhana when both records contain the same date:
  -- retain the row ID already attached to the permanent devotee and use the
  -- more recently modified values. Move audit-log references before removing
  -- the duplicate temporary row.
  UPDATE public.sadhana_audit_logs al
  SET sadhana_entry_id = target_entry.id
  FROM public.sadhana_entries temp_entry
  JOIN public.sadhana_entries target_entry
    ON target_entry.devotee_id = v_target.id
   AND target_entry.entry_date = temp_entry.entry_date
  WHERE temp_entry.devotee_id = v_placeholder_id
    AND al.sadhana_entry_id = temp_entry.id;

  UPDATE public.sadhana_entries target_entry
  SET
    wake_up_time = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.wake_up_time ELSE target_entry.wake_up_time END,
    bed_time = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.bed_time ELSE target_entry.bed_time END,
    chanting_rounds = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.chanting_rounds ELSE target_entry.chanting_rounds END,
    sp_book_reading_minutes = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.sp_book_reading_minutes ELSE target_entry.sp_book_reading_minutes END,
    sp_lecture_hearing_minutes = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.sp_lecture_hearing_minutes ELSE target_entry.sp_lecture_hearing_minutes END,
    other_hearing_minutes = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.other_hearing_minutes ELSE target_entry.other_hearing_minutes END,
    shlokas_memorized = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.shlokas_memorized ELSE target_entry.shlokas_memorized END,
    is_streak_freeze = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.is_streak_freeze ELSE target_entry.is_streak_freeze END,
    is_locked = target_entry.is_locked OR temp_entry.is_locked,
    seva_minutes = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.seva_minutes ELSE target_entry.seva_minutes END,
    wake_up_time_recorded = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.wake_up_time_recorded ELSE target_entry.wake_up_time_recorded END,
    bed_time_recorded = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.bed_time_recorded ELSE target_entry.bed_time_recorded END,
    entry_source = CASE WHEN coalesce(temp_entry.last_modified_timestamp, temp_entry.submission_timestamp) > coalesce(target_entry.last_modified_timestamp, target_entry.submission_timestamp) THEN temp_entry.entry_source ELSE target_entry.entry_source END,
    recorded_by = coalesce(target_entry.recorded_by, temp_entry.recorded_by),
    modified_by = p_user_id,
    submission_timestamp = greatest(coalesce(target_entry.submission_timestamp, now()), coalesce(temp_entry.submission_timestamp, now())),
    last_modified_timestamp = now()
  FROM public.sadhana_entries temp_entry
  WHERE target_entry.devotee_id = v_target.id
    AND temp_entry.devotee_id = v_placeholder_id
    AND target_entry.entry_date = temp_entry.entry_date;

  DELETE FROM public.sadhana_entries temp_entry
  USING public.sadhana_entries target_entry
  WHERE temp_entry.devotee_id = v_placeholder_id
    AND target_entry.devotee_id = v_target.id
    AND target_entry.entry_date = temp_entry.entry_date;

  -- Move non-duplicate Sadhana rows to the permanent devotee ID.
  UPDATE public.sadhana_entries
  SET devotee_id = v_target.id
  WHERE devotee_id = v_placeholder_id;

  -- Merge the temporary account's base/staff roles without creating duplicate
  -- active role assignments on the permanent identity.
  DELETE FROM public.devotee_role_assignments old_assignment
  WHERE old_assignment.devotee_id = v_placeholder_id
    AND EXISTS (
      SELECT 1 FROM public.devotee_role_assignments target_assignment
      WHERE target_assignment.devotee_id = v_target.id
        AND target_assignment.role_code = old_assignment.role_code
        AND target_assignment.supervisor_assignment_id IS NOT DISTINCT FROM old_assignment.supervisor_assignment_id
        AND target_assignment.geography_unit_id IS NOT DISTINCT FROM old_assignment.geography_unit_id
        AND target_assignment.preacher_circle_id IS NOT DISTINCT FROM old_assignment.preacher_circle_id
        AND target_assignment.is_active = old_assignment.is_active
    );
  UPDATE public.devotee_role_assignments
  SET devotee_id = v_target.id
  WHERE devotee_id = v_placeholder_id;

  UPDATE public.devotee_activity_records SET devotee_id = v_target.id WHERE devotee_id = v_placeholder_id;
  UPDATE public.devotee_followups SET devotee_id = v_target.id WHERE devotee_id = v_placeholder_id;
  -- If both identities have a note for the same counsellor/month, combine the
  -- text before moving the remaining rows so a legacy unique key cannot abort claim.
  UPDATE public.counselor_notes target_note
  SET note_text = concat_ws(E'\n\n', nullif(target_note.note_text, ''), nullif(source_note.note_text, '')),
      updated_at = greatest(target_note.updated_at, source_note.updated_at)
  FROM public.counselor_notes source_note
  WHERE source_note.devotee_id = v_placeholder_id
    AND target_note.devotee_id = v_target.id
    AND source_note.preacher_id = target_note.preacher_id
    AND source_note.month_year = target_note.month_year;
  DELETE FROM public.counselor_notes source_note
  USING public.counselor_notes target_note
  WHERE source_note.devotee_id = v_placeholder_id
    AND target_note.devotee_id = v_target.id
    AND source_note.preacher_id = target_note.preacher_id
    AND source_note.month_year = target_note.month_year;
  UPDATE public.counselor_notes SET devotee_id = v_target.id WHERE devotee_id = v_placeholder_id;
  UPDATE public.devotee_donations SET devotee_id = v_target.id WHERE devotee_id = v_placeholder_id;
  UPDATE public.devotee_private_comments SET target_devotee_id = v_target.id WHERE target_devotee_id = v_placeholder_id;
  UPDATE public.devotee_private_comments SET author_devotee_id = v_target.id WHERE author_devotee_id = v_placeholder_id;
  UPDATE public.donation_manager_assignment SET devotee_id = v_target.id WHERE devotee_id = v_placeholder_id;
  DELETE FROM public.devotee_account_claims WHERE devotee_id = v_placeholder_id AND id <> p_claim_id;

-- The unique account link was transferred before the history merge above.

  -- Attach the verified login to the existing permanent profile and copy its
  -- details into profiles so the old Build 44 screens remain compatible.
  UPDATE public.profiles p
  SET devotee_id = v_target.id,
      full_name = v_target.full_name,
      phone_number = v_target.phone_number,
      gender = v_target.gender,
      age = v_target.age,
      profession = v_target.profession,
      education = v_target.education,
      address = v_target.address,
      city = v_target.city,
      state = v_target.state,
      geography_unit_id = v_target.geography_unit_id,
      preacher_id = v_target.preacher_circle_id,
      avatar_url = v_target.avatar_url,
      avatar_badge = v_target.avatar_badge,
      target_rounds = v_target.target_rounds,
      hide_name_on_leaderboard = v_target.hide_name_on_leaderboard,
      email = v_email,
      updated_at = now()
  WHERE p.id = p_user_id;

  -- Now that the temporary rows are gone, attach all permanent daily entries to
  -- the authenticated account for legacy Build 44 query compatibility.
  UPDATE public.sadhana_entries
  SET user_id = p_user_id
  WHERE devotee_id = v_target.id AND user_id IS NULL;

  DELETE FROM public.devotees WHERE id = v_placeholder_id;

  UPDATE public.devotee_account_claims
  SET claimed_by_user_id = p_user_id, claimed_at = now()
  WHERE id = p_claim_id;

  PERFORM set_config('my_sadhna.allow_account_claim', 'off', true);
  RETURN v_target.id;
END;
$function$;

-- -----------------------------------------------------------------------------
-- 13. PRIVILEGES, FUNCTION ACCESS AND TRANSACTION COMPLETE
-- -----------------------------------------------------------------------------
REVOKE ALL ON public.devotees, public.app_roles, public.app_permissions,
  public.app_role_permissions, public.devotee_role_assignments,
  public.donation_manager_assignment, public.donation_purposes,
  public.devotee_private_comments, public.sadhana_scoring_rules
FROM PUBLIC, anon, authenticated;

-- Reset grants on existing life-journey and Sadhana tables before applying the
-- explicit minimum privileges below. RLS remains the row-level boundary.
REVOKE ALL ON public.devotee_activity_records, public.devotee_followups,
  public.counselor_notes, public.sadhana_entries, public.sadhana_audit_logs
FROM PUBLIC, anon, authenticated;

GRANT USAGE, SELECT ON SEQUENCE public.my_sadhna_devotee_code_seq TO authenticated;
REVOKE SELECT ON public.devotees FROM authenticated;
GRANT SELECT (
  id, devotee_code, full_name, gender, age, date_of_birth, profession, education,
  city, state, geography_unit_id, preacher_circle_id, avatar_url, avatar_badge,
  target_rounds, hide_name_on_leaderboard, is_approved, is_active,
  created_by_user_id, created_at, updated_at
) ON public.devotees TO authenticated;
GRANT INSERT, UPDATE ON public.devotees TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.app_roles, public.app_permissions, public.app_role_permissions TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.devotee_role_assignments TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.donation_manager_assignment TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.donation_purposes TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.devotee_private_comments TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.sadhana_scoring_rules TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.sadhana_entries TO authenticated;
GRANT SELECT, INSERT ON public.sadhana_audit_logs TO authenticated;
GRANT SELECT, INSERT ON public.devotee_activity_records TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.devotee_followups TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.counselor_notes TO authenticated;
-- D1 finance surface: expose only the four requested donation fields plus
-- internal devotee/area keys needed for donor lookup and area-wise reporting.
-- Legacy payment method, payment reference, notes, currency/status and recorder
-- metadata remain in storage but are not readable or editable by the manager.
REVOKE ALL ON public.devotee_donations FROM authenticated;
GRANT SELECT (
  id, devotee_id, amount, donation_date, purpose, receipt_number,
  primary_geography_unit_id, detail_geography_unit_id, preacher_circle_id
) ON public.devotee_donations TO authenticated;
GRANT INSERT (
  devotee_id, amount, donation_date, purpose, recorded_by,
  primary_geography_unit_id, detail_geography_unit_id, preacher_circle_id
) ON public.devotee_donations TO authenticated;
GRANT UPDATE (
  devotee_id, amount, donation_date, purpose,
  primary_geography_unit_id, detail_geography_unit_id, preacher_circle_id
) ON public.devotee_donations TO authenticated;
REVOKE DELETE ON public.devotee_donations FROM authenticated;

REVOKE ALL ON FUNCTION public.my_sadhna_geo_is_within(uuid,uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_circle_covers_geography(uuid,uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_circle_is_within(uuid,uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_sync_profile_to_devotee() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_sync_devotee_to_profile() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_guard_devotee_identity() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_assign_base_devotee_role() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_validate_role_assignment() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_validate_donation_manager() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_validate_donation_entry() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_capture_donation_purpose() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_sync_sadhana_identity() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_guard_sadhana_entry() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_audit_sadhana_changes() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_guard_private_comment() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.calculate_sadhana_sp() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.calculate_sadhana_sp() TO authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_current_devotee_id() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_has_permission(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_has_geography_scope(uuid,text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_can_access_devotee(uuid,text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_can_view_devotee(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_can_manage_devotee(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_can_record_sadhana(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_is_superior_of(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_can_assign_role(text,uuid,uuid,uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_can_manage_donations() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_get_devotee_contact(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_search_donation_devotees(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_current_devotee_id() TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_has_permission(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_has_geography_scope(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_access_devotee(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_view_devotee(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_manage_devotee(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_record_sadhana(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_is_superior_of(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_assign_role(text,uuid,uuid,uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_manage_donations() TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_get_devotee_contact(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_search_donation_devotees(text) TO authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_complete_devotee_account_claim(uuid,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_complete_devotee_account_claim(uuid,uuid) TO service_role;

COMMIT;
NOTIFY pgrst, 'reload schema';

-- -----------------------------------------------------------------------------
-- 14. POST-MIGRATION VERIFICATION
-- -----------------------------------------------------------------------------
SELECT jsonb_pretty(jsonb_build_object(
  'phase_a', 'completed',
  'profile_count', (SELECT count(*) FROM public.profiles),
  'devotee_count', (SELECT count(*) FROM public.devotees),
  'profiles_without_devotee', (SELECT count(*) FROM public.profiles WHERE devotee_id IS NULL),
  'sadhana_rows', (SELECT count(*) FROM public.sadhana_entries),
  'sadhana_rows_without_devotee', (SELECT count(*) FROM public.sadhana_entries WHERE devotee_id IS NULL),
  'login_free_devotees_supported', true,
  'sadhana_user_id_nullable', (SELECT is_nullable = 'YES' FROM information_schema.columns WHERE table_schema='public' AND table_name='sadhana_entries' AND column_name='user_id'),
  'seva_scoring_rule', (SELECT jsonb_build_object('points_per_unit', points_per_unit, 'unit_minutes', unit_minutes) FROM public.sadhana_scoring_rules WHERE rule_code='seva_duration'),
  'wake_time_recorded_flag_exists', EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='sadhana_entries' AND column_name='wake_up_time_recorded'),
  'donation_circle_field_exists', EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='devotee_donations' AND column_name='preacher_circle_id'),
  'donation_manager_slots', (SELECT count(*) FROM public.donation_manager_assignment),
  'donation_rows_private_policy_count', (SELECT count(*) FROM pg_policies WHERE schemaname='public' AND tablename='devotee_donations'),
  'donation_manager_select_columns', (
    SELECT count(*) FROM information_schema.column_privileges
    WHERE table_schema='public' AND table_name='devotee_donations'
      AND grantee='authenticated' AND privilege_type='SELECT'
  ),
  'profile_role_update_guard_present', EXISTS (
    SELECT 1 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid
    JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname='profiles'
      AND t.tgname='my_sadhna_sync_profile_to_devotee' AND NOT t.tgisinternal
  ),
  'verified_account_claim_guard_present', position(
    'my_sadhna.allow_account_claim' in pg_get_functiondef('public.my_sadhna_sync_profile_to_devotee()'::regprocedure)
  ) > 0,
  'private_comment_table', to_regclass('public.devotee_private_comments') IS NOT NULL,
  'role_count', (SELECT count(*) FROM public.app_roles),
  'permission_count', (SELECT count(*) FROM public.app_permissions),
  'active_role_assignment_count', (SELECT count(*) FROM public.devotee_role_assignments WHERE is_active),
  'auth_signup_trigger_enabled', EXISTS (
    SELECT 1 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid
    JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='auth' AND c.relname='users'
      AND t.tgname='on_auth_user_created' AND NOT t.tgisinternal AND t.tgenabled <> 'D'
  )
)) AS phase_a_verification;
