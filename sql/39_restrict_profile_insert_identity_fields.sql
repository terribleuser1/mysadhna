-- Live migration: restrict_profile_insert_identity_fields
-- Already applied to the connected Supabase project. Do not execute separately.
REVOKE INSERT ON TABLE public.profiles FROM PUBLIC, anon, authenticated;
GRANT INSERT (
  id, role, preacher_id, full_name, email, phone_number, gender,
  profession, education, address, hide_name_on_leaderboard, is_approved,
  created_at, updated_at, date_of_birth, fcm_token, target_rounds,
  city, state, avatar_url, geography_unit_id
) ON TABLE public.profiles TO authenticated;
REVOKE EXECUTE ON FUNCTION public.sync_profile_age_from_dob() FROM PUBLIC, anon, authenticated;
