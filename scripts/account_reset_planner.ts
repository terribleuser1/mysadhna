export type ResetMode = "unlink_login" | "purge_test_account";

export interface TargetAccountAllowlistEntry {
  userId: string;
  email: string;
}

export interface TargetAccountSnapshot {
  userId: string;
  authEmail: string | null;
  profileRole: string | null;
  profileDevoteeId: string | null;
  linkedDevoteeIds: string[];
  roleCodes: string[];
  isDonationManager: boolean;
  donationRowCount: number;
  donationRecordedByCount: number;
  organizationalRecordCount: number;
  subordinateAssignmentCount: number;
  restrictDependencyCounts: Record<string, number>;
  storagePhotoPaths: string[];
}

export interface AccountResetPlanRequest {
  mode: ResetMode;
  dryRun: boolean;
  backupSnapshotVerified: boolean;
  reassignmentAdminUserId?: string | null;
  allowlist: TargetAccountAllowlistEntry[];
  snapshots: TargetAccountSnapshot[];
  knownRestrictDependencyKeys: string[];
}

export interface AccountResetTargetPlan {
  userId: string;
  email: string;
  devoteeId: string;
  mode: ResetMode;
  steps: string[];
  postCommitPhotoDeletes: string[];
}

export interface AccountResetPlanResult {
  approvedToExecute: boolean;
  dryRun: boolean;
  blockedReasons: string[];
  targetPlans: AccountResetTargetPlan[];
}

const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export const CANONICAL_RESTRICT_DEPENDENCY_KEYS: readonly string[] = [
  "devotee_account_claims.requested_by_user_id",
  "devotee_activity_records.recorded_by",
  "devotee_donations.recorded_by",
  "devotee_followups.assigned_to",
  "devotee_followups.assigned_by",
  "devotee_private_comments.author_user_id",
  "donation_manager_assignment.assigned_by_user_id",
  "my_sadhna_area_announcements.created_by_user_id",
  "my_sadhna_area_events.created_by_user_id",
  "profiles.devotee_id",
  "sadhana_entries.devotee_id",
  "devotee_sadhana_entry_items.devotee_id",
  "devotee_activity_records.devotee_id",
  "devotee_followups.devotee_id",
  "counselor_notes.devotee_id",
  "devotee_private_comments.target_devotee_id",
  "devotee_private_comments.author_devotee_id",
  "donation_manager_assignment.devotee_id",
  "my_sadhna_achievement_awards.devotee_id",
  "my_sadhna_achievement_audit.devotee_id",
  "my_sadhna_diksha_guru_assignment_audit.target_devotee_id",
  "my_sadhna_area_announcements.created_by_devotee_id",
  "my_sadhna_area_events.created_by_devotee_id",
  "devotee_role_assignments.supervisor_assignment_id",
  "my_sadhna_area_announcements.target_role_assignment_id",
  "sadhana_audit_logs.modified_by",
];

export function buildAccountResetPlan(
  request: AccountResetPlanRequest,
): AccountResetPlanResult {
  const blockedReasons: string[] = [];
  const targetPlans: AccountResetTargetPlan[] = [];

  if (request.allowlist.length === 0) {
    blockedReasons.push(
      "Explicit target allowlist is required and cannot be empty.",
    );
    return {
      approvedToExecute: false,
      dryRun: request.dryRun,
      blockedReasons,
      targetPlans,
    };
  }

  const missingDependencies = CANONICAL_RESTRICT_DEPENDENCY_KEYS.filter(
    (key) => !request.knownRestrictDependencyKeys.includes(key),
  );
  if (missingDependencies.length > 0) {
    blockedReasons.push(
      `Incomplete FK dependency inventory: missing ${
        missingDependencies.join(", ")
      }.`,
    );
  }

  const seenIds = new Set<string>();
  const snapshotByUserId = new Map<string, TargetAccountSnapshot>();
  for (const snapshot of request.snapshots) {
    if (snapshotByUserId.has(snapshot.userId)) {
      blockedReasons.push(
        `Ambiguous duplicate snapshot for user ${snapshot.userId}.`,
      );
    }
    snapshotByUserId.set(snapshot.userId, snapshot);
  }

  for (const entry of request.allowlist) {
    const userId = entry.userId.trim();
    const expectedEmail = entry.email.trim().toLowerCase();

    if (!UUID_RE.test(userId) || !expectedEmail.includes("@")) {
      blockedReasons.push(
        `Invalid allowlist entry: userId=${userId}, email=${entry.email}.`,
      );
      continue;
    }
    if (seenIds.has(userId)) {
      blockedReasons.push(`Duplicate userId in allowlist: ${userId}.`);
      continue;
    }
    seenIds.add(userId);

    const snapshot = snapshotByUserId.get(userId);
    if (!snapshot) {
      blockedReasons.push(`No pre-reset snapshot found for ${userId}.`);
      continue;
    }

    if (
      !snapshot.authEmail ||
      snapshot.authEmail.trim().toLowerCase() !== expectedEmail
    ) {
      blockedReasons.push(
        `Ambiguous email identity for ${userId}: expected ${expectedEmail}, found ${
          snapshot.authEmail ?? "null"
        }.`,
      );
      continue;
    }

    if (snapshot.linkedDevoteeIds.length > 1) {
      blockedReasons.push(
        `Ambiguous devotee link for ${userId}: ${snapshot.linkedDevoteeIds.length} devotees reference this Auth user.`,
      );
      continue;
    }

    const linkedDevoteeId = snapshot.linkedDevoteeIds[0] ?? null;
    if (
      snapshot.profileDevoteeId &&
      linkedDevoteeId &&
      snapshot.profileDevoteeId !== linkedDevoteeId
    ) {
      blockedReasons.push(
        `Ambiguous devotee link for ${userId}: profiles.devotee_id (${snapshot.profileDevoteeId}) != devotees.account_user_id (${linkedDevoteeId}).`,
      );
      continue;
    }

    const resolvedDevoteeId = snapshot.profileDevoteeId ?? linkedDevoteeId;
    if (!resolvedDevoteeId) {
      blockedReasons.push(
        `Ambiguous identity: no canonical devotee_id resolved for ${userId}.`,
      );
      continue;
    }

    const isSuperAdmin = snapshot.profileRole === "super_admin" ||
      snapshot.roleCodes.includes("super_admin");
    if (isSuperAdmin) {
      blockedReasons.push(
        `Protected Super Admin account cannot be reset: ${userId} (${expectedEmail}).`,
      );
      continue;
    }

    if (snapshot.isDonationManager) {
      blockedReasons.push(
        `Protected active Donation Manager cannot be reset: ${userId}.`,
      );
      continue;
    }

    if (request.mode === "purge_test_account") {
      if (
        snapshot.donationRowCount > 0 || snapshot.donationRecordedByCount > 0
      ) {
        blockedReasons.push(
          `Financial history protection: ${userId} has donation records (${snapshot.donationRowCount} donor / ${snapshot.donationRecordedByCount} recorded_by).`,
        );
        continue;
      }
      if (snapshot.organizationalRecordCount > 0) {
        blockedReasons.push(
          `Organizational history protection: ${userId} authored/owns ${snapshot.organizationalRecordCount} organizational records.`,
        );
        continue;
      }
      if (snapshot.subordinateAssignmentCount > 0) {
        blockedReasons.push(
          `Organizational hierarchy protection: ${userId} supervises ${snapshot.subordinateAssignmentCount} subordinate role assignments.`,
        );
        continue;
      }

      targetPlans.push({
        userId,
        email: expectedEmail,
        devoteeId: resolvedDevoteeId,
        mode: "purge_test_account",
        steps: [
          "1. Verify offline JSON/SQL pre-reset backup snapshot",
          "2. Break devotee_role_assignments.supervisor_assignment_id references",
          "3. Delete child Sadhana/activity/followup/comment/claim/guidance/audit rows in topological FK order",
          "4. Call Supabase Auth Admin deleteUser(userId) (cascades profiles)",
          "5. Delete orphan devotees row",
          "6. Delete unreferenced profile-photos objects post-commit",
        ],
        postCommitPhotoDeletes: [...snapshot.storagePhotoPaths],
      });
    } else {
      const hasAuthoredRestrictRows = Object.entries(
        snapshot.restrictDependencyCounts,
      ).some(([key, count]) =>
        key.endsWith(".recorded_by") ||
          key.endsWith(".assigned_by") ||
          key.endsWith(".assigned_to") ||
          key.endsWith(".author_user_id") ||
          key.endsWith(".requested_by_user_id") ||
          key.endsWith(".created_by_user_id") ||
          key.endsWith(".assigned_by_user_id") ||
          key.endsWith(".modified_by")
          ? count > 0
          : false
      );

      if (
        hasAuthoredRestrictRows &&
        (!request.reassignmentAdminUserId ||
          !UUID_RE.test(request.reassignmentAdminUserId) ||
          request.reassignmentAdminUserId === userId)
      ) {
        blockedReasons.push(
          `Unlink mode for ${userId} requires a distinct valid reassignmentAdminUserId to preserve ON DELETE RESTRICT authored records.`,
        );
        continue;
      }

      targetPlans.push({
        userId,
        email: expectedEmail,
        devoteeId: resolvedDevoteeId,
        mode: "unlink_login",
        steps: [
          "1. Verify offline JSON/SQL pre-reset backup snapshot",
          "2. Reassign ON DELETE RESTRICT user-authored/financial/organizational references to reassignmentAdminUserId",
          "3. Set devotees.account_user_id = NULL (preserving canonical devotee & Sadhana/donation history)",
          "4. Call Supabase Auth Admin deleteUser(userId) (cascades profiles login row)",
        ],
        postCommitPhotoDeletes: [],
      });
    }
  }

  if (!request.dryRun && !request.backupSnapshotVerified) {
    blockedReasons.push(
      "Execution refused: pre-reset backup snapshot has not been verified.",
    );
  }

  return {
    approvedToExecute: !request.dryRun && blockedReasons.length === 0 &&
      targetPlans.length === request.allowlist.length,
    dryRun: request.dryRun,
    blockedReasons,
    targetPlans,
  };
}
