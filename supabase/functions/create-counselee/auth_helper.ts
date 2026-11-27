export const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export interface CounseleeAuthRpcResult {
  allowed?: boolean;
  is_super_admin?: boolean;
  is_admin?: boolean;
  can_reassign_circle?: boolean;
  authorized_circle_id?: string | null;
  reporting_parent_assignment_id?: string | null;
  reason?: string | null;
}

export interface CounseleeAuthDecision {
  allowed: boolean;
  status: number;
  error?: string;
  isAdminOrSuperAdmin: boolean;
  canReassignCircle: boolean;
  authorizedCircleId: string | null;
  reportingParentAssignmentId: string | null;
}

export interface CanonicalRoleAssignment {
  id: string;
  roleCode: string;
  roleKind: "hierarchical" | "special" | "base";
  hierarchyLevel: number;
  isRoleActive: boolean;
  isAssignmentActive: boolean;
  startsOn: string;
  endsOn: string | null;
  preacherCircleId: string | null;
  geographyUnitId: string | null;
  permissions: string[];
}

function cleanUuid(value: unknown): string | null {
  const trimmed = String(value ?? "").trim();
  if (!trimmed) return null;
  return UUID_RE.test(trimmed) ? trimmed : null;
}

export function getIndiaBusinessDate(now: Date = new Date()): string {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: "Asia/Kolkata",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(now);

  const values = Object.fromEntries(
    parts
      .filter((part) => part.type !== "literal")
      .map((part) => [part.type, part.value]),
  );

  return `${values.year}-${values.month}-${values.day}`;
}

export function evaluateCounseleeAuthRpcResult(input: {
  rpcError: unknown;
  rpcData: CounseleeAuthRpcResult | null;
  requestedCircleId: string | null;
}): CounseleeAuthDecision {
  // Fail closed on any authorization lookup error or malformed RPC payload.
  if (input.rpcError || !input.rpcData || typeof input.rpcData !== "object") {
    return {
      allowed: false,
      status: 403,
      error: "Authorization check failed. Counselee creation is denied.",
      isAdminOrSuperAdmin: false,
      canReassignCircle: false,
      authorizedCircleId: null,
      reportingParentAssignmentId: null,
    };
  }

  if (input.rpcData.allowed !== true) {
    const reason = String(input.rpcData.reason ?? "").trim();
    return {
      allowed: false,
      status: 403,
      error: reason ||
        "Only authorized staff with active devotee-management permission can add counselees.",
      isAdminOrSuperAdmin: false,
      canReassignCircle: false,
      authorizedCircleId: null,
      reportingParentAssignmentId: null,
    };
  }

  const isAdminOrSuperAdmin = input.rpcData.is_super_admin === true ||
    input.rpcData.is_admin === true;
  const canReassignCircle = input.rpcData.can_reassign_circle === true ||
    isAdminOrSuperAdmin;
  const requestedCircleId = cleanUuid(input.requestedCircleId);
  const authorizedCircleId = cleanUuid(input.rpcData.authorized_circle_id) ??
    requestedCircleId;
  const reportingParentAssignmentId = cleanUuid(
    input.rpcData.reporting_parent_assignment_id,
  );

  if (!authorizedCircleId) {
    return {
      allowed: false,
      status: 400,
      error: "Choose an active preacher circle.",
      isAdminOrSuperAdmin,
      canReassignCircle,
      authorizedCircleId: null,
      reportingParentAssignmentId: null,
    };
  }

  if (
    requestedCircleId &&
    !canReassignCircle &&
    requestedCircleId !== authorizedCircleId
  ) {
    return {
      allowed: false,
      status: 403,
      error: "The requested preacher circle is outside your active role scope.",
      isAdminOrSuperAdmin: false,
      canReassignCircle: false,
      authorizedCircleId: null,
      reportingParentAssignmentId: null,
    };
  }

  return {
    allowed: true,
    status: 200,
    isAdminOrSuperAdmin,
    canReassignCircle,
    authorizedCircleId,
    reportingParentAssignmentId,
  };
}

export function evaluateExistingTargetAccount(input: {
  existingProfileRole: string | null;
  existingProfileCircleId: string | null;
  activeRoleCodes: string[];
  targetCircleId: string;
  canReassignCircle: boolean;
}): { allowed: boolean; status: number; error?: string } {
  if (
    input.existingProfileRole !== null &&
    input.existingProfileRole !== "counselee"
  ) {
    return {
      allowed: false,
      status: 409,
      error:
        "This email already belongs to a non-counselee account. Ask Super Admin to manage its role.",
    };
  }

  const hasNonBaseActiveRole = input.activeRoleCodes.some((roleCode) =>
    roleCode !== "devotee"
  );
  if (hasNonBaseActiveRole) {
    return {
      allowed: false,
      status: 409,
      error:
        "This email already belongs to a staff or special-role account. Ask Super Admin to manage its role.",
    };
  }

  if (
    input.existingProfileCircleId &&
    input.existingProfileCircleId !== input.targetCircleId &&
    !input.canReassignCircle
  ) {
    return {
      allowed: false,
      status: 403,
      error:
        "This account is already assigned to another preacher circle. Only an administrator can reassign it.",
    };
  }

  return { allowed: true, status: 200 };
}

export function isAssignmentActiveOnDate(
  assignment: CanonicalRoleAssignment,
  businessDate: string,
): boolean {
  return assignment.isRoleActive === true &&
    assignment.isAssignmentActive === true &&
    assignment.startsOn <= businessDate &&
    (assignment.endsOn === null || assignment.endsOn >= businessDate);
}

/**
 * Pure canonical role-assignment evaluator used to verify edge-case rules
 * independently of database state (stale profiles.role is intentionally ignored).
 */
export function evaluateCanonicalRoleAssignments(input: {
  assignments: CanonicalRoleAssignment[];
  requestedCircleId: string | null;
  activeCircles: Set<string>;
  businessDate: string;
}): CounseleeAuthDecision {
  const valid = input.assignments.filter((a) =>
    isAssignmentActiveOnDate(a, input.businessDate)
  );

  const isSuperAdmin = valid.some((a) => a.roleCode === "super_admin");
  const isAdmin = isSuperAdmin ||
    valid.some((a) => a.roleCode === "administrator");

  const manageAssignments = valid.filter((a) =>
    isSuperAdmin || a.permissions.includes("devotees.manage")
  );

  if (manageAssignments.length === 0) {
    return {
      allowed: false,
      status: 403,
      error:
        "Only authorized staff with active devotee-management permission can add counselees.",
      isAdminOrSuperAdmin: false,
      canReassignCircle: false,
      authorizedCircleId: null,
      reportingParentAssignmentId: null,
    };
  }

  if (isAdmin) {
    const circleId = cleanUuid(input.requestedCircleId);
    if (!circleId) {
      return {
        allowed: false,
        status: 400,
        error: "Choose an active preacher circle.",
        isAdminOrSuperAdmin: true,
        canReassignCircle: true,
        authorizedCircleId: null,
        reportingParentAssignmentId: null,
      };
    }
    if (!input.activeCircles.has(circleId)) {
      return {
        allowed: false,
        status: 400,
        error: "The selected preacher circle is not active.",
        isAdminOrSuperAdmin: true,
        canReassignCircle: true,
        authorizedCircleId: null,
        reportingParentAssignmentId: null,
      };
    }
    return {
      allowed: true,
      status: 200,
      isAdminOrSuperAdmin: true,
      canReassignCircle: true,
      authorizedCircleId: circleId,
      reportingParentAssignmentId: null,
    };
  }

  const circleScoped = manageAssignments.filter((a) =>
    a.preacherCircleId !== null && input.activeCircles.has(a.preacherCircleId)
  );

  let targetCircleId = cleanUuid(input.requestedCircleId);
  if (!targetCircleId) {
    circleScoped.sort((a, b) => a.hierarchyLevel - b.hierarchyLevel);
    targetCircleId = circleScoped[0]?.preacherCircleId ?? null;
  }

  if (!targetCircleId || !input.activeCircles.has(targetCircleId)) {
    return {
      allowed: false,
      status: 403,
      error: "The selected preacher circle is not active or not assigned.",
      isAdminOrSuperAdmin: false,
      canReassignCircle: false,
      authorizedCircleId: null,
      reportingParentAssignmentId: null,
    };
  }

  const matching = circleScoped
    .filter((a) => a.preacherCircleId === targetCircleId)
    .sort((a, b) => a.hierarchyLevel - b.hierarchyLevel);

  if (matching.length === 0) {
    return {
      allowed: false,
      status: 403,
      error: "The requested preacher circle is outside your active role scope.",
      isAdminOrSuperAdmin: false,
      canReassignCircle: false,
      authorizedCircleId: null,
      reportingParentAssignmentId: null,
    };
  }

  const reportingParent = matching.find((a) =>
    a.roleKind === "hierarchical" &&
    a.permissions.includes("sadhana.record_assisted")
  );

  return {
    allowed: true,
    status: 200,
    isAdminOrSuperAdmin: false,
    canReassignCircle: false,
    authorizedCircleId: targetCircleId,
    reportingParentAssignmentId: reportingParent?.id ?? null,
  };
}
