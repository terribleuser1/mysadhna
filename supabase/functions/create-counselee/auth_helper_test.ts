import {
  type CanonicalRoleAssignment,
  evaluateCanonicalRoleAssignments,
  evaluateCounseleeAuthRpcResult,
  evaluateExistingTargetAccount,
} from "./auth_helper.ts";

function assert(condition: boolean, message: string): void {
  if (!condition) throw new Error(message);
}

const CIRCLE_A = "11111111-1111-4111-8111-111111111111";
const CIRCLE_B = "22222222-2222-4222-8222-222222222222";
const PARENT_ASSIGN = "33333333-3333-4333-8333-333333333333";

Deno.test("fails closed when authorization RPC returns an error", () => {
  const decision = evaluateCounseleeAuthRpcResult({
    rpcError: new Error("network timeout"),
    rpcData: null,
    requestedCircleId: CIRCLE_A,
  });
  assert(decision.allowed === false, "must deny on RPC error");
  assert(decision.status === 403, "expected 403 status");
});

Deno.test("fails closed when authorization RPC denies disabled/revoked role", () => {
  const decision = evaluateCounseleeAuthRpcResult({
    rpcError: null,
    rpcData: {
      allowed: false,
      reason:
        "Only authorized staff with active devotee-management permission can add counselees.",
    },
    requestedCircleId: CIRCLE_A,
  });
  assert(decision.allowed === false, "must deny when RPC disallows");
  assert(decision.status === 403, "expected 403 status");
});

Deno.test("allows active sub_preacher in own circle and preserves reporting parent", () => {
  const decision = evaluateCounseleeAuthRpcResult({
    rpcError: null,
    rpcData: {
      allowed: true,
      is_super_admin: false,
      is_admin: false,
      can_reassign_circle: false,
      authorized_circle_id: CIRCLE_A,
      reporting_parent_assignment_id: PARENT_ASSIGN,
    },
    requestedCircleId: CIRCLE_A,
  });
  assert(decision.allowed === true, "expected allow");
  assert(decision.authorizedCircleId === CIRCLE_A, "expected CIRCLE_A");
  assert(
    decision.reportingParentAssignmentId === PARENT_ASSIGN,
    "expected reporting parent assignment",
  );
  assert(
    decision.canReassignCircle === false,
    "non-admin must not reassign circles",
  );
});

Deno.test("rejects non-admin requesting a different circle than authorized", () => {
  const decision = evaluateCounseleeAuthRpcResult({
    rpcError: null,
    rpcData: {
      allowed: true,
      is_super_admin: false,
      is_admin: false,
      can_reassign_circle: false,
      authorized_circle_id: CIRCLE_A,
      reporting_parent_assignment_id: PARENT_ASSIGN,
    },
    requestedCircleId: CIRCLE_B,
  });
  assert(decision.allowed === false, "must deny cross-circle request");
  assert(decision.status === 403, "expected 403");
});

Deno.test("canonical evaluator rejects disabled app_role even if profiles.role would be stale", () => {
  const assignments: CanonicalRoleAssignment[] = [
    {
      id: PARENT_ASSIGN,
      roleCode: "sub_preacher",
      roleKind: "hierarchical",
      hierarchyLevel: 700,
      isRoleActive: false, // disabled in app_roles
      isAssignmentActive: true,
      startsOn: "2026-01-01",
      endsOn: null,
      preacherCircleId: CIRCLE_A,
      geographyUnitId: null,
      permissions: ["devotees.manage", "sadhana.record_assisted"],
    },
  ];
  const decision = evaluateCanonicalRoleAssignments({
    assignments,
    requestedCircleId: CIRCLE_A,
    activeCircles: new Set([CIRCLE_A]),
    businessDate: "2026-11-27",
  });
  assert(decision.allowed === false, "disabled role must be denied");
  assert(decision.status === 403, "expected 403");
});

Deno.test("canonical evaluator rejects revoked and expired assignments", () => {
  const revoked: CanonicalRoleAssignment = {
    id: PARENT_ASSIGN,
    roleCode: "sub_preacher",
    roleKind: "hierarchical",
    hierarchyLevel: 700,
    isRoleActive: true,
    isAssignmentActive: false,
    startsOn: "2026-01-01",
    endsOn: null,
    preacherCircleId: CIRCLE_A,
    geographyUnitId: null,
    permissions: ["devotees.manage"],
  };
  const expired: CanonicalRoleAssignment = {
    ...revoked,
    isAssignmentActive: true,
    endsOn: "2026-11-26",
  };
  const future: CanonicalRoleAssignment = {
    ...revoked,
    isAssignmentActive: true,
    startsOn: "2026-11-28",
  };
  for (const a of [revoked, expired, future]) {
    const decision = evaluateCanonicalRoleAssignments({
      assignments: [a],
      requestedCircleId: CIRCLE_A,
      activeCircles: new Set([CIRCLE_A]),
      businessDate: "2026-11-27",
    });
    assert(
      decision.allowed === false,
      `expected deny for ${a.startsOn}/${a.endsOn}`,
    );
  }
});

Deno.test("canonical evaluator supports custom role with devotees.manage and ignores disabled second role", () => {
  const assignments: CanonicalRoleAssignment[] = [
    {
      id: "44444444-4444-4444-8444-444444444444",
      roleCode: "disabled_admin",
      roleKind: "hierarchical",
      hierarchyLevel: 900,
      isRoleActive: false,
      isAssignmentActive: true,
      startsOn: "2026-01-01",
      endsOn: null,
      preacherCircleId: CIRCLE_B,
      geographyUnitId: null,
      permissions: ["devotees.manage"],
    },
    {
      id: PARENT_ASSIGN,
      roleCode: "circle_coordinator_custom",
      roleKind: "hierarchical",
      hierarchyLevel: 650,
      isRoleActive: true,
      isAssignmentActive: true,
      startsOn: "2026-01-01",
      endsOn: null,
      preacherCircleId: CIRCLE_A,
      geographyUnitId: null,
      permissions: ["devotees.manage", "sadhana.record_assisted"],
    },
  ];
  const ownCircle = evaluateCanonicalRoleAssignments({
    assignments,
    requestedCircleId: CIRCLE_A,
    activeCircles: new Set([CIRCLE_A, CIRCLE_B]),
    businessDate: "2026-11-27",
  });
  assert(
    ownCircle.allowed === true,
    "active custom role should allow own circle",
  );
  assert(
    ownCircle.reportingParentAssignmentId === PARENT_ASSIGN,
    "expected parent",
  );

  const disabledCircle = evaluateCanonicalRoleAssignments({
    assignments,
    requestedCircleId: CIRCLE_B,
    activeCircles: new Set([CIRCLE_A, CIRCLE_B]),
    businessDate: "2026-11-27",
  });
  assert(
    disabledCircle.allowed === false,
    "disabled second role's circle must be denied",
  );
});

Deno.test("canonical evaluator denies accountant and base devotee roles", () => {
  const assignments: CanonicalRoleAssignment[] = [
    {
      id: PARENT_ASSIGN,
      roleCode: "accountant",
      roleKind: "special",
      hierarchyLevel: 0,
      isRoleActive: true,
      isAssignmentActive: true,
      startsOn: "2026-01-01",
      endsOn: null,
      preacherCircleId: null,
      geographyUnitId: null,
      permissions: ["donations.manage", "donations.view"],
    },
  ];
  const decision = evaluateCanonicalRoleAssignments({
    assignments,
    requestedCircleId: CIRCLE_A,
    activeCircles: new Set([CIRCLE_A]),
    businessDate: "2026-11-27",
  });
  assert(decision.allowed === false, "accountant must not add counselees");
});

Deno.test("existing target account rejects staff/non-counselee and cross-circle reassignment by non-admin", () => {
  const staff = evaluateExistingTargetAccount({
    existingProfileRole: "counselee",
    existingProfileCircleId: CIRCLE_A,
    activeRoleCodes: ["devotee", "accountant"],
    targetCircleId: CIRCLE_A,
    canReassignCircle: false,
  });
  assert(staff.allowed === false && staff.status === 409, "staff must be 409");

  const reassignDenied = evaluateExistingTargetAccount({
    existingProfileRole: "counselee",
    existingProfileCircleId: CIRCLE_A,
    activeRoleCodes: ["devotee"],
    targetCircleId: CIRCLE_B,
    canReassignCircle: false,
  });
  assert(
    reassignDenied.allowed === false && reassignDenied.status === 403,
    "cross-circle reassign must be denied for non-admin",
  );

  const reassignAllowed = evaluateExistingTargetAccount({
    existingProfileRole: "counselee",
    existingProfileCircleId: CIRCLE_A,
    activeRoleCodes: ["devotee"],
    targetCircleId: CIRCLE_B,
    canReassignCircle: true,
  });
  assert(reassignAllowed.allowed === true, "admin may reassign circle");
});
