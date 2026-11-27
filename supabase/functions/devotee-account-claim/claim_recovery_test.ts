import { canRecoverCompletedClaim } from "./claim_recovery.ts";

function assertEqual(actual: boolean, expected: boolean): void {
  if (actual !== expected) {
    throw new Error(`Expected ${expected}, received ${actual}.`);
  }
}

Deno.test("completed claim can be recovered by its linked account", () => {
  assertEqual(
    canRecoverCompletedClaim({
      claimedAt: "2026-11-26T12:00:00.000Z",
      claimedByUserId: "user-a",
      authenticatedUserId: "user-a",
      profileDevoteeId: "devotee-a",
      claimDevoteeId: "devotee-a",
    }),
    true,
  );
});

Deno.test("completed claim cannot be recovered by another account", () => {
  assertEqual(
    canRecoverCompletedClaim({
      claimedAt: "2026-11-26T12:00:00.000Z",
      claimedByUserId: "user-a",
      authenticatedUserId: "user-b",
      profileDevoteeId: "devotee-a",
      claimDevoteeId: "devotee-a",
    }),
    false,
  );
});

Deno.test("recovery requires the profile to retain the claimed devotee ID", () => {
  assertEqual(
    canRecoverCompletedClaim({
      claimedAt: "2026-11-26T12:00:00.000Z",
      claimedByUserId: "user-a",
      authenticatedUserId: "user-a",
      profileDevoteeId: "other-devotee",
      claimDevoteeId: "devotee-a",
    }),
    false,
  );
});

Deno.test("unclaimed requests cannot use the recovery path", () => {
  assertEqual(
    canRecoverCompletedClaim({
      claimedAt: null,
      claimedByUserId: null,
      authenticatedUserId: "user-a",
      profileDevoteeId: "devotee-a",
      claimDevoteeId: "devotee-a",
    }),
    false,
  );
});
