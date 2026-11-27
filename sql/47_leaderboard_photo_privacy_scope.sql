-- Enforce leaderboard photo privacy at the photo-reference RPC boundary.
-- Profile context retains authorized staff access.
-- Leaderboard context follows the same privacy rule as get_top_rankings.

BEGIN;

CREATE OR REPLACE FUNCTION public.my_sadhna_get_profile_photo_refs(
  p_user_ids uuid[],
  p_context text DEFAULT 'profile'
)
RETURNS TABLE(
  user_id uuid,
  avatar_url text,
  avatar_storage_path text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.'
      USING ERRCODE = '42501';
  END IF;

  IF p_user_ids IS NULL
     OR cardinality(p_user_ids) = 0
     OR cardinality(p_user_ids) > 100 THEN
    RAISE EXCEPTION 'Request between 1 and 100 profile IDs.'
      USING ERRCODE = '22023';
  END IF;

  IF p_context IS NULL
     OR p_context NOT IN ('profile', 'leaderboard') THEN
    RAISE EXCEPTION 'Invalid photo access context.'
      USING ERRCODE = '22023';
  END IF;

  RETURN QUERY
  SELECT p.id, p.avatar_url, p.avatar_storage_path
  FROM public.profiles p
  WHERE p.id = ANY(p_user_ids)
    AND CASE p_context
      WHEN 'leaderboard' THEN
        (
          p.id = auth.uid()
          OR p.hide_photo_on_leaderboard = false
        )
      WHEN 'profile' THEN
        (
          p.id = auth.uid()
          OR p.hide_photo_on_leaderboard = false
          OR public.my_sadhna_is_admin()
          OR public.my_sadhna_can_access_devotee(
            p.devotee_id,
            'devotees.view'
          )
          OR public.my_sadhna_can_manage_devotee(p.devotee_id)
        )
      ELSE false
    END;
END;
$function$;

REVOKE ALL ON FUNCTION
  public.my_sadhna_get_profile_photo_refs(uuid[], text)
  FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION
  public.my_sadhna_get_profile_photo_refs(uuid[], text)
  TO authenticated, service_role;

COMMIT;
