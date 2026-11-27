-- Read-only verification of leaderboard photo privacy enforcement.

DO $verify$
DECLARE
  v_definition text;
BEGIN
  SELECT pg_get_functiondef(
    'public.my_sadhna_get_profile_photo_refs(uuid[],text)'::regprocedure
  )
  INTO v_definition;

  IF position('LEADERBOARD' IN upper(v_definition)) = 0
     OR position('P.ID = AUTH.UID()' IN upper(v_definition)) = 0
     OR position('P.HIDE_PHOTO_ON_LEADERBOARD = FALSE' IN upper(v_definition)) = 0
     OR position('MY_SADHNA_CAN_ACCESS_DEVOTEE' IN upper(v_definition)) = 0
     OR position('MY_SADHNA_CAN_MANAGE_DEVOTEE' IN upper(v_definition)) = 0 THEN
    RAISE EXCEPTION
      'FAIL: expected context-specific profile-photo authorization is missing.';
  END IF;

  IF has_function_privilege(
       'anon',
       'public.my_sadhna_get_profile_photo_refs(uuid[],text)',
       'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'FAIL: anon can execute the photo-reference RPC.';
  END IF;

  IF NOT has_function_privilege(
       'authenticated',
       'public.my_sadhna_get_profile_photo_refs(uuid[],text)',
       'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'FAIL: authenticated cannot execute the photo-reference RPC.';
  END IF;

  RAISE NOTICE
    'PASS: leaderboard privacy condition, profile authorization and RPC grants verified.';
END;
$verify$;
