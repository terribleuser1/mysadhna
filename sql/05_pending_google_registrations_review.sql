-- My Sadhna: read-only review of Google-authenticated users who are incomplete or unassigned.
-- Run after sql/00_backfill_google_incomplete_profiles.sql.
-- Result is intended for Super Admin review; do not auto-assign circles without confirmation.

SELECT
  u.id AS user_id,
  u.email,
  u.created_at AS auth_created_at,
  u.last_sign_in_at,
  p.role::text AS role,
  p.full_name,
  p.preacher_id,
  pr.display_title AS preacher_name,
  p.phone_number,
  p.date_of_birth,
  p.profession,
  p.education,
  p.city,
  p.state,
  CASE
    WHEN p.id IS NULL THEN 'Missing profile row'
    WHEN p.preacher_id IS NULL THEN 'Unassigned circle'
    WHEN NULLIF(BTRIM(COALESCE(p.phone_number, '')), '') IS NULL
      OR p.date_of_birth IS NULL
      OR NULLIF(BTRIM(COALESCE(p.profession, '')), '') IS NULL
      OR NULLIF(BTRIM(COALESCE(p.education, '')), '') IS NULL
      OR NULLIF(BTRIM(COALESCE(p.city, '')), '') IS NULL
      OR NULLIF(BTRIM(COALESCE(p.state, '')), '') IS NULL
      THEN 'Profile incomplete'
    ELSE 'Complete'
  END AS registration_status
FROM auth.users u
LEFT JOIN public.profiles p ON p.id = u.id
LEFT JOIN public.preachers pr ON pr.id = p.preacher_id
WHERE (
  u.raw_app_meta_data ->> 'provider' = 'google'
  OR COALESCE(u.raw_app_meta_data -> 'providers', '[]'::jsonb) ? 'google'
)
ORDER BY u.created_at DESC;
