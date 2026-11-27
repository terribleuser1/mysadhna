DO $verify$
DECLARE
  v_definition text;
BEGIN
  SELECT pg_get_functiondef(
    'public.my_sadhna_can_assign_role(text,uuid,uuid,uuid)'::regprocedure
  )
  INTO v_definition;

  IF position(
       'PARENT_PERMISSION.PERMISSION_CODE = ''ROLES.ASSIGN_SUBORDINATES'''
       IN upper(v_definition)
     ) = 0 THEN
    RAISE EXCEPTION
      'FAIL: hierarchical supervisor delegation permission guard missing.';
  END IF;

  IF position(
       'SUPERVISOR_PERMISSION.PERMISSION_CODE = ''ROLES.ASSIGN_SUBORDINATES'''
       IN upper(v_definition)
     ) = 0 THEN
    RAISE EXCEPTION
      'FAIL: staff supervisor delegation permission guard missing.';
  END IF;

  IF position('MY_SADHNA_IS_SUPER_ADMIN()' IN upper(v_definition)) = 0
     OR position('MY_SADHNA_GEO_IS_WITHIN' IN upper(v_definition)) = 0
     OR position('MY_SADHNA_CIRCLE_IS_WITHIN' IN upper(v_definition)) = 0 THEN
    RAISE EXCEPTION
      'FAIL: expected Super Admin or geographic/circle scope checks missing.';
  END IF;

  IF has_function_privilege(
       'anon',
       'public.my_sadhna_can_assign_role(text,uuid,uuid,uuid)',
       'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'FAIL: anon can execute the authorization function.';
  END IF;

  IF NOT has_function_privilege(
       'authenticated',
       'public.my_sadhna_can_assign_role(text,uuid,uuid,uuid)',
       'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'FAIL: authenticated execute grant missing.';
  END IF;

  RAISE NOTICE
    'PASS: selected-supervisor delegation guards and existing authorization checks verified.';
END;
$verify$;
