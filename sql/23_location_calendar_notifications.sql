-- My Sadhna: location-resolved calendar + live in-app event/observance feed.
-- Safe additive migration: preserves existing tables, data, RPC authorization and RLS.

BEGIN;

CREATE TABLE IF NOT EXISTS public.my_sadhna_calendar_region_mappings (
  state_geography_unit_id uuid PRIMARY KEY
    REFERENCES public.geographic_units(id) ON DELETE RESTRICT,
  region_code text NOT NULL UNIQUE
    CHECK (region_code = upper(btrim(region_code))
       AND region_code ~ '^[A-Z0-9-]{2,24}$'),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.my_sadhna_calendar_region_mappings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.my_sadhna_calendar_region_mappings FROM PUBLIC, anon, authenticated;

-- Existing verified Rajasthan dataset only. Never infer another state's calendar code.
INSERT INTO public.my_sadhna_calendar_region_mappings(state_geography_unit_id, region_code)
SELECT id, 'IN-RJ'
FROM public.geographic_units
WHERE unit_type = 'state' AND lower(btrim(name)) = 'rajasthan' AND is_active = true
ON CONFLICT (state_geography_unit_id) DO UPDATE
SET region_code = EXCLUDED.region_code, updated_at = now();

CREATE OR REPLACE FUNCTION public.my_sadhna_get_my_calendar_region()
RETURNS TABLE(
  region_code text,
  region_name text,
  residential_geography_name text,
  calendar_data_available boolean
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  WITH RECURSIVE profile_location AS (
    SELECT p.geography_unit_id AS id
    FROM public.profiles p
    WHERE p.id = auth.uid()
      AND p.geography_unit_id IS NOT NULL
  ),
  ancestors AS (
    SELECT g.id, g.parent_id, g.unit_type, g.name, 0 AS depth
    FROM public.geographic_units g
    JOIN profile_location p ON p.id = g.id
    WHERE g.is_active = true
    UNION ALL
    SELECT parent.id, parent.parent_id, parent.unit_type, parent.name, child.depth + 1
    FROM public.geographic_units parent
    JOIN ancestors child ON child.parent_id = parent.id
    WHERE parent.is_active = true AND child.depth < 20
  ),
  state_location AS (
    SELECT a.id, a.name
    FROM ancestors a
    WHERE a.unit_type = 'state'
    ORDER BY a.depth DESC
    LIMIT 1
  ),
  residential_location AS (
    SELECT g.name
    FROM public.profiles p
    JOIN public.geographic_units g ON g.id = p.geography_unit_id
    WHERE p.id = auth.uid()
  )
  SELECT
    m.region_code,
    s.name,
    r.name,
    EXISTS (
      SELECT 1
      FROM public.my_sadhna_vaishnava_calendar_days c
      WHERE c.region_code = m.region_code
        AND c.is_published = true
    )
  FROM state_location s
  LEFT JOIN public.my_sadhna_calendar_region_mappings m
    ON m.state_geography_unit_id = s.id
  LEFT JOIN residential_location r ON true
  WHERE auth.uid() IS NOT NULL
  UNION ALL
  SELECT NULL::text, NULL::text, NULL::text, false
  WHERE auth.uid() IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM profile_location);
$function$;

CREATE OR REPLACE FUNCTION public.my_sadhna_admin_set_calendar_region(
  p_state_geography_unit_id uuid,
  p_region_code text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_code text := upper(btrim(coalesce(p_region_code, '')));
BEGIN
  IF NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'Only Super Admin can configure calendar regions.'
      USING ERRCODE = '42501';
  END IF;
  IF p_state_geography_unit_id IS NULL OR v_code !~ '^[A-Z0-9-]{2,24}$' THEN
    RAISE EXCEPTION 'Choose a state and a valid verified region code.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.geographic_units
    WHERE id = p_state_geography_unit_id
      AND unit_type = 'state' AND is_active = true
  ) THEN
    RAISE EXCEPTION 'The selected geography is not an active state.';
  END IF;
  INSERT INTO public.my_sadhna_calendar_region_mappings(
    state_geography_unit_id, region_code
  ) VALUES (p_state_geography_unit_id, v_code)
  ON CONFLICT (state_geography_unit_id) DO UPDATE
  SET region_code = EXCLUDED.region_code, updated_at = now();
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_get_my_calendar_region() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_get_my_calendar_region() TO authenticated;
REVOKE ALL ON FUNCTION public.my_sadhna_admin_set_calendar_region(uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.my_sadhna_admin_set_calendar_region(uuid,text) TO authenticated;

-- Preserve the existing inbox signature and announcement targeting rules;
-- add geographically scoped local events and published calendar observances.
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

  SELECT p.role::text, p.preacher_id
  INTO v_role, v_preacher_id
  FROM public.profiles p
  WHERE p.id = auth.uid();

  IF v_role IS NULL THEN
    RAISE EXCEPTION 'Profile not found.' USING ERRCODE = '42501';
  END IF;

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

    SELECT a.id, a.title::text, a.message::text,
      coalesce(d.full_name, 'Area coordinator')::text,
      a.created_at
    FROM public.my_sadhna_area_announcements a
    LEFT JOIN public.devotees d ON d.id = a.created_by_devotee_id
    WHERE a.is_active = true
      AND (a.valid_until IS NULL OR a.valid_until >= current_date)
      AND public.my_sadhna_user_matches_area_announcement(
        a.target_geography_unit_id, a.target_role_assignment_id
      )

    UNION ALL

    SELECT e.id, ('Local event: ' || e.title)::text,
      concat_ws(E'\n',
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

    UNION ALL

    SELECT c.id,
      coalesce(nullif(c.festival_name, ''), 'Vaishnava calendar observance')::text,
      concat_ws(E'\n',
        nullif(concat_ws(' • ', c.masa, c.paksha, c.tithi), ''),
        nullif(c.fasting_instruction, ''),
        CASE
          WHEN c.parana_start IS NOT NULL OR c.parana_end IS NOT NULL
          THEN 'Parana: ' || coalesce(to_char(c.parana_start, 'HH12:MI AM'), '—')
            || ' – ' || coalesce(to_char(c.parana_end, 'HH12:MI AM'), '—')
          ELSE NULL
        END
      )::text,
      'Vaishnava Calendar'::text,
      c.created_at
    FROM public.my_sadhna_vaishnava_calendar_days c
    JOIN public.my_sadhna_calendar_region_mappings m
      ON m.region_code = c.region_code
    JOIN public.profiles p ON p.id = auth.uid()
    JOIN public.geographic_units residential ON residential.id = p.geography_unit_id
    WHERE c.is_published = true
      AND c.calendar_date BETWEEN current_date - 7 AND current_date + 30
      AND EXISTS (
        WITH RECURSIVE ancestors(id, parent_id, unit_type, depth) AS (
          SELECT g.id, g.parent_id, g.unit_type, 0
          FROM public.geographic_units g
          WHERE g.id = residential.id AND g.is_active = true
          UNION ALL
          SELECT parent.id, parent.parent_id, parent.unit_type, child.depth + 1
          FROM public.geographic_units parent
          JOIN ancestors child ON child.parent_id = parent.id
          WHERE parent.is_active = true AND child.depth < 20
        )
        SELECT 1 FROM ancestors a
        WHERE a.unit_type = 'state' AND a.id = m.state_geography_unit_id
      )
  ) AS feed
  ORDER BY feed.created_at DESC
  LIMIT 50;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_user_notification_feed() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_user_notification_feed() TO authenticated;


-- Return only the signed-in preacher's own assigned counselee circle.
CREATE OR REPLACE FUNCTION public.my_sadhna_list_my_counselee_locations()
RETURNS TABLE(
  counselee_user_id uuid,
  full_name text,
  city text,
  state text,
  geography_name text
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

  SELECT p.role::text, p.preacher_id
  INTO v_role, v_preacher_id
  FROM public.profiles p
  WHERE p.id = auth.uid();

  IF v_role <> 'preacher' OR v_preacher_id IS NULL THEN
    RETURN;
  END IF;

  RETURN QUERY
  SELECT p.id, p.full_name::text, p.city::text, p.state::text, g.name::text
  FROM public.profiles p
  LEFT JOIN public.geographic_units g ON g.id = p.geography_unit_id
  WHERE p.role::text = 'counselee'
    AND p.preacher_id = v_preacher_id
    AND coalesce(p.is_approved, true) = true
  ORDER BY p.full_name
  LIMIT 1000;
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_list_my_counselee_locations() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_list_my_counselee_locations() TO authenticated;

-- Realtime refresh sources. The notification feed remains the authorization
-- boundary; clients only receive a signal to refetch their own scoped feed.
DO $realtime$
DECLARE
  v_table text;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    FOREACH v_table IN ARRAY ARRAY[
      'my_sadhna_area_events',
      'my_sadhna_vaishnava_calendar_days'
    ] LOOP
      IF NOT EXISTS (
        SELECT 1 FROM pg_publication_tables
        WHERE pubname = 'supabase_realtime'
          AND schemaname = 'public'
          AND tablename = v_table
      ) THEN
        EXECUTE format(
          'ALTER PUBLICATION supabase_realtime ADD TABLE public.%I',
          v_table
        );
      END IF;
    END LOOP;
  END IF;
END;
$realtime$;

COMMIT;

-- Verification
SELECT jsonb_build_object(
  'calendar_region_rpc', to_regprocedure('public.my_sadhna_get_my_calendar_region()') IS NOT NULL,
  'calendar_region_mapping_table', to_regclass('public.my_sadhna_calendar_region_mappings') IS NOT NULL,
  'admin_region_mapping_rpc', to_regprocedure('public.my_sadhna_admin_set_calendar_region(uuid,text)') IS NOT NULL,
  'notification_feed_has_events', position('my_sadhna_area_events' in pg_get_functiondef('public.get_user_notification_feed()'::regprocedure)) > 0,
  'notification_feed_has_calendar', position('my_sadhna_vaishnava_calendar_days' in pg_get_functiondef('public.get_user_notification_feed()'::regprocedure)) > 0
) AS my_sadhna_location_notification_verification;
