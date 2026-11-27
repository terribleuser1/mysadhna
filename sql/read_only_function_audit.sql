-- READ ONLY: export the current definitions of My Sadhna's key RPCs.
-- Run in Supabase SQL Editor. This does not change the database.
SELECT
  p.proname AS function_name,
  pg_get_function_identity_arguments(p.oid) AS arguments,
  pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'get_top_rankings',
    'admin_create_counselee',
    'get_broadcast_tokens',
    'get_user_notification_feed',
    'get_personal_sadhana_summary'
  )
ORDER BY p.proname, arguments;
