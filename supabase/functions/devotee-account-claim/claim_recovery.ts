export function canRecoverCompletedClaim(input: {
  claimedAt: string | null;
  claimedByUserId: string | null;
  authenticatedUserId: string;
  profileDevoteeId: string | null;
  claimDevoteeId: string;
}): boolean {
  return input.claimedAt !== null &&
    input.claimedByUserId === input.authenticatedUserId &&
    input.profileDevoteeId === input.claimDevoteeId;
}
