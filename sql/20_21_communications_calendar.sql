-- MY SADHNA — SQL20+21 / BUILDS 52+53 / PHASES C3+C4
-- Private counselling comments hardening, geographic announcements, local events,
-- and verified-source Vaishnava calendar storage.
-- Requires SQL14–SQL19. Run once after SQL19 has completed.

BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.devotees') IS NULL
     OR to_regclass('public.devotee_private_comments') IS NULL
     OR to_regclass('public.devotee_role_assignments') IS NULL
     OR to_regclass('public.geographic_units') IS NULL
     OR to_regclass('public.notification_broadcasts') IS NULL
     OR to_regprocedure('public.my_sadhna_current_devotee_id()') IS NULL
     OR to_regprocedure('public.my_sadhna_has_permission(text)') IS NULL
     OR to_regprocedure('public.my_sadhna_has_geography_scope(uuid,text)') IS NULL
     OR to_regprocedure('public.my_sadhna_is_super_admin()') IS NULL
     OR to_regprocedure('public.my_sadhna_geo_is_within(uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'Build52/53 preflight failed. Complete SQL14–SQL19 first.';
  END IF;
END;
$preflight$;

-- -----------------------------------------------------------------------------
-- C3. PRIVATE COMMENTS: author + superior chain + Super Admin, never subject.
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS my_sadhna_private_comments_read_author_superiors
  ON public.devotee_private_comments;
CREATE POLICY my_sadhna_private_comments_read_author_superiors
ON public.devotee_private_comments FOR SELECT TO authenticated
USING (
  target_devotee_id IS DISTINCT FROM public.my_sadhna_current_devotee_id()
  AND (
    author_user_id = auth.uid()
    OR public.my_sadhna_is_super_admin()
    OR public.my_sadhna_is_superior_of(author_devotee_id)
  )
);

CREATE INDEX IF NOT EXISTS devotee_private_comments_target_created_idx
  ON public.devotee_private_comments(target_devotee_id, created_at DESC);

CREATE OR REPLACE FUNCTION public.my_sadhna_list_commentable_devotees()
RETURNS TABLE(devotee_id uuid, devotee_code text, full_name text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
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
    AND d.id <> public.my_sadhna_current_devotee_id()
    AND (public.my_sadhna_is_super_admin() OR public.my_sadhna_can_manage_devotee(d.id))
  ORDER BY d.full_name
  LIMIT 2000;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_list_private_comments(p_target_devotee_id uuid)
RETURNS TABLE(
  id uuid,
  author_devotee_id uuid,
  author_name text,
  comment_text text,
  created_at timestamptz,
  edited_at timestamptz,
  can_edit boolean
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  IF p_target_devotee_id IS NULL
     OR p_target_devotee_id = public.my_sadhna_current_devotee_id() THEN
    RETURN;
  END IF;
  RETURN QUERY
  SELECT c.id, c.author_devotee_id, coalesce(a.full_name, 'Staff member'),
         c.comment_text, c.created_at, c.edited_at,
         (c.author_user_id = auth.uid() OR public.my_sadhna_is_super_admin())
  FROM public.devotee_private_comments c
  LEFT JOIN public.devotees a ON a.id = c.author_devotee_id
  WHERE c.target_devotee_id = p_target_devotee_id
    AND (
      c.author_user_id = auth.uid()
      OR public.my_sadhna_is_super_admin()
      OR public.my_sadhna_is_superior_of(c.author_devotee_id)
    )
  ORDER BY c.created_at DESC
  LIMIT 300;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_create_private_comment(
  p_target_devotee_id uuid,
  p_comment_text text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  IF p_target_devotee_id IS NULL
     OR p_target_devotee_id = public.my_sadhna_current_devotee_id() THEN
    RAISE EXCEPTION 'Choose another devotee as the comment subject.';
  END IF;
  IF length(btrim(coalesce(p_comment_text, ''))) = 0 OR length(p_comment_text) > 10000 THEN
    RAISE EXCEPTION 'Comment must contain 1–10000 characters.';
  END IF;
  IF NOT public.my_sadhna_is_super_admin()
     AND (NOT public.my_sadhna_has_permission('comments.create')
       OR NOT public.my_sadhna_can_manage_devotee(p_target_devotee_id)) THEN
    RAISE EXCEPTION 'You do not have authority to comment on this devotee.' USING ERRCODE = '42501';
  END IF;
  INSERT INTO public.devotee_private_comments(
    target_devotee_id, author_devotee_id, author_user_id, comment_text
  ) VALUES (
    p_target_devotee_id, public.my_sadhna_current_devotee_id(), auth.uid(), btrim(p_comment_text)
  ) RETURNING id INTO v_id;
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_update_private_comment(
  p_comment_id uuid,
  p_comment_text text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE v_rows integer;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  IF length(btrim(coalesce(p_comment_text, ''))) = 0 OR length(p_comment_text) > 10000 THEN
    RAISE EXCEPTION 'Comment must contain 1–10000 characters.';
  END IF;
  UPDATE public.devotee_private_comments
  SET comment_text = btrim(p_comment_text), updated_at = now(), edited_at = now()
  WHERE id = p_comment_id
    AND (author_user_id = auth.uid() OR public.my_sadhna_is_super_admin());
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows = 0 THEN
    RAISE EXCEPTION 'Comment not found or you are not its author.' USING ERRCODE = '42501';
  END IF;
  RETURN true;
END;
$function$;

-- -----------------------------------------------------------------------------
-- C3. Geographic notice and event visibility. A devotee sees notices for their
-- registered area; assigned staff also inherit their reporting-chain scope.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.my_sadhna_user_matches_geography(p_target_geography_unit_id uuid)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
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
  FROM public.devotees d WHERE d.id = v_devotee_id;
  IF v_profile_geo IS NOT NULL
     AND public.my_sadhna_geo_is_within(v_profile_geo, p_target_geography_unit_id) THEN
    RETURN true;
  END IF;

  RETURN EXISTS (
    WITH RECURSIVE viewer_assignments AS (
      SELECT a.id, a.supervisor_assignment_id, a.geography_unit_id, a.preacher_circle_id
      FROM public.devotee_role_assignments a
      WHERE a.devotee_id = v_devotee_id
        AND a.is_active = true AND a.starts_on <= current_date
        AND (a.ends_on IS NULL OR a.ends_on >= current_date)
      UNION ALL
      SELECT parent.id, parent.supervisor_assignment_id, parent.geography_unit_id, parent.preacher_circle_id
      FROM public.devotee_role_assignments parent
      JOIN viewer_assignments child ON child.supervisor_assignment_id = parent.id
      WHERE parent.is_active = true AND parent.starts_on <= current_date
        AND (parent.ends_on IS NULL OR parent.ends_on >= current_date)
    )
    SELECT 1 FROM viewer_assignments a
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
SET search_path = public, pg_temp
AS $function$
DECLARE v_current_devotee uuid;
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
        WHERE a.id = p_target_role_assignment_id
          AND a.is_active = true AND a.starts_on <= current_date
          AND (a.ends_on IS NULL OR a.ends_on >= current_date)
        UNION ALL
        SELECT child.id, child.devotee_id
        FROM public.devotee_role_assignments child
        JOIN target_branch parent ON child.supervisor_assignment_id = parent.id
        WHERE child.is_active = true AND child.starts_on <= current_date
          AND (child.ends_on IS NULL OR child.ends_on >= current_date)
      )
      SELECT 1 FROM target_branch WHERE devotee_id = v_current_devotee
    );
  END IF;
  RETURN public.my_sadhna_user_matches_geography(p_target_geography_unit_id);
END;
$function$;

CREATE TABLE IF NOT EXISTS public.my_sadhna_area_announcements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL CHECK (length(btrim(title)) BETWEEN 1 AND 120),
  message text NOT NULL CHECK (length(btrim(message)) BETWEEN 1 AND 5000),
  target_geography_unit_id uuid REFERENCES public.geographic_units(id) ON DELETE RESTRICT,
  target_role_assignment_id uuid REFERENCES public.devotee_role_assignments(id) ON DELETE RESTRICT,
  created_by_devotee_id uuid NOT NULL REFERENCES public.devotees(id) ON DELETE RESTRICT,
  created_by_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  valid_until date,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((target_geography_unit_id IS NOT NULL) <> (target_role_assignment_id IS NOT NULL))
);
CREATE INDEX IF NOT EXISTS my_sadhna_area_announcements_scope_idx
  ON public.my_sadhna_area_announcements(target_geography_unit_id, created_at DESC)
  WHERE is_active = true AND target_geography_unit_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS my_sadhna_area_announcements_assignment_idx
  ON public.my_sadhna_area_announcements(target_role_assignment_id, created_at DESC)
  WHERE is_active = true AND target_role_assignment_id IS NOT NULL;

ALTER TABLE public.my_sadhna_area_announcements ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS my_sadhna_area_announcements_read_scoped
  ON public.my_sadhna_area_announcements;
CREATE POLICY my_sadhna_area_announcements_read_scoped
ON public.my_sadhna_area_announcements FOR SELECT TO authenticated
USING (
  is_active = true
  AND (valid_until IS NULL OR valid_until >= current_date)
  AND public.my_sadhna_user_matches_area_announcement(
    target_geography_unit_id, target_role_assignment_id
  )
);
REVOKE ALL ON public.my_sadhna_area_announcements FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.my_sadhna_area_announcements TO authenticated;

DO $realtime$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime')
     AND NOT EXISTS (
       SELECT 1 FROM pg_publication_tables
       WHERE pubname = 'supabase_realtime'
         AND schemaname = 'public'
         AND tablename = 'my_sadhna_area_announcements'
     ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.my_sadhna_area_announcements;
  END IF;
END;
$realtime$;

CREATE OR REPLACE FUNCTION public.my_sadhna_list_communication_geography(p_permission_code text)
RETURNS TABLE(id uuid, parent_id uuid, unit_type text, name text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501'; END IF;
  IF p_permission_code NOT IN ('announcements.create', 'calendar.events.create') THEN
    RAISE EXCEPTION 'Unsupported communication permission.';
  END IF;
  IF NOT public.my_sadhna_is_super_admin()
     AND NOT public.my_sadhna_has_permission(p_permission_code) THEN
    RAISE EXCEPTION 'You do not have permission to manage this area.' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
  SELECT g.id, g.parent_id, g.unit_type, g.name
  FROM public.geographic_units g
  WHERE g.is_active = true
    AND (public.my_sadhna_is_super_admin()
      OR public.my_sadhna_has_geography_scope(g.id, p_permission_code))
  ORDER BY g.unit_type, g.name
  LIMIT 3000;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_get_communications_capabilities()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT jsonb_build_object(
    'is_super_admin', public.my_sadhna_is_super_admin(),
    'can_create_comments', public.my_sadhna_is_super_admin() OR public.my_sadhna_has_permission('comments.create'),
    'can_create_announcements', public.my_sadhna_is_super_admin() OR public.my_sadhna_has_permission('announcements.create'),
    'can_create_events', public.my_sadhna_is_super_admin() OR public.my_sadhna_has_permission('calendar.events.create'),
    'can_manage_calendar', public.my_sadhna_is_super_admin()
  );
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_list_announcement_subordinates()
RETURNS TABLE(assignment_id uuid, devotee_id uuid, full_name text, role_name text, area_name text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE v_current_devotee uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501'; END IF;
  IF NOT public.my_sadhna_is_super_admin()
     AND NOT public.my_sadhna_has_permission('announcements.create') THEN
    RAISE EXCEPTION 'Announcement permission is required.' USING ERRCODE = '42501';
  END IF;
  v_current_devotee := public.my_sadhna_current_devotee_id();
  IF public.my_sadhna_is_super_admin() THEN
    RETURN QUERY
    SELECT a.id, a.devotee_id, d.full_name, r.display_name,
           coalesce(g.name, 'Reporting branch')
    FROM public.devotee_role_assignments a
    JOIN public.devotees d ON d.id = a.devotee_id
    JOIN public.app_roles r ON r.role_code = a.role_code AND r.role_kind = 'hierarchical'
    LEFT JOIN public.geographic_units g ON g.id = a.geography_unit_id
    WHERE a.is_active = true AND a.starts_on <= current_date
      AND (a.ends_on IS NULL OR a.ends_on >= current_date)
      AND a.devotee_id <> v_current_devotee
    ORDER BY d.full_name, r.hierarchy_level DESC
    LIMIT 3000;
    RETURN;
  END IF;
  RETURN QUERY
  WITH RECURSIVE sender_branch(id, supervisor_assignment_id, devotee_id, role_code, geography_unit_id) AS (
    SELECT a.id, a.supervisor_assignment_id, a.devotee_id, a.role_code, a.geography_unit_id
    FROM public.devotee_role_assignments a
    JOIN public.app_role_permissions rp ON rp.role_code = a.role_code
      AND rp.permission_code = 'announcements.create'
    WHERE a.devotee_id = v_current_devotee
      AND a.is_active = true AND a.starts_on <= current_date
      AND (a.ends_on IS NULL OR a.ends_on >= current_date)
    UNION ALL
    SELECT child.id, child.supervisor_assignment_id, child.devotee_id,
           child.role_code, child.geography_unit_id
    FROM public.devotee_role_assignments child
    JOIN sender_branch parent ON child.supervisor_assignment_id = parent.id
    WHERE child.is_active = true AND child.starts_on <= current_date
      AND (child.ends_on IS NULL OR child.ends_on >= current_date)
  )
  SELECT b.id, b.devotee_id, d.full_name, r.display_name,
         coalesce(g.name, 'Reporting branch')
  FROM sender_branch b
  JOIN public.devotees d ON d.id = b.devotee_id
  JOIN public.app_roles r ON r.role_code = b.role_code AND r.role_kind = 'hierarchical'
  LEFT JOIN public.geographic_units g ON g.id = b.geography_unit_id
  WHERE b.devotee_id <> v_current_devotee
  ORDER BY d.full_name, r.hierarchy_level DESC
  LIMIT 2000;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_create_area_announcement(
  p_title text,
  p_message text,
  p_target_geography_unit_id uuid DEFAULT NULL,
  p_valid_until date DEFAULT NULL,
  p_target_role_assignment_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501'; END IF;
  IF length(btrim(coalesce(p_title,''))) NOT BETWEEN 1 AND 120
     OR length(btrim(coalesce(p_message,''))) NOT BETWEEN 1 AND 5000 THEN
    RAISE EXCEPTION 'Enter a title (1–120 characters) and message (1–5000 characters).';
  END IF;
  IF p_valid_until IS NOT NULL AND p_valid_until < current_date THEN
    RAISE EXCEPTION 'Expiry date cannot be in the past.';
  END IF;
  IF (p_target_geography_unit_id IS NULL) = (p_target_role_assignment_id IS NULL) THEN
    RAISE EXCEPTION 'Choose exactly one target: a geographic area or a subordinate branch.';
  END IF;
  IF NOT public.my_sadhna_is_super_admin() THEN
    IF NOT public.my_sadhna_has_permission('announcements.create') THEN
      RAISE EXCEPTION 'Announcement permission is required.' USING ERRCODE = '42501';
    END IF;
    IF p_target_geography_unit_id IS NOT NULL
       AND NOT public.my_sadhna_has_geography_scope(p_target_geography_unit_id, 'announcements.create') THEN
      RAISE EXCEPTION 'You cannot publish announcements for this geographic area.' USING ERRCODE = '42501';
    END IF;
    IF p_target_role_assignment_id IS NOT NULL AND NOT EXISTS (
      WITH RECURSIVE sender_branch(id, supervisor_assignment_id) AS (
        SELECT a.id, a.supervisor_assignment_id
        FROM public.devotee_role_assignments a
        JOIN public.app_role_permissions rp ON rp.role_code = a.role_code
          AND rp.permission_code = 'announcements.create'
        WHERE a.devotee_id = public.my_sadhna_current_devotee_id()
          AND a.is_active = true AND a.starts_on <= current_date
          AND (a.ends_on IS NULL OR a.ends_on >= current_date)
        UNION ALL
        SELECT child.id, child.supervisor_assignment_id
        FROM public.devotee_role_assignments child
        JOIN sender_branch parent ON child.supervisor_assignment_id = parent.id
        WHERE child.is_active = true AND child.starts_on <= current_date
          AND (child.ends_on IS NULL OR child.ends_on >= current_date)
      )
      SELECT 1 FROM sender_branch WHERE id = p_target_role_assignment_id
    ) THEN
      RAISE EXCEPTION 'You can only target a subordinate within your reporting branch.' USING ERRCODE = '42501';
    END IF;
  END IF;
  INSERT INTO public.my_sadhna_area_announcements(
    title, message, target_geography_unit_id, target_role_assignment_id,
    created_by_devotee_id, created_by_user_id, valid_until
  ) VALUES (
    btrim(p_title), btrim(p_message), p_target_geography_unit_id, p_target_role_assignment_id,
    public.my_sadhna_current_devotee_id(), auth.uid(), p_valid_until
  ) RETURNING id INTO v_id;
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_list_area_announcements(p_limit integer DEFAULT 100)
RETURNS TABLE(
  id uuid, title text, message text, target_geography_unit_id uuid,
  target_role_assignment_id uuid, area_name text, author_name text,
  valid_until date, created_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501'; END IF;
  RETURN QUERY
  SELECT a.id, a.title, a.message, a.target_geography_unit_id,
         a.target_role_assignment_id,
         coalesce(g.name, target_devotee.full_name || ' and reporting branch'),
         author.full_name, a.valid_until, a.created_at
  FROM public.my_sadhna_area_announcements a
  LEFT JOIN public.geographic_units g ON g.id = a.target_geography_unit_id
  LEFT JOIN public.devotee_role_assignments target_assignment
    ON target_assignment.id = a.target_role_assignment_id
  LEFT JOIN public.devotees target_devotee ON target_devotee.id = target_assignment.devotee_id
  LEFT JOIN public.devotees author ON author.id = a.created_by_devotee_id
  WHERE a.is_active = true
    AND (a.valid_until IS NULL OR a.valid_until >= current_date)
    AND public.my_sadhna_user_matches_area_announcement(
      a.target_geography_unit_id, a.target_role_assignment_id
    )
  ORDER BY a.created_at DESC
  LIMIT greatest(1, least(coalesce(p_limit, 100), 200));
END;
$function$;

-- -----------------------------------------------------------------------------
-- C4. Area events and the location-aware Vaishnava calendar.
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.my_sadhna_area_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL CHECK (length(btrim(title)) BETWEEN 1 AND 160),
  description text NOT NULL DEFAULT '',
  category text NOT NULL DEFAULT 'Other Local Event',
  starts_at timestamptz NOT NULL,
  ends_at timestamptz,
  venue text NOT NULL DEFAULT '',
  location_details text NOT NULL DEFAULT '',
  target_geography_unit_id uuid NOT NULL REFERENCES public.geographic_units(id) ON DELETE RESTRICT,
  created_by_devotee_id uuid NOT NULL REFERENCES public.devotees(id) ON DELETE RESTRICT,
  created_by_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  is_cancelled boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (ends_at IS NULL OR ends_at >= starts_at)
);
CREATE INDEX IF NOT EXISTS my_sadhna_area_events_scope_start_idx
  ON public.my_sadhna_area_events(target_geography_unit_id, starts_at)
  WHERE is_cancelled = false;

ALTER TABLE public.my_sadhna_area_events ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS my_sadhna_area_events_read_scoped ON public.my_sadhna_area_events;
CREATE POLICY my_sadhna_area_events_read_scoped
ON public.my_sadhna_area_events FOR SELECT TO authenticated
USING (
  is_cancelled = false
  AND public.my_sadhna_user_matches_geography(target_geography_unit_id)
);
REVOKE ALL ON public.my_sadhna_area_events FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.my_sadhna_area_events TO authenticated;

CREATE OR REPLACE FUNCTION public.my_sadhna_create_area_event(
  p_title text,
  p_description text,
  p_category text,
  p_starts_at timestamptz,
  p_ends_at timestamptz,
  p_venue text,
  p_location_details text,
  p_target_geography_unit_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501'; END IF;
  IF length(btrim(coalesce(p_title,''))) NOT BETWEEN 1 AND 160 THEN
    RAISE EXCEPTION 'Event title must contain 1–160 characters.';
  END IF;
  IF p_starts_at IS NULL OR (p_ends_at IS NOT NULL AND p_ends_at < p_starts_at) THEN
    RAISE EXCEPTION 'Choose a valid event start and end time.';
  END IF;
  IF NOT public.my_sadhna_is_super_admin()
     AND (NOT public.my_sadhna_has_permission('calendar.events.create')
       OR NOT public.my_sadhna_has_geography_scope(p_target_geography_unit_id, 'calendar.events.create')) THEN
    RAISE EXCEPTION 'You cannot create events for this geographic area.' USING ERRCODE = '42501';
  END IF;
  INSERT INTO public.my_sadhna_area_events(
    title, description, category, starts_at, ends_at, venue, location_details,
    target_geography_unit_id, created_by_devotee_id, created_by_user_id
  ) VALUES (
    btrim(p_title), coalesce(p_description,''), coalesce(nullif(btrim(p_category),''),'Other Local Event'),
    p_starts_at, p_ends_at, coalesce(p_venue,''), coalesce(p_location_details,''),
    p_target_geography_unit_id, public.my_sadhna_current_devotee_id(), auth.uid()
  ) RETURNING id INTO v_id;
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_list_area_events(
  p_from timestamptz,
  p_to timestamptz,
  p_limit integer DEFAULT 250
)
RETURNS TABLE(
  id uuid, title text, description text, category text, starts_at timestamptz,
  ends_at timestamptz, venue text, location_details text,
  target_geography_unit_id uuid, area_name text, author_name text, can_cancel boolean
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501'; END IF;
  IF p_from IS NULL OR p_to IS NULL OR p_to <= p_from THEN
    RAISE EXCEPTION 'Choose a valid event date range.';
  END IF;
  RETURN QUERY
  SELECT e.id, e.title, e.description, e.category, e.starts_at, e.ends_at,
         e.venue, e.location_details, e.target_geography_unit_id, g.name, d.full_name,
         (e.created_by_user_id = auth.uid() OR public.my_sadhna_is_super_admin())
  FROM public.my_sadhna_area_events e
  JOIN public.geographic_units g ON g.id = e.target_geography_unit_id
  LEFT JOIN public.devotees d ON d.id = e.created_by_devotee_id
  WHERE e.is_cancelled = false
    AND e.starts_at < p_to
    AND coalesce(e.ends_at, e.starts_at) >= p_from
    AND public.my_sadhna_user_matches_geography(e.target_geography_unit_id)
  ORDER BY e.starts_at
  LIMIT greatest(1, least(coalesce(p_limit, 250), 500));
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_cancel_area_event(p_event_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE v_rows integer;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501'; END IF;
  UPDATE public.my_sadhna_area_events e
  SET is_cancelled = true, updated_at = now()
  WHERE e.id = p_event_id
    AND (e.created_by_user_id = auth.uid() OR public.my_sadhna_is_super_admin())
    AND (public.my_sadhna_is_super_admin()
      OR public.my_sadhna_has_geography_scope(e.target_geography_unit_id, 'calendar.events.create'));
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows = 0 THEN RAISE EXCEPTION 'Event not found or you cannot cancel it.' USING ERRCODE = '42501'; END IF;
  RETURN true;
END;
$function$;

CREATE TABLE IF NOT EXISTS public.my_sadhna_vaishnava_calendar_days (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  calendar_date date NOT NULL,
  region_code text NOT NULL DEFAULT 'IN-RJ',
  masa text NOT NULL DEFAULT '',
  paksha text NOT NULL DEFAULT '',
  tithi text NOT NULL DEFAULT '',
  nakshatra text NOT NULL DEFAULT '',
  festival_name text NOT NULL DEFAULT '',
  fasting_instruction text NOT NULL DEFAULT '',
  parana_start time,
  parana_end time,
  source_name text NOT NULL,
  source_reference text NOT NULL DEFAULT '',
  is_published boolean NOT NULL DEFAULT false,
  created_by_user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  updated_by_user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(region_code, calendar_date),
  CHECK (length(btrim(region_code)) BETWEEN 2 AND 24),
  CHECK (length(btrim(source_name)) BETWEEN 1 AND 160)
);
CREATE INDEX IF NOT EXISTS my_sadhna_vaishnava_calendar_region_date_idx
  ON public.my_sadhna_vaishnava_calendar_days(region_code, calendar_date)
  WHERE is_published = true;

ALTER TABLE public.my_sadhna_vaishnava_calendar_days ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS my_sadhna_vaishnava_calendar_read_published
  ON public.my_sadhna_vaishnava_calendar_days;
CREATE POLICY my_sadhna_vaishnava_calendar_read_published
ON public.my_sadhna_vaishnava_calendar_days FOR SELECT TO authenticated
USING (is_published = true OR public.my_sadhna_is_super_admin());
REVOKE ALL ON public.my_sadhna_vaishnava_calendar_days FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.my_sadhna_vaishnava_calendar_days TO authenticated;

CREATE OR REPLACE FUNCTION public.my_sadhna_list_vaishnava_calendar_days(
  p_from date,
  p_to date,
  p_region_code text DEFAULT 'IN-RJ'
)
RETURNS TABLE(
  calendar_date date, region_code text, masa text, paksha text, tithi text,
  nakshatra text, festival_name text, fasting_instruction text,
  parana_start time, parana_end time, source_name text, source_reference text, is_published boolean
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501'; END IF;
  IF p_from IS NULL OR p_to IS NULL OR p_to < p_from THEN
    RAISE EXCEPTION 'Choose a valid calendar date range.';
  END IF;
  RETURN QUERY
  SELECT c.calendar_date, c.region_code, c.masa, c.paksha, c.tithi, c.nakshatra,
         c.festival_name, c.fasting_instruction, c.parana_start, c.parana_end,
         c.source_name, c.source_reference, c.is_published
  FROM public.my_sadhna_vaishnava_calendar_days c
  WHERE c.region_code = coalesce(nullif(btrim(p_region_code), ''), 'IN-RJ')
    AND c.calendar_date BETWEEN p_from AND p_to
    AND (c.is_published = true OR public.my_sadhna_is_super_admin())
  ORDER BY c.calendar_date;
END;
$function$;

-- Only Super Admin can publish or correct verified panchanga/calendar records.
CREATE OR REPLACE FUNCTION public.my_sadhna_admin_upsert_vaishnava_calendar_day(
  p_calendar_date date,
  p_region_code text,
  p_masa text,
  p_paksha text,
  p_tithi text,
  p_nakshatra text,
  p_festival_name text,
  p_fasting_instruction text,
  p_parana_start time,
  p_parana_end time,
  p_source_name text,
  p_source_reference text,
  p_is_published boolean DEFAULT false
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE v_id uuid;
BEGIN
  IF NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'Only Super Admin can manage the Vaishnava calendar.' USING ERRCODE = '42501';
  END IF;
  IF p_calendar_date IS NULL OR length(btrim(coalesce(p_region_code,''))) NOT BETWEEN 2 AND 24 THEN
    RAISE EXCEPTION 'Calendar date and region code are required.';
  END IF;
  IF length(btrim(coalesce(p_source_name,''))) = 0 THEN
    RAISE EXCEPTION 'Provide the verified calendar source name before saving.';
  END IF;
  IF p_parana_start IS NOT NULL AND p_parana_end IS NOT NULL AND p_parana_end < p_parana_start THEN
    RAISE EXCEPTION 'Parana end time cannot be earlier than the start time.';
  END IF;
  INSERT INTO public.my_sadhna_vaishnava_calendar_days(
    calendar_date, region_code, masa, paksha, tithi, nakshatra, festival_name,
    fasting_instruction, parana_start, parana_end, source_name, source_reference,
    is_published, created_by_user_id, updated_by_user_id
  ) VALUES (
    p_calendar_date, upper(btrim(p_region_code)), coalesce(p_masa,''), coalesce(p_paksha,''),
    coalesce(p_tithi,''), coalesce(p_nakshatra,''), coalesce(p_festival_name,''),
    coalesce(p_fasting_instruction,''), p_parana_start, p_parana_end,
    btrim(p_source_name), coalesce(p_source_reference,''), coalesce(p_is_published,false),
    auth.uid(), auth.uid()
  )
  ON CONFLICT (region_code, calendar_date) DO UPDATE SET
    masa = EXCLUDED.masa, paksha = EXCLUDED.paksha, tithi = EXCLUDED.tithi,
    nakshatra = EXCLUDED.nakshatra, festival_name = EXCLUDED.festival_name,
    fasting_instruction = EXCLUDED.fasting_instruction,
    parana_start = EXCLUDED.parana_start, parana_end = EXCLUDED.parana_end,
    source_name = EXCLUDED.source_name, source_reference = EXCLUDED.source_reference,
    is_published = EXCLUDED.is_published, updated_by_user_id = auth.uid(), updated_at = now()
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$function$;

-- -----------------------------------------------------------------------------
-- Existing inbox now includes authorized area announcements without changing
-- the legacy notification_broadcasts audience rules or the return signature.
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
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_role text;
  v_preacher_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  SELECT p.role::text, p.preacher_id INTO v_role, v_preacher_id
  FROM public.profiles p WHERE p.id = auth.uid();
  IF v_role IS NULL THEN RAISE EXCEPTION 'Profile not found.' USING ERRCODE = '42501'; END IF;

  RETURN QUERY
  SELECT feed.id, feed.title, feed.body, feed.sender_name, feed.created_at
  FROM (
    SELECT nb.id, nb.title::text, nb.body::text,
           coalesce(sender.full_name::text, 'My Sadhna')::text AS sender_name,
           nb.created_at
    FROM public.notification_broadcasts nb
    LEFT JOIN public.profiles sender ON sender.id = nb.sender_id
    WHERE nb.sender_id = auth.uid()
      OR v_role IN ('admin', 'super_admin')
      OR nb.target_group = 'all'
      OR (nb.target_group = 'all_preachers' AND v_role = 'preacher')
      OR (nb.target_group = 'all_counsellees' AND v_role = 'counselee')
      OR (nb.target_group IN ('specific_preacher_counsellees', 'my_counsellees')
        AND v_role = 'counselee' AND v_preacher_id = nb.target_preacher_id)
    UNION ALL
    SELECT a.id, a.title, a.message,
           coalesce(d.full_name, 'Area coordinator')::text AS sender_name,
           a.created_at
    FROM public.my_sadhna_area_announcements a
    LEFT JOIN public.devotees d ON d.id = a.created_by_devotee_id
    WHERE a.is_active = true
      AND (a.valid_until IS NULL OR a.valid_until >= current_date)
      AND public.my_sadhna_user_matches_area_announcement(
        a.target_geography_unit_id, a.target_role_assignment_id
      )
  ) AS feed
  ORDER BY feed.created_at DESC
  LIMIT 50;
END;
$function$;

-- -----------------------------------------------------------------------------
-- Explicit function privileges. No client receives service-role privileges.
-- -----------------------------------------------------------------------------
DO $grants$
DECLARE r record;
BEGIN
  FOR r IN
    SELECT p.oid::regprocedure AS signature
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname IN (
      'my_sadhna_user_matches_geography',
      'my_sadhna_user_matches_area_announcement',
      'my_sadhna_list_announcement_subordinates',
      'my_sadhna_list_commentable_devotees',
      'my_sadhna_list_private_comments',
      'my_sadhna_create_private_comment',
      'my_sadhna_update_private_comment',
      'my_sadhna_list_communication_geography',
      'my_sadhna_get_communications_capabilities',
      'my_sadhna_create_area_announcement',
      'my_sadhna_list_area_announcements',
      'my_sadhna_create_area_event',
      'my_sadhna_list_area_events',
      'my_sadhna_cancel_area_event',
      'my_sadhna_list_vaishnava_calendar_days',
      'my_sadhna_admin_upsert_vaishnava_calendar_day'
    )
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', r.signature);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', r.signature);
  END LOOP;
END;
$grants$;

-- The existing no-argument inbox RPC remains available to authenticated clients.
REVOKE ALL ON FUNCTION public.get_user_notification_feed() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_user_notification_feed() TO authenticated;

COMMIT;

-- Read-only verification. It does not alter any data.
SELECT jsonb_build_object(
  'phase_c3_c4', 'completed',
  'private_comment_subject_excluded', EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname='public' AND tablename='devotee_private_comments'
      AND policyname='my_sadhna_private_comments_read_author_superiors'
  ),
  'area_announcements_table', to_regclass('public.my_sadhna_area_announcements') IS NOT NULL,
  'area_events_table', to_regclass('public.my_sadhna_area_events') IS NOT NULL,
  'vaishnava_calendar_table', to_regclass('public.my_sadhna_vaishnava_calendar_days') IS NOT NULL,
  'create_private_comment_rpc', to_regprocedure('public.my_sadhna_create_private_comment(uuid,text)') IS NOT NULL,
  'list_private_comments_rpc', to_regprocedure('public.my_sadhna_list_private_comments(uuid)') IS NOT NULL,
  'create_area_announcement_rpc', to_regprocedure('public.my_sadhna_create_area_announcement(text,text,uuid,date,uuid)') IS NOT NULL,
  'list_announcement_subordinates_rpc', to_regprocedure('public.my_sadhna_list_announcement_subordinates()') IS NOT NULL,
  'create_area_event_rpc', to_regprocedure('public.my_sadhna_create_area_event(text,text,text,timestamptz,timestamptz,text,text,uuid)') IS NOT NULL,
  'list_area_events_rpc', to_regprocedure('public.my_sadhna_list_area_events(timestamptz,timestamptz,integer)') IS NOT NULL,
  'calendar_list_rpc', to_regprocedure('public.my_sadhna_list_vaishnava_calendar_days(date,date,text)') IS NOT NULL,
  'calendar_admin_upsert_rpc', to_regprocedure('public.my_sadhna_admin_upsert_vaishnava_calendar_day(date,text,text,text,text,text,text,text,time,time,text,text,boolean)') IS NOT NULL,
  'notification_feed_extended', to_regprocedure('public.get_user_notification_feed()') IS NOT NULL,
  'notification_feed_includes_area_announcements', position('my_sadhna_area_announcements' in pg_get_functiondef('public.get_user_notification_feed()'::regprocedure)) > 0,
  'notification_feed_uses_target_branch_guard', position('my_sadhna_user_matches_area_announcement' in pg_get_functiondef('public.get_user_notification_feed()'::regprocedure)) > 0
) AS phase_c3_c4_verification;
