# My Sadhna Safe Account-Reset Runbook

**Status:** Design & Dry-Run Tooling Implemented — **NOT EXECUTED** (no target accounts approved).

## Safety Guarantees

1. **Explicit Allowlist Required:** Both `sql/55_account_reset_dry_run_report.sql` and `scripts/account_reset_planner.ts` fail immediately if the target `(user_id, email)` allowlist is empty, duplicated, or mismatched against `auth.users`.
2. **Protected Accounts:** Hard-rejects any `super_admin` (`profiles.role` or `devotee_role_assignments`) and any active `donation_manager_assignment`.
3. **Financial & Organizational History Protection:**
   - `purge_test_account` refuses any account with `devotee_donations` (donor or `recorded_by`), `my_sadhna_area_announcements`, `my_sadhna_area_events`, `my_sadhna_diksha_guru_assignment_audit`, or active subordinate role assignments.
   - `unlink_login` preserves the canonical `devotees` record and all Sadhana/donation/organizational history by detaching `devotees.account_user_id` and reassigning `ON DELETE RESTRICT` user references to an explicitly designated `reassignmentAdminUserId` before calling Supabase Auth Admin `deleteUser`.
4. **Ambiguity Refusal:** Refuses to proceed if `profiles.devotee_id` conflicts with `devotees.account_user_id`, if multiple devotees reference one Auth user, or if the FK dependency inventory is incomplete.
5. **Pre-Reset Backup Report:** Run `sql/55_account_reset_dry_run_report.sql` (strictly read-only) and capture an offline JSON/SQL backup before any future approved reset.
