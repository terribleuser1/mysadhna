-- My Sadhna: safe backfill for Google Auth users missing profiles.
-- This is idempotent and does not overwrite existing profile rows.
-- New rows are counselees with unknown demographic fields left NULL.

BEGIN;

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS city text,
  ADD COLUMN IF NOT EXISTS state text,
  ADD COLUMN IF NOT EXISTS avatar_url text;

INSERT INTO public.profiles (
  id,
  role,
  preacher_id,
  full_name,
  email,
  gender,
  age,
  hide_name_on_leaderboard,
  is_approved,
  created_at,
  updated_at,
  avatar_url
)
SELECT
  u.id,
  'counselee'::public.user_role,
  NULL,
  COALESCE(
    NULLIF(BTRIM(u.raw_user_meta_data ->> 'full_name'), ''),
    NULLIF(BTRIM(u.raw_user_meta_data ->> 'name'), ''),
    NULLIF(split_part(COALESCE(u.email, ''), '@', 1), ''),
    'New devotee'
  ),
  COALESCE(NULLIF(BTRIM(u.email), ''), ''),
  NULL,
  NULL,
  false,
  true,
  COALESCE(u.created_at, now()),
  now(),
  COALESCE(
    NULLIF(BTRIM(u.raw_user_meta_data ->> 'avatar_url'), ''),
    NULLIF(BTRIM(u.raw_user_meta_data ->> 'picture'), '')
  )
FROM auth.users u
WHERE (
    u.raw_app_meta_data ->> 'provider' = 'google'
    OR COALESCE(u.raw_app_meta_data -> 'providers', '[]'::jsonb) ? 'google'
  )
  AND NOT EXISTS (
    SELECT 1 FROM public.profiles p WHERE p.id = u.id
  )
  AND NOT EXISTS (
    SELECT 1
    FROM public.profiles p
    WHERE lower(p.email) = lower(COALESCE(u.email, ''))
      AND p.id <> u.id
  )
ON CONFLICT (id) DO NOTHING;

CREATE INDEX IF NOT EXISTS profiles_preacher_id_idx
  ON public.profiles(preacher_id);

-- Do not recreate duplicate unique indexes on (user_id, entry_date).
-- Keep the canonical UNIQUE constraint and idx_sadhana_user_date instead.

COMMIT;
NOTIFY pgrst, 'reload schema';

SELECT COUNT(*) AS google_auth_users_without_profile
FROM auth.users u
WHERE (
    u.raw_app_meta_data ->> 'provider' = 'google'
    OR COALESCE(u.raw_app_meta_data -> 'providers', '[]'::jsonb) ? 'google'
  )
  AND NOT EXISTS (
    SELECT 1 FROM public.profiles p WHERE p.id = u.id
  );
