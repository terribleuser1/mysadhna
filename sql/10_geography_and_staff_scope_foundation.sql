-- MY SADHNA PHASE 3 — GEOGRAPHY + STAFF SCOPE FOUNDATION
-- Adds a normalized administrative/locality hierarchy and scoped staff assignments.
-- Preserves all existing profile data, Auth accounts, preacher circles and Sadhana rows.
-- Does not seed unverified village/colony data and does not delete any rows.

BEGIN;

CREATE TABLE IF NOT EXISTS public.geographic_units (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  parent_id uuid NULL REFERENCES public.geographic_units(id) ON DELETE RESTRICT,
  unit_type text NOT NULL CHECK (unit_type IN (
    'country', 'state', 'district', 'subdivision', 'tehsil', 'block',
    'urban_local_body', 'town_zone', 'gram_panchayat', 'village', 'ward', 'colony'
  )),
  name text NOT NULL CHECK (length(btrim(name)) > 0),
  local_name text,
  lgd_code text,
  code_source text NOT NULL DEFAULT 'manual'
    CHECK (code_source IN ('lgd', 'census', 'manual', 'local_directory', 'other')),
  source_reference text,
  is_active boolean NOT NULL DEFAULT true,
  valid_from date,
  valid_to date,
  created_by uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (valid_to IS NULL OR valid_from IS NULL OR valid_to >= valid_from)
);

CREATE UNIQUE INDEX IF NOT EXISTS geographic_units_root_name_uq
  ON public.geographic_units (unit_type, lower(btrim(name)))
  WHERE parent_id IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS geographic_units_child_name_uq
  ON public.geographic_units (parent_id, unit_type, lower(btrim(name)))
  WHERE parent_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS geographic_units_lgd_code_uq
  ON public.geographic_units (unit_type, lgd_code)
  WHERE lgd_code IS NOT NULL AND code_source = 'lgd';
CREATE INDEX IF NOT EXISTS geographic_units_parent_active_idx
  ON public.geographic_units (parent_id, is_active, unit_type);
CREATE INDEX IF NOT EXISTS geographic_units_name_search_idx
  ON public.geographic_units (lower(name));

COMMENT ON TABLE public.geographic_units IS
  'Normalized geography tree. Load official LGD administrative units separately from locally curated colonies/communities.';
COMMENT ON COLUMN public.geographic_units.lgd_code IS
  'Official Local Government Directory code when code_source=lgd; never invent or reuse codes.';

CREATE TABLE IF NOT EXISTS public.geographic_unit_aliases (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  geographic_unit_id uuid NOT NULL REFERENCES public.geographic_units(id) ON DELETE CASCADE,
  alias text NOT NULL CHECK (length(btrim(alias)) > 0),
  language_code text,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Alias uniqueness is case-insensitive and enforced by the expression index below.
CREATE UNIQUE INDEX IF NOT EXISTS geographic_unit_aliases_alias_uq
  ON public.geographic_unit_aliases (geographic_unit_id, lower(btrim(alias)));
CREATE INDEX IF NOT EXISTS geographic_unit_aliases_lookup_idx
  ON public.geographic_unit_aliases (lower(alias)) WHERE is_active = true;

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS geography_unit_id uuid NULL;

DO $block$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.profiles'::regclass
      AND conname = 'profiles_geography_unit_id_fkey'
  ) THEN
    ALTER TABLE public.profiles
      ADD CONSTRAINT profiles_geography_unit_id_fkey
      FOREIGN KEY (geography_unit_id)
      REFERENCES public.geographic_units(id)
      ON DELETE SET NULL;
  END IF;
END;
$block$;
CREATE INDEX IF NOT EXISTS profiles_geography_unit_id_idx
  ON public.profiles (geography_unit_id)
  WHERE geography_unit_id IS NOT NULL;

-- Additional permissions are additive and do not change profiles.role.
-- This allows a devotee to remain a counselee while holding a scoped mentor/caretaker assignment.
CREATE TABLE IF NOT EXISTS public.staff_assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  assignment_role text NOT NULL CHECK (assignment_role IN (
    'district_admin', 'subdivision_admin', 'tehsil_admin', 'block_admin',
    'town_zone_admin', 'gram_panchayat_admin', 'mentor', 'caretaker'
  )),
  geography_unit_id uuid NULL REFERENCES public.geographic_units(id) ON DELETE RESTRICT,
  preacher_circle_id uuid NULL REFERENCES public.preachers(id) ON DELETE RESTRICT,
  is_active boolean NOT NULL DEFAULT true,
  valid_from date NOT NULL DEFAULT current_date,
  valid_until date,
  assigned_by uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (valid_until IS NULL OR valid_until >= valid_from),
  CHECK (geography_unit_id IS NOT NULL OR preacher_circle_id IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS staff_assignments_user_active_idx
  ON public.staff_assignments (user_id, is_active, assignment_role);
CREATE INDEX IF NOT EXISTS staff_assignments_geography_idx
  ON public.staff_assignments (geography_unit_id, is_active)
  WHERE geography_unit_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS staff_assignments_circle_idx
  ON public.staff_assignments (preacher_circle_id, is_active)
  WHERE preacher_circle_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.preacher_circle_geography (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  preacher_circle_id uuid NOT NULL REFERENCES public.preachers(id) ON DELETE CASCADE,
  geography_unit_id uuid NOT NULL REFERENCES public.geographic_units(id) ON DELETE RESTRICT,
  coverage_type text NOT NULL DEFAULT 'primary'
    CHECK (coverage_type IN ('primary', 'secondary', 'outreach')),
  is_active boolean NOT NULL DEFAULT true,
  assigned_by uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (preacher_circle_id, geography_unit_id)
);
CREATE INDEX IF NOT EXISTS preacher_circle_geography_unit_idx
  ON public.preacher_circle_geography (geography_unit_id, is_active);

-- Prevent self-parenting and cycles in the hierarchy.
CREATE OR REPLACE FUNCTION public.my_sadhna_validate_geography_tree()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NEW.parent_id IS NOT NULL AND NEW.parent_id = NEW.id THEN
    RAISE EXCEPTION 'A geographic unit cannot be its own parent.'
      USING ERRCODE = '23514';
  END IF;

  IF NEW.parent_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.geographic_units parent WHERE parent.id = NEW.parent_id
  ) THEN
    RAISE EXCEPTION 'Selected parent geographic unit does not exist.'
      USING ERRCODE = '23503';
  END IF;

  IF TG_OP = 'UPDATE' AND NEW.parent_id IS NOT NULL THEN
    IF EXISTS (
      WITH RECURSIVE descendants(id) AS (
        SELECT gu.id
        FROM public.geographic_units gu
        WHERE gu.parent_id = OLD.id
        UNION ALL
        SELECT child.id
        FROM public.geographic_units child
        JOIN descendants d ON child.parent_id = d.id
      )
      SELECT 1 FROM descendants WHERE id = NEW.parent_id
    ) THEN
      RAISE EXCEPTION 'This parent would create a geographic hierarchy cycle.'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  NEW.name := btrim(NEW.name);
  NEW.updated_at := now();
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS my_sadhna_geography_tree_guard ON public.geographic_units;
CREATE TRIGGER my_sadhna_geography_tree_guard
BEFORE INSERT OR UPDATE
ON public.geographic_units
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_validate_geography_tree();

CREATE OR REPLACE FUNCTION public.my_sadhna_set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $function$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS staff_assignments_updated_at ON public.staff_assignments;
CREATE TRIGGER staff_assignments_updated_at
BEFORE UPDATE ON public.staff_assignments
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_set_updated_at();

-- A profile may point only to an active unit. Existing city/state strings remain untouched.
CREATE OR REPLACE FUNCTION public.my_sadhna_validate_profile_geography()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NEW.geography_unit_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.geographic_units gu
    WHERE gu.id = NEW.geography_unit_id AND gu.is_active = true
  ) THEN
    RAISE EXCEPTION 'Choose an active geographic unit.'
      USING ERRCODE = '23503';
  END IF;
  RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS my_sadhna_profile_geography_guard ON public.profiles;
CREATE TRIGGER my_sadhna_profile_geography_guard
BEFORE INSERT OR UPDATE
ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_validate_profile_geography();

-- Geography scope helpers. A staff assignment covers the assigned unit and all descendants.
CREATE OR REPLACE FUNCTION public.my_sadhna_has_geography_scope(p_geography_unit_id uuid)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL OR p_geography_unit_id IS NULL THEN
    RETURN false;
  END IF;

  RETURN EXISTS (
    SELECT 1
    FROM public.staff_assignments sa
    WHERE sa.user_id = auth.uid()
      AND sa.is_active = true
      AND sa.valid_from <= current_date
      AND (sa.valid_until IS NULL OR sa.valid_until >= current_date)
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
        SELECT 1 FROM scoped_units WHERE id = p_geography_unit_id
      )
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_can_manage_geography(p_unit_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT public.my_sadhna_is_admin()
    OR (
      p_unit_id IS NOT NULL
      AND EXISTS (
        SELECT 1
        FROM public.staff_assignments sa
        WHERE sa.user_id = auth.uid()
          AND sa.is_active = true
          AND sa.valid_from <= current_date
          AND (sa.valid_until IS NULL OR sa.valid_until >= current_date)
          AND sa.assignment_role IN (
            'district_admin', 'subdivision_admin', 'tehsil_admin', 'block_admin',
            'town_zone_admin', 'gram_panchayat_admin'
          )
          AND public.my_sadhna_has_geography_scope(p_unit_id)
      )
    );
$function$;

-- Extend profile visibility to authorized geographic staff without widening ordinary devotee access.
CREATE OR REPLACE FUNCTION public.my_sadhna_can_view_profile(p_target_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT
    auth.uid() IS NOT NULL
    AND p_target_user_id IS NOT NULL
    AND (
      p_target_user_id = auth.uid()
      OR public.my_sadhna_is_admin()
      OR EXISTS (
        SELECT 1
        FROM public.profiles target
        WHERE target.id = p_target_user_id
          AND (
            (
              target.role::text = 'counselee'
              AND target.preacher_id = public.my_sadhna_current_preacher_circle_id()
              AND public.my_sadhna_current_preacher_circle_id() IS NOT NULL
            )
            OR (
              target.geography_unit_id IS NOT NULL
              AND public.my_sadhna_has_geography_scope(target.geography_unit_id)
            )
          )
      )
    );
$function$;

-- Replace the existing scoped entry policy so authorized geography staff can read
-- Sadhana entries for profiles they are permitted to view.
DROP POLICY IF EXISTS my_sadhna_entries_select_scoped ON public.sadhana_entries;
CREATE POLICY my_sadhna_entries_select_scoped
ON public.sadhana_entries
FOR SELECT TO authenticated
USING (
  user_id = auth.uid()
  OR public.my_sadhna_can_view_profile(user_id)
);

-- GEO DIRECTORY: all authenticated users can read active units. Admins and
-- assigned local geography administrators can maintain only their assigned branch.
ALTER TABLE public.geographic_units ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.geographic_unit_aliases ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.staff_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.preacher_circle_geography ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS my_sadhna_geography_read ON public.geographic_units;
CREATE POLICY my_sadhna_geography_read
ON public.geographic_units
FOR SELECT TO authenticated
USING (is_active = true OR public.my_sadhna_can_manage_geography(id));

DROP POLICY IF EXISTS my_sadhna_geography_insert_scoped ON public.geographic_units;
CREATE POLICY my_sadhna_geography_insert_scoped
ON public.geographic_units
FOR INSERT TO authenticated
WITH CHECK (
  public.my_sadhna_is_admin()
  OR public.my_sadhna_can_manage_geography(parent_id)
);

DROP POLICY IF EXISTS my_sadhna_geography_update_scoped ON public.geographic_units;
CREATE POLICY my_sadhna_geography_update_scoped
ON public.geographic_units
FOR UPDATE TO authenticated
USING (
  public.my_sadhna_is_admin()
  OR public.my_sadhna_can_manage_geography(id)
)
WITH CHECK (
  public.my_sadhna_is_admin()
  OR public.my_sadhna_can_manage_geography(parent_id)
);
-- No DELETE policy: deactivate or correct units instead of deleting referenced history.

DROP POLICY IF EXISTS my_sadhna_geography_alias_read ON public.geographic_unit_aliases;
CREATE POLICY my_sadhna_geography_alias_read
ON public.geographic_unit_aliases
FOR SELECT TO authenticated
USING (
  is_active = true
  OR public.my_sadhna_can_manage_geography(geography_unit_id)
);
DROP POLICY IF EXISTS my_sadhna_geography_alias_insert ON public.geographic_unit_aliases;
CREATE POLICY my_sadhna_geography_alias_insert
ON public.geographic_unit_aliases
FOR INSERT TO authenticated
WITH CHECK (public.my_sadhna_can_manage_geography(geography_unit_id));
DROP POLICY IF EXISTS my_sadhna_geography_alias_update ON public.geographic_unit_aliases;
CREATE POLICY my_sadhna_geography_alias_update
ON public.geographic_unit_aliases
FOR UPDATE TO authenticated
USING (public.my_sadhna_can_manage_geography(geography_unit_id))
WITH CHECK (public.my_sadhna_can_manage_geography(geography_unit_id));

-- Assignment records are visible to the assignee and administrators; only Super Admin can grant/revoke them.
DROP POLICY IF EXISTS my_sadhna_staff_assignments_read_self ON public.staff_assignments;
CREATE POLICY my_sadhna_staff_assignments_read_self
ON public.staff_assignments
FOR SELECT TO authenticated
USING (user_id = auth.uid() OR public.my_sadhna_is_admin());
DROP POLICY IF EXISTS my_sadhna_staff_assignments_super_admin_manage ON public.staff_assignments;
CREATE POLICY my_sadhna_staff_assignments_super_admin_manage
ON public.staff_assignments
FOR ALL TO authenticated
USING (public.my_sadhna_is_super_admin())
WITH CHECK (public.my_sadhna_is_super_admin());

DROP POLICY IF EXISTS my_sadhna_preacher_circle_geography_read ON public.preacher_circle_geography;
CREATE POLICY my_sadhna_preacher_circle_geography_read
ON public.preacher_circle_geography
FOR SELECT TO authenticated
USING (true);
DROP POLICY IF EXISTS my_sadhna_preacher_circle_geography_admin_manage ON public.preacher_circle_geography;
CREATE POLICY my_sadhna_preacher_circle_geography_admin_manage
ON public.preacher_circle_geography
FOR ALL TO authenticated
USING (public.my_sadhna_is_admin())
WITH CHECK (public.my_sadhna_is_admin());

REVOKE ALL ON FUNCTION public.my_sadhna_validate_geography_tree() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_set_updated_at() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_validate_profile_geography() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_has_geography_scope(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_can_manage_geography(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_has_geography_scope(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_can_manage_geography(uuid) TO authenticated;

GRANT SELECT ON public.geographic_units,
  public.geographic_unit_aliases,
  public.staff_assignments,
  public.preacher_circle_geography TO authenticated;
GRANT INSERT, UPDATE ON public.geographic_units,
  public.geographic_unit_aliases TO authenticated;
GRANT INSERT, UPDATE, DELETE ON public.staff_assignments,
  public.preacher_circle_geography TO authenticated;

COMMIT;

NOTIFY pgrst, 'reload schema';

-- Verification result. Expected now: all new tables exist; no existing devotee or
-- Sadhana rows are removed; geography_unit_id is NULL until the directory is populated.
SELECT
  (SELECT count(*) FROM public.geographic_units) AS geographic_units_loaded,
  (SELECT count(*) FROM public.staff_assignments) AS staff_assignments_loaded,
  (SELECT count(*) FROM public.preacher_circle_geography) AS circle_geography_links_loaded,
  (SELECT count(*) FROM public.profiles WHERE geography_unit_id IS NOT NULL) AS profiles_with_geography,
  (SELECT count(*) FROM public.profiles) AS total_profiles,
  (SELECT count(*) FROM public.sadhana_entries) AS total_sadhana_entries;

SELECT tablename, policyname, cmd, roles
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename IN (
    'geographic_units', 'geographic_unit_aliases',
    'staff_assignments', 'preacher_circle_geography'
  )
ORDER BY tablename, policyname;
