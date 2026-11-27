-- Expected: zero rows. Protected RPCs must not be executable by PUBLIC or anon.
SELECT
  p.proname AS function_name,
  pg_get_function_identity_arguments(p.oid) AS arguments,
  CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE r.rolname END AS granted_to
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) a
LEFT JOIN pg_roles r ON r.oid = a.grantee
WHERE n.nspname = 'public'
  AND p.proname IN (
    'admin_create_counselee',
    'admin_create_counselee_impl',
    'get_broadcast_tokens',
    'get_personal_sadhana_summary',
    'get_my_personal_sadhana_summary',
    'get_leaderboard_avatars',
    'get_top_rankings',
    'get_user_notification_feed'
  )
  AND a.grantee IN (0, (SELECT oid FROM pg_roles WHERE rolname = 'anon'))
ORDER BY p.proname, arguments, granted_to;
