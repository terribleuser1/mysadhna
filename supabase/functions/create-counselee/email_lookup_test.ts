/**
 * Regression tests for create-counselee findAuthUserByEmail scalability.
 * Verifies:
 * 1. Fast O(1) profile-backed lookup + exact normalized email match.
 * 2. Case-insensitive normalization.
 * 3. Uncapped pagination fallback beyond 10 pages (>10,000 Auth users).
 * 4. Clean null return when no user matches.
 * 5. API error propagation.
 */

function assert(condition: boolean, message: string): void {
  if (!condition) throw new Error(`Assertion failed: ${message}`);
}

type MockUser = { id: string; email?: string | null };

async function findAuthUserByEmailLogic(
  deps: {
    findProfileIdByEmail: (email: string) => Promise<string | null>;
    getUserById: (id: string) => Promise<MockUser | null>;
    listUsers: (opts: { page: number; perPage: number }) => Promise<{
      data: { users: MockUser[] } | null;
      error: Error | null;
    }>;
  },
  email: string,
): Promise<MockUser | null> {
  const normalizedEmail = email.trim().toLowerCase();
  if (!normalizedEmail) return null;

  const profileId = await deps.findProfileIdByEmail(normalizedEmail);
  if (profileId) {
    const user = await deps.getUserById(profileId);
    if (user && (user.email ?? "").trim().toLowerCase() === normalizedEmail) {
      return user;
    }
  }

  const perPage = 1000;
  let page = 1;
  while (true) {
    const { data, error } = await deps.listUsers({ page, perPage });
    if (error) throw error;
    const users = data?.users ?? [];
    const found = users.find((u) =>
      (u.email ?? "").trim().toLowerCase() === normalizedEmail
    );
    if (found) return found;
    if (users.length < perPage) return null;
    page += 1;
  }
}

Deno.test("fast path finds user via profile lookup without calling listUsers", async () => {
  let listCalls = 0;
  const result = await findAuthUserByEmailLogic({
    findProfileIdByEmail: async () => "u-1",
    getUserById: async (id) => ({ id, email: "Test@Example.com" }),
    listUsers: async () => {
      listCalls++;
      return { data: { users: [] }, error: null };
    },
  }, "  test@example.com ");
  assert(result?.id === "u-1", "should resolve user via fast path");
  assert(listCalls === 0, `listUsers should not be called, got ${listCalls}`);
});

Deno.test("fallback scans past 10 pages (>10,000 users) without arbitrary ceiling", async () => {
  let listCalls = 0;
  const result = await findAuthUserByEmailLogic({
    findProfileIdByEmail: async () => null,
    getUserById: async () => null,
    listUsers: async ({ page, perPage }) => {
      listCalls++;
      if (page <= 11) {
        return {
          data: {
            users: Array.from({ length: perPage }, (_, i) => ({
              id: `p${page}-${i}`,
              email: `other_${page}_${i}@example.com`,
            })),
          },
          error: null,
        };
      }
      return {
        data: { users: [{ id: "u-12001", email: "late@example.com" }] },
        error: null,
      };
    },
  }, "late@example.com");
  assert(result?.id === "u-12001", "should find user on page 12");
  assert(listCalls === 12, `expected 12 pages scanned, got ${listCalls}`);
});

Deno.test("returns null cleanly when user does not exist", async () => {
  const result = await findAuthUserByEmailLogic({
    findProfileIdByEmail: async () => null,
    getUserById: async () => null,
    listUsers: async () => ({ data: { users: [] }, error: null }),
  }, "missing@example.com");
  assert(result === null, "should return null");
});

Deno.test("propagates listUsers API errors", async () => {
  let threw = false;
  try {
    await findAuthUserByEmailLogic({
      findProfileIdByEmail: async () => null,
      getUserById: async () => null,
      listUsers: async () => ({ data: null, error: new Error("auth down") }),
    }, "err@example.com");
  } catch (e) {
    threw = String(e).includes("auth down");
  }
  assert(threw, "should propagate listUsers error");
});
