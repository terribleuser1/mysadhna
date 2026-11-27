import { evaluateLegacyBroadcastAuth } from "./auth_helper.ts";

function assert(condition: boolean, message: string): void {
  if (!condition) throw new Error(message);
}

const CIRCLE_A = "11111111-1111-4111-8111-111111111111";
const CIRCLE_B = "22222222-2222-4222-8222-222222222222";

Deno.test("v1 fails closed when capability RPC errors or denies", () => {
  const errDecision = evaluateLegacyBroadcastAuth({
    capabilityError: new Error("rpc failure"),
    capabilities: null,
    targetGroup: "my_counsellees",
    requestedPreacherId: null,
  });
  assert(errDecision.allowed === false && errDecision.status === 403, "403");

  const denied = evaluateLegacyBroadcastAuth({
    capabilityError: null,
    capabilities: {
      can_broadcast: false,
      is_super_admin: false,
      preacher_circle_id: null,
      allowed_groups: [],
    },
    targetGroup: "my_counsellees",
    requestedPreacherId: null,
  });
  assert(denied.allowed === false && denied.status === 403, "403");
});

Deno.test("v1 allows active sub_preacher to broadcast to own circle via my_counsellees or specific_preacher_counsellees", () => {
  const own = evaluateLegacyBroadcastAuth({
    capabilityError: null,
    capabilities: {
      can_broadcast: true,
      is_super_admin: false,
      preacher_circle_id: CIRCLE_A,
      allowed_groups: ["my_counsellees"],
    },
    targetGroup: "specific_preacher_counsellees",
    requestedPreacherId: CIRCLE_A,
  });
  assert(own.allowed === true && own.targetCircleId === CIRCLE_A, "own circle");
});

Deno.test("v1 blocks sub_preacher from cross-circle or global broadcast", () => {
  const cross = evaluateLegacyBroadcastAuth({
    capabilityError: null,
    capabilities: {
      can_broadcast: true,
      is_super_admin: false,
      preacher_circle_id: CIRCLE_A,
      allowed_groups: ["my_counsellees"],
    },
    targetGroup: "specific_preacher_counsellees",
    requestedPreacherId: CIRCLE_B,
  });
  assert(cross.allowed === false && cross.status === 403, "cross-circle 403");

  const globalAttempt = evaluateLegacyBroadcastAuth({
    capabilityError: null,
    capabilities: {
      can_broadcast: true,
      is_super_admin: false,
      preacher_circle_id: CIRCLE_A,
      allowed_groups: ["my_counsellees"],
    },
    targetGroup: "all",
    requestedPreacherId: null,
  });
  assert(
    globalAttempt.allowed === false && globalAttempt.status === 403,
    "all 403",
  );
});

Deno.test("v1 allows super_admin to broadcast to all or specific circle", () => {
  const sa = evaluateLegacyBroadcastAuth({
    capabilityError: null,
    capabilities: {
      can_broadcast: true,
      is_super_admin: true,
      preacher_circle_id: null,
      allowed_groups: [
        "all",
        "all_preachers",
        "all_counsellees",
        "specific_preacher_counsellees",
      ],
    },
    targetGroup: "specific_preacher_counsellees",
    requestedPreacherId: CIRCLE_B,
  });
  assert(sa.allowed === true && sa.targetCircleId === CIRCLE_B, "super admin");
});
