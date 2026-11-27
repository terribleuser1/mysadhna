-- My Sadhna leaderboard correction
-- Run in Supabase SQL Editor. Replaces only the leaderboard RPC.
-- It preserves the existing result shape and period/circle filters, but ranks
-- counselees only. Preachers and administrators are excluded at the database
-- layer, before rank calculation.

CREATE OR REPLACE FUNCTION public.get_top_rankings(
  p_period_type text,
  p_preacher_id uuid DEFAULT NULL::uuid
)
RETURNS TABLE(
  rank bigint,
  user_id uuid,
  devotee_name text,
  preacher_id uuid,
  preacher_title text,
  preacher_suffix text,
  total_sp numeric,
  total_rounds bigint,
  is_current_user boolean,
  avatar_badge text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_start_date date;
  v_today date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.'
      USING ERRCODE = '42501';
  END IF;

  IF p_period_type = 'weekly' THEN
    v_start_date := v_today - EXTRACT(DOW FROM v_today)::integer;
  ELSIF p_period_type = 'monthly' THEN
    v_start_date := DATE_TRUNC('month', v_today)::date;
  ELSE
    RAISE EXCEPTION 'Invalid period type. Use weekly or monthly.';
  END IF;

  RETURN QUERY
  WITH user_stats AS (
    SELECT
      se.user_id,
      COALESCE(SUM(se.calculated_score), 0)::numeric AS calc_sp,
      COALESCE(SUM(se.chanting_rounds), 0)::bigint AS calc_rounds
    FROM public.sadhana_entries AS se
    WHERE se.entry_date >= v_start_date
      AND se.entry_date < v_today + 1
    GROUP BY se.user_id
  ),
  ranked AS (
    SELECT
      DENSE_RANK() OVER (
        ORDER BY COALESCE(us.calc_sp, 0) DESC,
                 COALESCE(us.calc_rounds, 0) DESC
      )::bigint AS item_rank,
      p.id AS item_user_id,
      CASE
        WHEN p.hide_name_on_leaderboard = true AND p.id <> auth.uid()
          THEN SUBSTRING(COALESCE(p.full_name::text, 'Devotee') FROM 1 FOR 1) || '***'
        ELSE COALESCE(p.full_name::text, 'Devotee')
      END::text AS item_devotee_name,
      p.preacher_id AS item_preacher_id,
      COALESCE(pr.display_title::text, 'General Circle')::text AS item_preacher_title,
      COALESCE(pr.code_suffix::text, 'GEN')::text AS item_preacher_suffix,
      COALESCE(us.calc_sp, 0)::numeric AS item_total_sp,
      COALESCE(us.calc_rounds, 0)::bigint AS item_total_rounds,
      (p.id = auth.uid())::boolean AS item_is_current_user,
      COALESCE(p.avatar_badge::text, '📿')::text AS item_avatar_badge
    FROM public.profiles AS p
    LEFT JOIN user_stats AS us ON p.id = us.user_id
    LEFT JOIN public.preachers AS pr ON p.preacher_id = pr.id
    WHERE p.role::text = 'counselee'
      AND (p_preacher_id IS NULL OR p.preacher_id = p_preacher_id)
  )
  SELECT
    r.item_rank,
    r.item_user_id,
    r.item_devotee_name,
    r.item_preacher_id,
    r.item_preacher_title,
    r.item_preacher_suffix,
    r.item_total_sp,
    r.item_total_rounds,
    r.item_is_current_user,
    r.item_avatar_badge
  FROM ranked AS r
  WHERE r.item_rank <= 10 OR r.item_is_current_user = true
  ORDER BY r.item_rank ASC, r.item_total_sp DESC, r.item_total_rounds DESC;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_top_rankings(text, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_top_rankings(text, uuid) FROM anon;
GRANT EXECUTE ON FUNCTION public.get_top_rankings(text, uuid) TO authenticated;



-- Return only profile photos for leaderboard counselees. This avoids granting
-- global SELECT access to profiles merely to display Google avatars. If a user
-- hides their name on the leaderboard, hide their photo from other users too.
CREATE OR REPLACE FUNCTION public.get_leaderboard_avatars(p_user_ids uuid[])
RETURNS TABLE(user_id uuid, avatar_url text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  IF p_user_ids IS NULL OR cardinality(p_user_ids) > 100 THEN
    RAISE EXCEPTION 'A maximum of 100 user IDs may be requested.' USING ERRCODE = '22023';
  END IF;

  RETURN QUERY
  SELECT p.id, p.avatar_url::text
  FROM public.profiles p
  WHERE p.id = ANY(p_user_ids)
    AND p.role::text = 'counselee'
    AND NULLIF(BTRIM(p.avatar_url), '') IS NOT NULL
    AND (p.hide_name_on_leaderboard = false OR p.id = auth.uid());
END;
$function$;

REVOKE ALL ON FUNCTION public.get_leaderboard_avatars(uuid[]) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_leaderboard_avatars(uuid[]) FROM anon;
GRANT EXECUTE ON FUNCTION public.get_leaderboard_avatars(uuid[]) TO authenticated;

NOTIFY pgrst, 'reload schema';
