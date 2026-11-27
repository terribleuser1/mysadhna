/**
 * Regression tests for the send-push-notification-v3 audience filtering logic.
 *
 * These tests reproduce the selection predicate from collectRecipients() so
 * that regressions in audience targeting can be caught without deploying the
 * Edge Function. The logic must stay in sync with index.ts.
 */

function assert(condition: boolean, message: string): void {
  if (!condition) throw new Error(`Assertion failed: ${message}`);
}

/** Replicates the selection predicate from index.ts collectRecipients(). */
function matchesAudience(
  targetGroup: string,
  roles: Set<string>,
): boolean {
  if (targetGroup === "all_preachers") {
    return roles.has("sub_preacher") ||
      roles.has("admin") ||
      roles.has("super_admin");
  }
  if (
    targetGroup === "all_counsellees" ||
    targetGroup === "my_counsellees" ||
    targetGroup === "specific_preacher_counsellees"
  ) {
    const preacherRoles = new Set(["sub_preacher", "admin", "super_admin"]);
    return roles.has("devotee") &&
      ![...roles].some((role) => preacherRoles.has(role));
  }
  return targetGroup === "all";
}

// --- all_preachers audience ---

Deno.test("all_preachers includes sub_preacher", () => {
  assert(
    matchesAudience("all_preachers", new Set(["devotee", "sub_preacher"])),
    "sub_preacher should be included in all_preachers",
  );
});

Deno.test("all_preachers includes admin-role preachers", () => {
  assert(
    matchesAudience("all_preachers", new Set(["devotee", "admin"])),
    "admin should be included in all_preachers",
  );
});

Deno.test("all_preachers includes super_admin-role preachers", () => {
  assert(
    matchesAudience("all_preachers", new Set(["devotee", "super_admin"])),
    "super_admin should be included in all_preachers",
  );
});

Deno.test("all_preachers excludes base devotee-only accounts", () => {
  assert(
    !matchesAudience("all_preachers", new Set(["devotee"])),
    "base devotee must not appear in all_preachers",
  );
});

// --- all_counsellees audience ---

Deno.test("all_counsellees includes pure devotee", () => {
  assert(
    matchesAudience("all_counsellees", new Set(["devotee"])),
    "pure devotee should be in all_counsellees",
  );
});

Deno.test("all_counsellees includes devotee with secondary operational role (mentor)", () => {
  // Devotees with operational roles like mentor/accountant/caretaker are still
  // counsellee-audience recipients and must NOT be excluded.
  assert(
    matchesAudience("all_counsellees", new Set(["devotee", "mentor"])),
    "devotee+mentor should be in all_counsellees",
  );
});

Deno.test("all_counsellees includes devotee with accountant secondary role", () => {
  assert(
    matchesAudience("all_counsellees", new Set(["devotee", "accountant"])),
    "devotee+accountant should be in all_counsellees",
  );
});

Deno.test("all_counsellees excludes sub_preacher (even with devotee base)", () => {
  assert(
    !matchesAudience("all_counsellees", new Set(["devotee", "sub_preacher"])),
    "sub_preacher must be excluded from counsellee audience",
  );
});

Deno.test("all_counsellees excludes admin (even with devotee base)", () => {
  assert(
    !matchesAudience("all_counsellees", new Set(["devotee", "admin"])),
    "admin must be excluded from counsellee audience",
  );
});

Deno.test("all_counsellees excludes super_admin", () => {
  assert(
    !matchesAudience("all_counsellees", new Set(["devotee", "super_admin"])),
    "super_admin must be excluded from counsellee audience",
  );
});

Deno.test("all_counsellees excludes accounts with no devotee base role", () => {
  assert(
    !matchesAudience("all_counsellees", new Set(["mentor"])),
    "mentor without devotee base must be excluded",
  );
});

// --- my_counsellees / specific_preacher_counsellees follow same logic ---

Deno.test("my_counsellees includes devotee with caretaker role", () => {
  assert(
    matchesAudience("my_counsellees", new Set(["devotee", "caretaker"])),
    "devotee+caretaker should be in my_counsellees",
  );
});

Deno.test("specific_preacher_counsellees excludes sub_preacher", () => {
  assert(
    !matchesAudience(
      "specific_preacher_counsellees",
      new Set(["devotee", "sub_preacher"]),
    ),
    "sub_preacher must not appear in specific_preacher_counsellees",
  );
});

// --- all audience ---

Deno.test("all audience includes any devotee", () => {
  assert(
    matchesAudience("all", new Set(["devotee", "super_admin"])),
    "all should include super_admin",
  );
});

Deno.test("unknown targetGroup returns false", () => {
  assert(
    !matchesAudience("unknown_group", new Set(["devotee"])),
    "unknown group must return false",
  );
});
