-- My Sadhna: additive profile and statistics migration.
-- Safe to run more than once. Does not delete profiles, users, or sadhana rows.

BEGIN;

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS city text,
  ADD COLUMN IF NOT EXISTS state text,
  ADD COLUMN IF NOT EXISTS avatar_url text;

-- Preserve old free-text location data as a starting city value without
-- guessing the state. Existing non-empty city values are never overwritten.
UPDATE public.profiles
SET city = NULLIF(btrim(split_part(address, ',', 1)), '')
WHERE (city IS NULL OR btrim(city) = '')
  AND address IS NOT NULL
  AND btrim(address) <> '';

-- Backfill Google profile photos only where the profile has no saved URL.
UPDATE public.profiles AS p
SET avatar_url = COALESCE(
  NULLIF(u.raw_user_meta_data ->> 'avatar_url', ''),
  NULLIF(u.raw_user_meta_data ->> 'picture', '')
)
FROM auth.users AS u
WHERE p.id = u.id
  AND (p.avatar_url IS NULL OR btrim(p.avatar_url) = '')
  AND COALESCE(
    NULLIF(u.raw_user_meta_data ->> 'avatar_url', ''),
    NULLIF(u.raw_user_meta_data ->> 'picture', '')
  ) IS NOT NULL;

CREATE INDEX IF NOT EXISTS sadhana_entries_user_date_idx
  ON public.sadhana_entries (user_id, entry_date DESC);

CREATE INDEX IF NOT EXISTS profiles_preacher_id_idx
  ON public.profiles (preacher_id);

-- Full-history aggregates for the signed-in devotee. Recent rows are still
-- fetched separately by the app for charts and the heatmap.
CREATE OR REPLACE FUNCTION public.get_personal_sadhana_summary(p_user_id uuid)
RETURNS TABLE (
  total_sp numeric,
  average_sp numeric,
  total_rounds bigint,
  total_days bigint,
  current_streak bigint,
  longest_streak bigint
)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_today date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
BEGIN
  IF auth.uid() IS NULL OR auth.uid() <> p_user_id THEN
    RAISE EXCEPTION 'Not authorized to read this sadhana summary'
      USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  WITH daily_dates AS (
    SELECT DISTINCT se.entry_date::date AS entry_day
    FROM public.sadhana_entries AS se
    WHERE se.user_id = p_user_id
  ),
  grouped_dates AS (
    SELECT
      entry_day,
      entry_day - (row_number() OVER (ORDER BY entry_day))::integer AS streak_group
    FROM daily_dates
  ),
  streaks AS (
    SELECT
      streak_group,
      count(*)::bigint AS streak_length,
      max(entry_day) AS streak_end
    FROM grouped_dates
    GROUP BY streak_group
  ),
  aggregates AS (
    SELECT
      COALESCE(sum(se.calculated_score), 0)::numeric AS sp_total,
      COALESCE(avg(se.calculated_score), 0)::numeric AS sp_average,
      COALESCE(sum(se.chanting_rounds), 0)::bigint AS rounds_total,
      count(*)::bigint AS days_total
    FROM public.sadhana_entries AS se
    WHERE se.user_id = p_user_id
  ),
  latest AS (
    SELECT max(entry_day) AS last_day FROM daily_dates
  )
  SELECT
    aggregates.sp_total,
    aggregates.sp_average,
    aggregates.rounds_total,
    aggregates.days_total,
    CASE
      WHEN latest.last_day >= v_today - 1 THEN COALESCE((
        SELECT streaks.streak_length
        FROM streaks
        WHERE streaks.streak_end = latest.last_day
      ), 0)
      ELSE 0
    END AS active_streak,
    COALESCE((SELECT max(streak_length) FROM streaks), 0) AS best_streak
  FROM aggregates
  CROSS JOIN latest;
END;
$$;

REVOKE ALL ON FUNCTION public.get_personal_sadhana_summary(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_personal_sadhana_summary(uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
