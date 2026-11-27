# Antigravity Handoff — My Sadhna

**Last Updated:** 2026-11-27 13:24 IST
**Current Branch:** `review-fixes-20261123` (HEAD `8c5246b`, matching `main` & `origin/main`)
**Account Reset Status:** **NOT EXECUTED** (only dry-run/planning docs & scripts exist; no accounts, roles, or database rows were deleted or mutated)

---

## 1. Recovered State & Completed Implementation Batches

### Cloud & Migration Baseline (Read-Only Verified)
- Remote Supabase project `mtduhncyvcmzgekekieq`: all 7 local migrations (`20261125121640`, `20261125121700`, `20261125121825`, `20261125130529`, `20261125133000`, `20261125140000`, `20261127002000`) are applied on remote; 5 Edge Functions (`devotee-account-claim`, `profile-photo-access`, `send-push-notification-v3`, `create-counselee`, `send-push-notification`) are ACTIVE.
- Preserved all existing backups (`.bak_*`, `.before_calendar_navigation_*`, `.orig`, `.batch*-backup`), SQL scripts, Firebase config, and recovery state untouched.

### Batches 1–4 (Geography, Calendar Region Mapping & Canonical Role UI Gating)
- `lib/geography_cascade_picker.dart`, `lib/geography_profile_screen.dart`, `lib/main.dart`: Replaced hardcoded `'Rajasthan'` state lock with dynamic active non-provisional state loading (`_fetchActiveStates()`), added `stateId`/`stateName` to `GeographySelection`, sole-state auto-selection, multi-state searchable selector, and ancestor state restoration from `initialUnitId`.
- `lib/communications_calendar_screen.dart`: Added Super Admin state-to-calendar-region mapping dialog calling `my_sadhna_admin_set_calendar_region`, `_adminRegionOverride` & `_knownRegionCodes` dropdown, and `_loadGeneration` + `_monthLoadGeneration` + `expectedUserId` session guards with `mounted` checks.
- `lib/main.dart`: Added `_RpcGatedAppBarButton`, `RolePermissionAppBarButton` (`my_sadhna_is_super_admin`), and `AdminControlCenterAppBarButton` (`my_sadhna_is_admin`), replacing legacy `profiles.role` string gates in the AppBar.
- Regression tests added: `test/geography_cascade_picker_test.dart`, `test/communications_calendar_screen_test.dart`, `test/canonical_role_appbar_gate_test.dart`.

### Batch 5 (Priority 1 — Profile Photo Upload, Safety, Sync & Account Isolation)
- `lib/profile_photo_service.dart`: Added `ValueNotifier<int> photoUpdates`, `clearCache()`, `expectedViewerId` session-change guard in `resolveMany`, and `photoUpdates.value++` in `invalidate`/`clearCache`.
- `lib/main.dart`:
  - `avatarUrlForUser` enforces `ProfilePhotoService.isSafeExternalUrl` (HTTPS only).
  - `_UserAvatarState` listens to `ProfilePhotoService.photoUpdates` and cleans up its listener in `dispose()`.
  - `OnboardingDetailsScreen` preserves `_hasPrivateProfilePhoto` when offline, validates `_profileAvatarUrl`, and renders avatars safely via `Image.network(..., errorBuilder: ...)`.
  - `_AuthGateState` tracks `_activeUserId` and calls `ProfilePhotoService.clearCache()` on user switch or `signedOut`.
  - `ProfilePhotoEditor` handles `didUpdateWidget` for `userId` changes and enforces `widget.userId` session guards in `_loadPrivatePhotoStatus`, `_pickAndUpload`, and `_removePhoto`.
- `test/profile_photo_service_test.dart`: Expanded with cache clear/invalidation/notification and viewer-scoped cache isolation regression tests.

### Batch 6 (Priority 4 — Notifications, Push Lifecycle, Realtime & Controller Cleanup)
- `lib/main.dart`:
  - `PushTokenService`: Added `signOutSafely()` (clears `profiles.fcm_token = null`, deletes local FCM token best-effort, cancels `_tokenRefreshSubscription`, clears `ProfilePhotoService` cache and `globalUnreadNoticeCount`, then calls `supabase.auth.signOut()`), deduplicated concurrent `registerForUser` calls, and wired `ProfileDashboardScreen` Sign Out through `signOutSafely()`.
  - `_MainNavigationScaffoldState`: Added `_setupForegroundPushListeners()` (`FirebaseMessaging.onMessage`, `onMessageOpenedApp`, `getInitialMessage`) with `dispose()` cleanup for `_fcmForegroundSub`/`_fcmOpenedSub`.
  - `_NotificationBellIconState` & `NotificationInboxSheet`: Cleared `_subscribedUserId` on sign-out so same-account re-login re-subscribes; replaced count-based badge with ID-keyed `last_seen_notice_ids_v1_$userId`; deferred marking seen until `NotificationInboxSheet` finishes loading; added realtime debouncing and `my_sadhna_vaishnava_calendar_days` realtime subscription.
  - Disposed leaked `TextEditingController`s in `_NotificationBroadcastDialogState`, `_OnboardingScreenState`, `SuperAdminConsoleScreen._showAddOrEditPreacherDialog`, and `ProfileDashboardScreen._showAdminSecurityModal`.
- `lib/assisted_sadhana_workspace.dart`: Wrapped `showDialog` in `try/finally` inside `_manageSavedSadhanaItems` so dialog controllers always dispose.

### Batch 7 (Priorities 2 & 3 — Offline Sadhana Independence, IST Dates, Heatmap, Deletion & Life Journey)
- `lib/main.dart`:
  - Added IST helpers (`mySadhnaIstNow()`, `mySadhnaIstToday()`, `mySadhnaIstDateString()`, `mySadhnaParseCalendarDateUtc()`).
  - Moved offline Sadhana + Life Journey auto-sync and connectivity listener to `_MainNavigationScaffoldState` so all roles sync queues automatically on startup and reconnect; added `OfflineSadhanaSyncManager.lastNonNetworkError` banner surfacing.
  - `DailySadhanaEntryScreen`: Resolves `_devoteeId` offline via `OfflineLifeJourneySyncManager.resolveCanonicalDevoteeId(supabase)`, defaults date & Today/Yesterday chips to IST today, and guards `_loadExistingOfferingForDate` with `_dateLoadGeneration` + `expectedUserId`.
  - `DevoteeSelfDashboardScreen` & `SukritiBadgesCard`: Expanded `_fetchPersonalStats` query limit (`60`) for full 31-day heatmaps, normalized streaks/heatmaps to IST + UTC calendar parsing, added `expectedUserId` guards, surfaced load errors with Retry instead of `0 SP`, and subscribed both widgets to `globalSadhanaRefreshNotifier`.
  - `SuperAdminConsoleScreen`: Sadhana deletion flows verify `my_sadhna_is_super_admin`, delete by `devotee_id` (falling back to `user_id`), inspect `.select('id')` counts, use IST bounds, and bump `globalSadhanaRefreshNotifier`.
- `lib/sadhana_items_editor.dart`: Added `SharedPreferences` saved-item cache (`my_sadhna_saved_items_cache_v1_$devoteeId`), `_loadGeneration` guard, retired-option snapshot preservation, and offline fallback callback notification so submission is not blocked offline.
- `lib/life_journey_screen.dart`: Gated `devotee_followups` query on `canViewFollowups`, fixed `_error` threshold, eliminated duplicate AppBar `_loadRecords()`, triggered offline sync on pull-to-refresh (`_refreshJourney`), and validated non-negative duration/quantity in `_addActivity`.
- `lib/assisted_sadhana_workspace.dart` & `lib/staff_workspace_screen.dart`: Switched bulk/validity dates to IST today, removed legacy `.eq('role', 'counselee')` filter on `profiles` in `StaffWorkspaceScreen`, and added `devotee_id`/`expectedUserId`/`_saving` guards in activity/followup mutations.

### Batches 8–9 (Priorities 5 & 6 — Role Gates, Account Claims, Admin & User Workflows)
- `lib/main.dart`:
  - `_MainNavigationScaffoldState._checkRoleAndProfile`: Evaluates `my_sadhna_has_permission('devotees.view')` independently of `profiles.role`, propagates role RPC failures rather than downgrading staff, and normalizes `'Undergraduate'` in `_isProfileComplete`.
  - `OnboardingDetailsScreen`: Latched missing-field visibility flags once after `_loadInitialData()` so fields do not vanish while typing; added `expectedUserId` guard.
  - `PreacherConsoleScreen`: Removed `.eq('role', 'counselee')`, added `expectedUserId` guards, and used DST-safe IST date parsing in `_isNeedsAttention`.
  - `LeaderboardScreen`: Added `ProfilePhotoService.photoUpdates` listener, `mounted`/`expectedUserId` guards, and explicit RPC error + Retry state in `_fetchTopRankings`.
  - `ProfileEditDialog` & `ProfileDashboardScreen`: Synchronized option lists after refresh, fixed case-insensitive email comparison, formatted `date_of_birth`, added `'My Personal Sadhana'` & `'My Life Journey'` cards for staff/admins, and refreshed dashboards via `globalSadhanaRefreshNotifier` after account claim.
- `lib/catalog_option_management_screen.dart`, `lib/release_readiness_screen.dart`, `lib/achievement_studio_screen.dart`: Replaced stale `widget.userRole` checks with `my_sadhna_is_super_admin` / `my_sadhna_is_admin`, routed catalog additions through `my_sadhna_add_catalog_option` RPC, and fixed `$widget.userRole` interpolation.
- `lib/donation_manager_workspace.dart` & `lib/admin_control_center_screen.dart`: Preserved column-grant SELECT compatibility on `devotee_donations` (omitting ungranted `currency`/`status`), treated omitted `status == null` as `'recorded'` in `_overviewTab`, and added `expectedUserId` guards.
- `lib/devotee_account_claim_screen.dart`, `lib/geography_admin_screen.dart`, `lib/role_permission_management_screen.dart`, `lib/diksha_guru_admin_screen.dart`, `lib/additional_guidance_screen.dart`, `lib/preacher_reports_screen.dart`: Added `currentUser?.id` claim verification, `addPostFrameCallback` dialog fix, IST assignment/deactivation dates, `ValueKey`s for dynamic dropdowns, safe date parsing, and stale filter resets.
- `test/sadhana_and_ui_regressions_test.dart` (created): Added regression coverage for canonical Super Admin / Admin UI gating.

---

## 2. Verification Results (Final Run After Last Code Edit)
- `dart format` across modified/new Dart files (`lib/main.dart` checked after last edit: `Formatted 1 file (0 changed)`): **exit 0**.
- `flutter analyze --no-pub --no-fatal-infos`: **exit 0** — **0 errors, 0 warnings, 178 infos** (style/deprecation/test `depend_on_referenced_packages` infos).
- `flutter test --no-pub`: **exit 0** — **53 passed, 0 failed**.
- Deno tests (`deno 2.9.6 test --no-check ...`): **exit 0** — **22 passed, 0 failed**:
  - `supabase/functions/send-push-notification/auth_helper_test.ts`: 4 passed
  - `supabase/functions/devotee-account-claim/claim_recovery_test.ts`: 4 passed
  - `supabase/functions/create-counselee/auth_helper_test.ts`: 9 passed
  - `scripts/account_reset_planner_test.ts`: 5 passed
- `git diff --check`: **exit 0**.
- `flutter build web --release --no-pub`: **exit 0** — built `build/web` (Wasm dry run succeeded).
- `flutter build apk --release --no-pub`: **exit 0** — built `build/app/outputs/flutter-apk/app-release.apk` (`74.4MB`); Gradle emitted KGP deprecation warning for `firebase_core`.

---

## 3. Final Gap Classification (A / B / C / D)

### A. Implemented and Verified
- Multi-state geography expansion and Super Admin calendar region mapping UI/realtime sync (`lib/geography_cascade_picker.dart`, `lib/geography_profile_screen.dart`, `lib/communications_calendar_screen.dart`, `lib/main.dart`).
- Profile photo privacy, HTTPS URL enforcement, cache isolation, and avatar refresh notifications (`lib/profile_photo_service.dart`, `lib/main.dart`, `test/profile_photo_service_test.dart`).
- Push notification token lifecycle cleanup on sign-out, foreground/tap FCM listeners, ID-keyed unread badge state, and dialog controller disposal (`lib/main.dart`, `lib/assisted_sadhana_workspace.dart`).
- Sadhana offline submission independence (offline devotee ID resolution + cached saved items), IST calendar normalization, 31-day heatmap fetch, Super Admin Sadhana deletion RPC verification, and Life Journey offline sync/permission hardening (`lib/main.dart`, `lib/sadhana_items_editor.dart`, `lib/life_journey_screen.dart`, `lib/staff_workspace_screen.dart`).
- Canonical role UI gating and session-race protection across Admin Control Center, Catalog Management, Release Readiness, Achievement Studio, Role Permissions, Geography Admin, Preacher Reports, Donation Manager, Onboarding, Profile Edit, Leaderboard, and Account Claim (`lib/*`, `test/canonical_role_appbar_gate_test.dart`, `test/sadhana_and_ui_regressions_test.dart`).

### B. Implemented, Requiring Real-Device / Runtime Acceptance
- Real Android device & Web browser verification of FCM foreground banners, background push delivery, and notification-tap navigation routing.
- Real-device camera/gallery selection, JPEG compression, and private Storage upload/signed URL roundtrip across Android & Web.
- End-to-end offline queueing -> network reconnect flush across cold restarts and IST midnight boundaries.
- Live authenticated multi-role Supabase acceptance (switching between Devotee, Sub-Preacher, Accountant, Admin, Super Admin accounts against live RLS/RPCs).

### C. External Configuration Requiring User Action
- Configure `FIREBASE_VAPID_KEY` and `VERCEL_TOKEN` / `VERCEL_ORG_ID` / `VERCEL_PROJECT_ID` secrets per `PUBLISHING.md` if automated CI web deployment is used.
- Enable Supabase Auth leaked-password protection (`Auth -> Policies -> Password Security`) if desired.
- Explicitly approve any Git staging/commit (excluding `.bak_*` and recovery files) or remote Supabase Edge Function / SQL deployments before execution.

### D. Remaining Implementation Defects
1. **Backend Edge Functions & SQL (not edited/deployed without explicit approval):**
   - `supabase/functions/send-push-notification-v3/index.ts` (`L234-242`): `all_preachers` matches only `sub_preacher` (excluding `admin`/`super_admin` preachers), and `all_counsellees` / `my_counsellees` / `specific_preacher_counsellees` exclude devotees who also hold a secondary role.
   - `supabase/functions/create-counselee/index.ts` (`L58-69`): `findAuthUserByEmail` iterates up to 10 pages (`10,000` users).
   - `sql/18_account_claim_history_merge.sql` (`L287-306`): copies `avatar_url` and `hide_name_on_leaderboard` onto `profiles`, omitting `avatar_storage_path` and `hide_photo_on_leaderboard`; checked-in local SQL retains `v1` of `my_sadhna_replace_own_profile_photo_path` whereas `supabase/functions/profile-photo-access/index.ts` invokes `_v2`.
2. **Minor Remaining Client Legacy-Filter & Pagination Items:**
   - `SuperAdminConsoleScreen._fetchStats` (`lib/main.dart:9618-9639`) still counts `profiles.role == 'counselee'` and loads its list from `profiles` rather than `devotees`.
   - `AdminControlCenterScreen._createStaffAssignment` (`lib/admin_control_center_screen.dart:259-261`) filters user dropdown options using legacy `row['role'] != 'super_admin'`.
   - Admin/staff list screens (`AdminControlCenterScreen`, `RolePermissionManagementScreen`, `LeaderboardScreen`) use fixed `.limit(...)` caps rather than incremental pagination.

---

## 4. Modified & Added Source / Doc / Test Files (This Session)
- **Modified tracked file:** `lib/main.dart`
- **Modified working-tree Dart modules:** `lib/achievement_studio_screen.dart`, `lib/additional_guidance_screen.dart`, `lib/admin_control_center_screen.dart`, `lib/assisted_sadhana_workspace.dart`, `lib/catalog_option_management_screen.dart`, `lib/communications_calendar_screen.dart`, `lib/devotee_account_claim_screen.dart`, `lib/diksha_guru_admin_screen.dart`, `lib/donation_manager_workspace.dart`, `lib/geography_admin_screen.dart`, `lib/geography_cascade_picker.dart`, `lib/geography_profile_screen.dart`, `lib/life_journey_screen.dart`, `lib/preacher_reports_screen.dart`, `lib/profile_photo_service.dart`, `lib/release_readiness_screen.dart`, `lib/role_permission_management_screen.dart`, `lib/sadhana_items_editor.dart`, `lib/staff_workspace_screen.dart`
- **Created / expanded in this session:** `test/geography_cascade_picker_test.dart`, `test/communications_calendar_screen_test.dart`, `test/canonical_role_appbar_gate_test.dart`, `test/profile_photo_service_test.dart`, `test/sadhana_and_ui_regressions_test.dart`, `docs/ANTIGRAVITY_HANDOFF.md`

---

## 5. Category D Closure & Final Verification (2026-11-27 15:40 IST)
- **Account Reset Status:** **NOT EXECUTED**
- **Closed Category D Items:**
  - `lib/main.dart` (`SuperAdminConsoleScreen._fetchStats`): Switched from legacy `profiles.role == 'counselee'` roster counts to canonical `devotees` records.
  - `lib/admin_control_center_screen.dart` (`_createStaffAssignment`): Added canonical active `super_admin` exclusion from `devotee_role_assignments`.
  - `lib/role_permission_management_screen.dart`: Fixed `PostgrestTransformBuilder` `.lt()` error; implemented deterministic `(created_at DESC, id DESC)` `.range(...)` incremental pagination with `expectedUserId` guard, ID deduplication, and error surfacing.
  - `supabase/functions/send-push-notification-v3/index.ts` & `audience_filter_test.ts`: Included `admin`/`super_admin` in `all_preachers` and allowed devotees with secondary operational roles in counsellee audiences.
  - `supabase/functions/create-counselee/index.ts` & `email_lookup_test.ts`: Replaced 10-page cap with O(1) `profiles.email` -> `getUserById` fast path + uncapped `listUsers` pagination fallback.
  - `sql/18_account_claim_history_merge.sql`: Preserved `avatar_storage_path` and `hide_photo_on_leaderboard` on profile merge; documented `_v2` RPC alignment with `profile-photo-access`.
- **Verification Results:**
  - `flutter analyze --no-pub --no-fatal-infos`: exit 0 (0 errors, 0 warnings, 178 infos).
  - `flutter test --no-pub`: exit 0 (57 passed, 0 failed).
  - `flutter build web --release --no-pub`: exit 0 (`build/web`).
  - `flutter build apk --release --no-pub`: exit 0 (`build/app/outputs/flutter-apk/app-release.apk`, 74.4 MB; synced to `web/downloads/my_sadhna.apk`).
  - `git diff --check`: exit 0.
- **Vercel / Git Deployment:** `vercel.json` intentionally keeps `"deploymentEnabled": false` because `.github/workflows/deploy.yml` builds Flutter Web on push to `main` and deploys directly to Vercel project `my-sadhna`.
