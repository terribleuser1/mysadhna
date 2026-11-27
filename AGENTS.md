# My Sadhna — Engineering Instructions

## 1. Project mission
Maintain and improve My Sadhna, a Flutter application for daily Vaishnava
Sadhana tracking, devotee profiles, counselling, notifications, calendar,
achievements and related services.

Prioritize correctness, security, reliability, maintainability and a
consistent user experience. Do not trade correctness for implementation speed.

## 2. Source of truth
- The existing local working tree is the source of truth.
- Inspect the current branch, HEAD and git status before starting work.
- Local changes may be newer than GitHub main.
- Never replace local files with older remote versions without explicit approval.
- Preserve all modified, staged, untracked, ignored, backup, temporary and
  recovery files unless the user explicitly authorizes a specific change.
- Treat existing SQL scripts, migrations, rollback snapshots and credentials
  as protected project state.

## 3. Absolute safety restrictions
Never run:
- git reset, git clean, destructive checkout/restore, or broad cleanup commands.
- Broad staging such as git add . or git add -A.
- Commands that delete or overwrite existing project data as a shortcut.
- Production database resets, account deletions, role changes or data mutations.
- Supabase migrations or SQL writes against a remote project.
- Supabase Edge Function deployments.
- Firebase deployments or production configuration changes.
- Vercel deployments or production environment changes.
- Git commits or pushes.

These actions require the user's explicit approval first.

Read-only inspection of remote services is allowed when relevant.
Never expose credentials, access tokens, signing keys, private user data or
environment variable values in output.

Preserve existing Firebase and Supabase connections and configuration.
Do not disconnect, replace, recreate or migrate cloud resources.

## 4. Change management
- Inspect relevant implementation, callers, database schema and tests before
  editing.
- Prefer small, targeted, explainable changes.
- Do not rewrite unrelated modules or perform broad formatting.
- Do not remove existing functionality merely to make tests pass.
- Do not introduce dependencies without explaining why they are necessary.
- Do not assume an API, RPC, table, permission or column exists; verify it.
- Keep changes compatible with the project's existing Flutter/Dart conventions.
- Never claim a fix is complete until the relevant verification has passed.

## 5. Security requirements
For every authorization-sensitive change, inspect:
- Authenticated user identity and session validity.
- Active role assignments and role status.
- Permission/capability checks.
- Devotee ownership and counsellor access boundaries.
- Row Level Security policies and grants.
- Server-side authorization in RPCs and Edge Functions.
- Account-switching and stale asynchronous request protection.

Never rely solely on legacy profile role strings when newer active-role,
assignment or capability authorization is required.

Never expose service-role credentials or trust client-side role checks as
a substitute for server-side authorization.

## 6. Reliability requirements
- Preserve account/session guards and account-bound data isolation.
- Handle offline, retry, duplicate submission and partial failure cases.
- Avoid replacing valid user data until the replacement is safely committed.
- Use conservative rollback behavior where operations can fail.
- Consider pagination and large datasets in database and notification queries.
- Avoid stale state updates after account changes or widget disposal.

## 7. Verification
Run the narrowest relevant tests first, then broader checks as appropriate.

Flutter:
- dart format on changed Dart files only.
- flutter analyze.
- Relevant flutter test suites.
- Relevant Android/Web release builds when applicable.

Supabase/Deno:
- Locate the existing Deno installation before attempting installation.
- Run relevant formatting, type checks, lint and tests.
- Inspect SQL and authorization behavior without applying remote changes.

Git:
- git diff --check.
- Review the exact diff and untracked files.
- Never stage or commit without explicit approval.

Report the exact commands executed and their actual exit results.
Clearly distinguish passed, failed, skipped and not-run checks.
Never invent test results or imply a build passed when it was not run.

## 8. Project-specific context
- Flutter/Dart application.
- Android package: com.example.my_sadhna.
- Firebase project: my-sadhna1.
- Supabase project reference: mtduhncyvcmzgekekieq.
- Read PUBLISHING.md before proposing any publishing or deployment work.
- Preserve the existing location-based calendar, profile, counsellor and
  notification architecture.
- Preserve photo compression/synchronization and account isolation behavior.
- Do not hard-code a single region where the application supports region mapping.

These identifiers are project context, not permission to modify remote services.

## 9. Work execution and reporting
Work in bounded implementation batches.

Before each batch:
1. State the objective and relevant files.
2. Identify security/data/deployment risks.
3. Confirm the work is within the user's authorization.

After each batch:
1. List exact changed files.
2. Explain the implementation.
3. List tests/builds actually run and their results.
4. List unresolved issues and risks.
5. Identify any action requiring user approval.

Do not repeatedly audit completed work unless new evidence or code changes
make that audit necessary.

Use one active writing agent at a time. Parallel agents may perform independent
read-only reviews, but must not concurrently edit the same working tree.

When uncertain, inspect and report the uncertainty instead of guessing.
