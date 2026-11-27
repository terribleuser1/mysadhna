-- Live migration: lock_down_profile_column_updates
-- Already applied to the connected Supabase project. Do not execute separately.
REVOKE UPDATE ON TABLE public.profiles FROM PUBLIC, anon, authenticated;
GRANT UPDATE (
  full_name, phone_number, profession, education, address, date_of_birth,
  city, state, geography_unit_id, service_area_geography_unit_id,
  avatar_url, fcm_token, target_rounds, hide_name_on_leaderboard,
  hide_photo_on_leaderboard, updated_at
) ON TABLE public.profiles TO authenticated;
