-- My Sadhna Phase 1: safe Auth trigger, missing Google profile repair, and verified index cleanup.
-- This migration preserves all Auth accounts and all Sadhana entries.
-- It does NOT delete users or activity records.

BEGIN;

-- 1) Never trust client-editable Auth user metadata for staff roles.
--    Every self-registered Auth account starts as a counselee. Preacher-circle
--    assignment is handled by the app onboarding flow or the server-side
--    create-counselee Edge Function.
--    Do not swallow exceptions: a failed profile insert must fail the Auth
--    transaction rather than silently leave an orphaned Auth account.
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  INSERT INTO public.profiles (
    id,
    email,
    full_name,
    role,
    preacher_id,
    gender,
    age,
    hide_name_on_leaderboard,
    is_approved,
    created_at,
    updated_at,
    avatar_url
  )
  VALUES (
    NEW.id,
    COALESCE(NULLIF(BTRIM(NEW.email), ''), ''),
    COALESCE(
      NULLIF(BTRIM(NEW.raw_user_meta_data ->> 'full_name'), ''),
      NULLIF(BTRIM(NEW.raw_user_meta_data ->> 'name'), ''),
      NULLIF(split_part(COALESCE(NEW.email, ''), '@', 1), ''),
      'New devotee'
    ),
    'counselee'::public.user_role,
    NULL,
    NULL,
    NULL,
    false,
    true,
    COALESCE(NEW.created_at, now()),
    now(),
    COALESCE(
      NULLIF(BTRIM(NEW.raw_user_meta_data ->> 'avatar_url'), ''),
      NULLIF(BTRIM(NEW.raw_user_meta_data ->> 'picture'), '')
    )
  )
  ON CONFLICT (id) DO NOTHING;

  RETURN NEW;
END;
$function$;

-- 2) Repair the one existing Google Auth account whose trigger-created profile
--    is missing. Do not guess its gender, age, DOB, phone, location, or circle.
--    If another profile already owns this email, skip the insert and report the
--    conflict below instead of merging or deleting accounts automatically.
INSERT INTO public.profiles (
  id,
  role,
  preacher_id,
  full_name,
  email,
  phone_number,
  gender,
  age,
  profession,
  education,
  address,
  hide_name_on_leaderboard,
  is_approved,
  created_at,
  updated_at,
  date_of_birth,
  avatar_badge,
  fcm_token,
  target_rounds,
  city,
  state,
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
  NULL,
  '',
  '',
  '',
  false,
  true,
  COALESCE(u.created_at, now()),
  now(),
  NULL,
  '',
  NULL,
  16,
  NULL,
  NULL,
  COALESCE(
    NULLIF(BTRIM(u.raw_user_meta_data ->> 'avatar_url'), ''),
    NULLIF(BTRIM(u.raw_user_meta_data ->> 'picture'), '')
  )
FROM auth.users AS u
WHERE u.id = 'e451b0a2-aa88-4a6a-8fff-3aa672e91ded'::uuid
  AND NOT EXISTS (
    SELECT 1
    FROM public.profiles AS p
    WHERE p.id = u.id
  )
  AND NOT EXISTS (
    SELECT 1
    FROM public.profiles AS p
    WHERE lower(p.email) = lower(COALESCE(u.email, ''))
      AND p.id <> u.id
  )
ON CONFLICT (id) DO NOTHING;

-- 3) Remove only duplicate uniqueness enforcement on (user_id, entry_date).
--    Keep the canonical UNIQUE constraint sadhana_entries_user_id_entry_date_key
--    and the ordinary performance index idx_sadhana_user_date.
--    The audit showed uq_user_entry_date is another UNIQUE constraint over the
--    exact same columns, and sadhana_entries_user_date_idx is an extra unique
--    index over the same columns. Neither is needed once the canonical
--    constraint remains.
ALTER TABLE public.sadhana_entries
  DROP CONSTRAINT IF EXISTS uq_user_entry_date;

DROP INDEX IF EXISTS public.sadhana_entries_user_date_idx;

COMMIT;

NOTIFY pgrst, 'reload schema';

-- 4) Post-migration verification. Expected: the target account has_profile=true;
--    profile role=counselee; one canonical unique constraint remains.
SELECT
  u.id AS auth_user_id,
  (p.id IS NOT NULL) AS has_profile,
  p.role::text AS profile_role,
  (p.preacher_id IS NOT NULL) AS has_preacher_circle,
  (p.gender IS NOT NULL) AS gender_was_provided,
  (p.age IS NOT NULL) AS age_was_provided,
  EXISTS (
    SELECT 1 FROM public.profiles other
    WHERE lower(other.email) = lower(COALESCE(u.email, ''))
      AND other.id <> u.id
  ) AS email_conflict
FROM auth.users u
LEFT JOIN public.profiles p ON p.id = u.id
WHERE u.id = 'e451b0a2-aa88-4a6a-8fff-3aa672e91ded'::uuid;

SELECT
  c.conname AS remaining_unique_constraint,
  pg_get_constraintdef(c.oid) AS definition
FROM pg_constraint c
WHERE c.conrelid = 'public.sadhana_entries'::regclass
  AND c.contype = 'u'
  AND pg_get_constraintdef(c.oid) ILIKE '%(user_id, entry_date)%'
ORDER BY c.conname;
