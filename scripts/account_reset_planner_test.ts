import {
  buildAccountResetPlan,
  CANONICAL_RESTRICT_DEPENDENCY_KEYS,
  type TargetAccountSnapshot,
} from "./account_reset_planner.ts";

function assert(condition: boolean, message: string): void {
  if (!condition) throw new Error(message);
}

const USER_ID = "11111111-1111-4111-8111-111111111111";
const DEVOTEE_ID = "22222222-2222-4222-8222-222222222222";
const ADMIN_ID = "33333333-3333-4333-8333-333333333333";

function baseSnapshot(
  overrides: Partial<TargetAccountSnapshot> = {},
): TargetAccountSnapshot {
  return {
    userId: USER_ID,
    authEmail: "test@example.com",
    profileRole: "counselee",
    profileDevoteeId: DEVOTEE_ID,
    linkedDevoteeIds: [DEVOTEE_ID],
    roleCodes: ["devotee"],
    isDonationManager: false,
    donationRowCount: 0,
    donationRecordedByCount: 0,
    organizationalRecordCount: 0,
    subordinateAssignmentCount: 0,
    restrictDependencyCounts: {},
    storagePhotoPaths: [`${USER_ID}/photo.jpg`],
    ...overrides,
  };
}

Deno.test("refuses empty allowlist", () => {
  const result = buildAccountResetPlan({
    mode: "purge_test_account",
    dryRun: true,
    backupSnapshotVerified: false,
    allowlist: [],
    snapshots: [],
    knownRestrictDependencyKeys: [...CANONICAL_RESTRICT_DEPENDENCY_KEYS],
  });
  assert(!result.approvedToExecute, "must not approve empty allowlist");
  assert(result.blockedReasons.length > 0, "expected block reason");
});

Deno.test("protects super_admin accounts regardless of profileRole or role_code", () => {
  const result = buildAccountResetPlan({
    mode: "purge_test_account",
    dryRun: true,
    backupSnapshotVerified: true,
    allowlist: [{ userId: USER_ID, email: "test@example.com" }],
    snapshots: [
      baseSnapshot({
        profileRole: "counselee",
        roleCodes: ["devotee", "super_admin"],
      }),
    ],
    knownRestrictDependencyKeys: [...CANONICAL_RESTRICT_DEPENDENCY_KEYS],
  });
  assert(
    result.blockedReasons.some((r) => r.includes("Super Admin")),
    "must protect super_admin",
  );
});

Deno.test("protects financial and organizational history in purge mode", () => {
  const financial = buildAccountResetPlan({
    mode: "purge_test_account",
    dryRun: true,
    backupSnapshotVerified: true,
    allowlist: [{ userId: USER_ID, email: "test@example.com" }],
    snapshots: [baseSnapshot({ donationRowCount: 1 })],
    knownRestrictDependencyKeys: [...CANONICAL_RESTRICT_DEPENDENCY_KEYS],
  });
  assert(
    financial.blockedReasons.some((r) => r.includes("Financial history")),
    "must block purge with donation rows",
  );

  const org = buildAccountResetPlan({
    mode: "purge_test_account",
    dryRun: true,
    backupSnapshotVerified: true,
    allowlist: [{ userId: USER_ID, email: "test@example.com" }],
    snapshots: [baseSnapshot({ organizationalRecordCount: 2 })],
    knownRestrictDependencyKeys: [...CANONICAL_RESTRICT_DEPENDENCY_KEYS],
  });
  assert(
    org.blockedReasons.some((r) => r.includes("Organizational history")),
    "must block purge with organizational rows",
  );
});

Deno.test("refuses ambiguous identity mapping or missing FK dependency inventory", () => {
  const mismatch = buildAccountResetPlan({
    mode: "purge_test_account",
    dryRun: true,
    backupSnapshotVerified: true,
    allowlist: [{ userId: USER_ID, email: "test@example.com" }],
    snapshots: [
      baseSnapshot({
        profileDevoteeId: DEVOTEE_ID,
        linkedDevoteeIds: ["44444444-4444-4444-8444-444444444444"],
      }),
    ],
    knownRestrictDependencyKeys: [...CANONICAL_RESTRICT_DEPENDENCY_KEYS],
  });
  assert(
    mismatch.blockedReasons.some((r) => r.includes("Ambiguous devotee link")),
    "must reject ambiguous devotee link",
  );

  const incompleteDeps = buildAccountResetPlan({
    mode: "purge_test_account",
    dryRun: true,
    backupSnapshotVerified: true,
    allowlist: [{ userId: USER_ID, email: "test@example.com" }],
    snapshots: [baseSnapshot()],
    knownRestrictDependencyKeys: ["profiles.devotee_id"],
  });
  assert(
    incompleteDeps.blockedReasons.some((r) =>
      r.includes("Incomplete FK dependency inventory")
    ),
    "must reject incomplete FK inventory",
  );
});

Deno.test("distinguishes login unlinking from full test-account purge and enforces verified backup", () => {
  const unlinkBlocked = buildAccountResetPlan({
    mode: "unlink_login",
    dryRun: false,
    backupSnapshotVerified: true,
    allowlist: [{ userId: USER_ID, email: "test@example.com" }],
    snapshots: [
      baseSnapshot({
        donationRecordedByCount: 1,
        restrictDependencyCounts: { "devotee_donations.recorded_by": 1 },
      }),
    ],
    knownRestrictDependencyKeys: [...CANONICAL_RESTRICT_DEPENDENCY_KEYS],
  });
  assert(
    !unlinkBlocked.approvedToExecute,
    "unlink without admin target must block",
  );

  const unlinkReady = buildAccountResetPlan({
    mode: "unlink_login",
    dryRun: false,
    backupSnapshotVerified: true,
    reassignmentAdminUserId: ADMIN_ID,
    allowlist: [{ userId: USER_ID, email: "test@example.com" }],
    snapshots: [
      baseSnapshot({
        donationRecordedByCount: 1,
        restrictDependencyCounts: { "devotee_donations.recorded_by": 1 },
      }),
    ],
    knownRestrictDependencyKeys: [...CANONICAL_RESTRICT_DEPENDENCY_KEYS],
  });
  assert(
    unlinkReady.approvedToExecute,
    "unlink with admin target should plan cleanly",
  );
  assert(
    unlinkReady.targetPlans[0].postCommitPhotoDeletes.length === 0,
    "unlink must preserve profile photos and devotee history",
  );

  const purgeNeedsBackup = buildAccountResetPlan({
    mode: "purge_test_account",
    dryRun: false,
    backupSnapshotVerified: false,
    allowlist: [{ userId: USER_ID, email: "test@example.com" }],
    snapshots: [baseSnapshot()],
    knownRestrictDependencyKeys: [...CANONICAL_RESTRICT_DEPENDENCY_KEYS],
  });
  assert(
    !purgeNeedsBackup.approvedToExecute &&
      purgeNeedsBackup.blockedReasons.some((r) =>
        r.includes("backup snapshot")
      ),
    "live execution requires verified backup",
  );
});
