-- Read-only verification for Phase A. Run after migration 14.
SELECT
  (SELECT count(*) FROM public.profiles) AS profiles,
  (SELECT count(*) FROM public.devotees) AS devotees,
  (SELECT count(*) FROM public.profiles p LEFT JOIN public.devotees d ON d.id=p.devotee_id WHERE d.id IS NULL) AS profiles_without_devotee,
  (SELECT count(*) FROM public.sadhana_entries WHERE devotee_id IS NULL) AS sadhana_without_devotee,
  (SELECT is_nullable FROM information_schema.columns WHERE table_schema='public' AND table_name='sadhana_entries' AND column_name='user_id') AS sadhana_user_id_nullable,
  (SELECT count(*) FROM public.app_roles) AS roles,
  (SELECT count(*) FROM public.app_permissions) AS permissions,
  (SELECT count(*) FROM public.devotee_role_assignments WHERE is_active) AS active_role_assignments,
  (SELECT count(*) FROM public.donation_manager_assignment) AS donation_manager_assignments,
  (SELECT count(*) FROM pg_policies WHERE schemaname='public' AND tablename='devotee_donations') AS donation_policies,
  (SELECT count(*) FROM public.devotee_private_comments) AS private_comments;

SELECT
  policyname, cmd, roles, qual, with_check
FROM pg_policies
WHERE schemaname='public'
  AND tablename IN ('devotees','devotee_role_assignments','sadhana_entries','sadhana_audit_logs','devotee_donations','devotee_private_comments')
ORDER BY tablename, policyname;
