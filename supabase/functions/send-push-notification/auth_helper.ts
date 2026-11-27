export const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export interface BroadcastCapabilities {
  can_broadcast?: boolean;
  is_super_admin?: boolean;
  preacher_circle_id?: string | null;
  allowed_groups?: unknown[];
}

export interface LegacyBroadcastDecision {
  allowed: boolean;
  status: number;
  error?: string;
  isSuperAdmin: boolean;
  targetCircleId: string | null;
}

const VALID_TARGET_GROUPS = new Set([
  "all",
  "all_preachers",
  "all_counsellees",
  "specific_preacher_counsellees",
  "my_counsellees",
]);

function cleanUuid(value: unknown): string | null {
  const trimmed = String(value ?? "").trim();
  if (!trimmed) return null;
  return UUID_RE.test(trimmed) ? trimmed : null;
}

/**
 * Evaluates legacy v1 push-broadcast requests against canonical active-role
 * broadcast capabilities (`my_sadhna_get_broadcast_capabilities`).
 * Preserves v1 compatibility for active Sub-Preachers sending either
 * `my_counsellees` or `specific_preacher_counsellees` to their own circle.
 */
export function evaluateLegacyBroadcastAuth(input: {
  capabilityError: unknown;
  capabilities: BroadcastCapabilities | null;
  targetGroup: string;
  requestedPreacherId: string | null;
}): LegacyBroadcastDecision {
  if (
    input.capabilityError ||
    !input.capabilities ||
    input.capabilities.can_broadcast !== true
  ) {
    return {
      allowed: false,
      status: 403,
      error: "You are not authorized to send push broadcasts.",
      isSuperAdmin: false,
      targetCircleId: null,
    };
  }

  if (!VALID_TARGET_GROUPS.has(input.targetGroup)) {
    return {
      allowed: false,
      status: 400,
      error: "Invalid target group.",
      isSuperAdmin: false,
      targetCircleId: null,
    };
  }

  const isSuperAdmin = input.capabilities.is_super_admin === true;
  const authorizedCircleId = cleanUuid(input.capabilities.preacher_circle_id);
  const requestedCircleId = cleanUuid(input.requestedPreacherId);
  const allowedGroups = Array.isArray(input.capabilities.allowed_groups)
    ? input.capabilities.allowed_groups.map((v) => String(v))
    : [];

  if (
    input.requestedPreacherId &&
    String(input.requestedPreacherId).trim() !== "" &&
    !requestedCircleId
  ) {
    return {
      allowed: false,
      status: 400,
      error: "A valid preacher circle is required.",
      isSuperAdmin,
      targetCircleId: null,
    };
  }

  if (isSuperAdmin) {
    if (
      input.targetGroup === "specific_preacher_counsellees" &&
      !requestedCircleId
    ) {
      return {
        allowed: false,
        status: 400,
        error: "A preacher circle is required.",
        isSuperAdmin: true,
        targetCircleId: null,
      };
    }
    if (
      input.targetGroup === "my_counsellees" &&
      !authorizedCircleId &&
      !requestedCircleId
    ) {
      return {
        allowed: false,
        status: 400,
        error: "A preacher circle is required.",
        isSuperAdmin: true,
        targetCircleId: null,
      };
    }
    return {
      allowed: true,
      status: 200,
      isSuperAdmin: true,
      targetCircleId: input.targetGroup === "specific_preacher_counsellees" ||
          input.targetGroup === "my_counsellees"
        ? (requestedCircleId ?? authorizedCircleId)
        : null,
    };
  }

  // Non-super-admin (active Sub-Preacher with communications.broadcast):
  // strictly confined to their own active circle.
  if (
    !allowedGroups.includes("my_counsellees") ||
    !authorizedCircleId
  ) {
    return {
      allowed: false,
      status: 403,
      error: "Only your assigned circle is available.",
      isSuperAdmin: false,
      targetCircleId: null,
    };
  }

  if (
    input.targetGroup !== "my_counsellees" &&
    input.targetGroup !== "specific_preacher_counsellees"
  ) {
    return {
      allowed: false,
      status: 403,
      error: "Preachers can broadcast only to their own circle.",
      isSuperAdmin: false,
      targetCircleId: null,
    };
  }

  if (requestedCircleId && requestedCircleId !== authorizedCircleId) {
    return {
      allowed: false,
      status: 403,
      error: "The requested circle is not assigned to you.",
      isSuperAdmin: false,
      targetCircleId: null,
    };
  }

  return {
    allowed: true,
    status: 200,
    isSuperAdmin: false,
    targetCircleId: authorizedCircleId,
  };
}
