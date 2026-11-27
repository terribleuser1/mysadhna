-- Live migration: secure_profile_workflow_rpcs
-- Already applied to the connected Supabase project. Do not execute separately.

CREATE OR REPLACE FUNCTION public.my_sadhna_set_own_preacher_referral(p_preacher_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_current_preacher_id uuid;
  v_role text;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  IF p_preacher_id IS NULL THEN
    RAISE EXCEPTION 'Choose an active preacher circle.' USING ERRCODE = '22023';
  END IF;
  SELECT role::text, preacher_id INTO v_role, v_current_preacher_id
  FROM public.profiles WHERE id = v_user_id FOR UPDATE;
  IF NOT FOUND OR v_role <> 'counselee' THEN
    RAISE EXCEPTION 'Only a counselee account can apply a preacher referral.' USING ERRCODE = '42501';
  END IF;
  IF v_current_preacher_id IS NOT NULL AND v_current_preacher_id <> p_preacher_id THEN
    RAISE EXCEPTION 'An existing preacher assignment cannot be replaced through a referral.' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.preachers WHERE id = p_preacher_id AND is_active = true) THEN
    RAISE EXCEPTION 'The selected preacher circle is not active.' USING ERRCODE = '23503';
  END IF;
  IF v_current_preacher_id IS NULL THEN
    PERFORM set_config('my_sadhna.allow_account_claim', 'on', true);
    UPDATE public.profiles SET preacher_id = p_preacher_id, updated_at = now() WHERE id = v_user_id;
    PERFORM set_config('my_sadhna.allow_account_claim', 'off', true);
  END IF;
  RETURN true;
END;
$function$;
REVOKE ALL ON FUNCTION public.my_sadhna_set_own_preacher_referral(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_set_own_preacher_referral(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.my_sadhna_admin_update_profile(
  p_target_user_id uuid, p_full_name text, p_phone_number text, p_profession text,
  p_education text, p_date_of_birth date, p_city text, p_state text,
  p_address text, p_role text, p_preacher_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_devotee_id uuid;
  v_current_role text;
  v_current_preacher_id uuid;
  v_super_admin boolean := public.my_sadhna_is_super_admin();
BEGIN
  IF auth.uid() IS NULL OR p_target_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication and target profile are required.' USING ERRCODE = '42501';
  END IF;
  SELECT devotee_id, role::text, preacher_id
  INTO v_devotee_id, v_current_role, v_current_preacher_id
  FROM public.profiles WHERE id = p_target_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Target profile was not found.' USING ERRCODE = 'P0002'; END IF;
  IF NOT v_super_admin AND NOT public.my_sadhna_can_manage_devotee(v_devotee_id) THEN
    RAISE EXCEPTION 'You cannot manage this devotee profile.' USING ERRCODE = '42501';
  END IF;
  IF (p_role IS DISTINCT FROM v_current_role OR p_preacher_id IS DISTINCT FROM v_current_preacher_id)
     AND NOT v_super_admin THEN
    RAISE EXCEPTION 'Only Super Admin can change legacy role or preacher assignment here.' USING ERRCODE = '42501';
  END IF;
  IF p_preacher_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.preachers WHERE id = p_preacher_id AND is_active = true
  ) THEN RAISE EXCEPTION 'Choose an active preacher circle.' USING ERRCODE = '23503'; END IF;
  UPDATE public.profiles SET
    full_name = nullif(btrim(coalesce(p_full_name, '')), ''),
    phone_number = nullif(btrim(coalesce(p_phone_number, '')), ''),
    profession = nullif(btrim(coalesce(p_profession, '')), ''),
    education = nullif(btrim(coalesce(p_education, '')), ''),
    date_of_birth = p_date_of_birth,
    city = nullif(btrim(coalesce(p_city, '')), ''),
    state = nullif(btrim(coalesce(p_state, '')), ''),
    address = nullif(btrim(coalesce(p_address, '')), ''),
    role = p_role::public.user_role,
    preacher_id = p_preacher_id,
    updated_at = now()
  WHERE id = p_target_user_id;
  RETURN true;
END;
$function$;
REVOKE ALL ON FUNCTION public.my_sadhna_admin_update_profile(uuid,text,text,text,text,date,text,text,text,text,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_admin_update_profile(uuid,text,text,text,text,date,text,text,text,text,uuid) TO authenticated;
