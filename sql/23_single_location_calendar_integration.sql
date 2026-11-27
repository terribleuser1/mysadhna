-- My Sadhna: single-profile-location calendar and communications integration.
-- The user's only location remains profiles.geography_unit_id.
-- The mapping table below stores state -> calendar dataset metadata, NOT user preferences.

BEGIN;

CREATE TABLE IF NOT EXISTS public.my_sadhna_calendar_region_mappings (
  state_geography_unit_id uuid PRIMARY KEY
    REFERENCES public.geographic_units(id) ON DELETE RESTRICT,
  region_code text NOT NULL
    CHECK (region_code = upper(btrim(region_code))
       AND region_code ~ '^[A-Z0-9-]{2,24}$'),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.my_sadhna_calendar_region_mappings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.my_sadhna_calendar_region_mappings FROM PUBLIC, anon, authenticated;

-- Rajasthan's official LGD state code is 8 in the existing verified geography import.
-- This seeds only that known region. Future states are added as verified calendar datasets arrive.
INSERT INTO public.my_sadhna_calendar_region_mappings(state_geography_unit_id, region_code)
SELECT id, 'IN-RJ'
FROM public.geographic_units
WHERE unit_type = 'state'
  AND lgd_code = '8'
  AND code_source = 'lgd'
  AND is_active = true
ON CONFLICT (state_geography_unit_id) DO UPDATE
SET region_code = EXCLUDED.region_code, updated_at = now();


-- Prevent the legacy calendar RPC from silently defaulting an unresolved
-- user's region to Rajasthan. Callers must pass a server-resolved region code.
CREATE OR REPLACE FUNCTION public.my_sadhna_list_vaishnava_calendar_days(
  p_from date,
  p_to date,
  p_region_code text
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
DECLARE
  v_my_region_code text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  IF p_from IS NULL OR p_to IS NULL OR p_to < p_from THEN
    RAISE EXCEPTION 'Choose a valid calendar date range.';
  END IF;
  IF nullif(btrim(p_region_code), '') IS NULL THEN
    RAISE EXCEPTION 'A verified calendar region must be resolved from the saved profile location.';
  END IF;

  IF NOT public.my_sadhna_is_super_admin() THEN
    SELECT r.region_code
      INTO v_my_region_code
    FROM public.my_sadhna_get_my_calendar_region() AS r;

    IF v_my_region_code IS NULL
       OR upper(btrim(p_region_code)) <> v_my_region_code THEN
      RAISE EXCEPTION 'You can only access the calendar for your saved residential location.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN QUERY
  SELECT c.calendar_date, c.region_code, c.masa, c.paksha, c.tithi, c.nakshatra,
         c.festival_name, c.fasting_instruction, c.parana_start, c.parana_end,
         c.source_name, c.source_reference, c.is_published
  FROM public.my_sadhna_vaishnava_calendar_days c
  WHERE c.region_code = upper(btrim(p_region_code))
    AND c.calendar_date BETWEEN p_from AND p_to
    AND (c.is_published = true OR public.my_sadhna_is_super_admin())
  ORDER BY c.calendar_date;
END;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_list_vaishnava_calendar_days(date,date,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_list_vaishnava_calendar_days(date,date,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.my_sadhna_get_my_calendar_region()
RETURNS TABLE(
  region_code text,
  region_name text,
  residential_location_name text,
  calendar_data_available boolean
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  WITH RECURSIVE profile_location AS (
    SELECT p.geography_unit_id, g.name AS residential_name
    FROM public.profiles p
    LEFT JOIN public.geographic_units g ON g.id = p.geography_unit_id
    WHERE p.id = auth.uid()
  ),
  ancestors AS (
    SELECT g.id, g.parent_id, g.unit_type, g.name, 0 AS depth
    FROM public.geographic_units g
    JOIN profile_location p ON p.geography_unit_id = g.id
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
  )
  SELECT
    m.region_code,
    s.name,
    p.residential_name,
    coalesce((
      SELECT EXISTS (
        SELECT 1
        FROM public.my_sadhna_vaishnava_calendar_days c
        WHERE c.region_code = m.region_code AND c.is_published = true
      )
    ), false)
  FROM (SELECT 1) AS singleton
  LEFT JOIN profile_location p ON true
  LEFT JOIN state_location s ON true
  LEFT JOIN public.my_sadhna_calendar_region_mappings m
    ON m.state_geography_unit_id = s.id
  WHERE auth.uid() IS NOT NULL;
$function$;

REVOKE ALL ON FUNCTION public.my_sadhna_get_my_calendar_region() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_get_my_calendar_region() TO authenticated;

-- Preserve the existing inbox return signature and all legacy audience rules.
-- Add area events using the existing authenticated geography matcher.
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
  ) AS feed
  ORDER BY feed.created_at DESC
  LIMIT 50;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_user_notification_feed() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_user_notification_feed() TO authenticated;

-- Realtime is a refresh signal only. The scoped RPCs above remain the data boundary.
DO $realtime$
DECLARE
  v_table text;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    FOREACH v_table IN ARRAY ARRAY[
      'profiles',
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

SELECT jsonb_build_object(
  'region_mapping_table', to_regclass('public.my_sadhna_calendar_region_mappings') IS NOT NULL,
  'my_region_rpc', to_regprocedure('public.my_sadhna_get_my_calendar_region()') IS NOT NULL,
  'notification_feed_includes_events',
    position('my_sadhna_area_events' in pg_get_functiondef('public.get_user_notification_feed()'::regprocedure)) > 0,
  'realtime_profiles_enabled', EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'profiles'
  ),
  'realtime_events_enabled', EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'my_sadhna_area_events'
  ),
  'realtime_calendar_enabled', EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'my_sadhna_vaishnava_calendar_days'
  )
) AS my_sadhna_location_integration_verification;
