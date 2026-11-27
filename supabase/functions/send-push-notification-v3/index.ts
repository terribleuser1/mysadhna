import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

type Candidate = {
  id: string;
  account_user_id: string;
  preacher_circle_id: string | null;
};

type TokenRecipient = {
  token: string;
  profileIds: Set<string>;
};

function jsonResponse(status: number, payload: unknown) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

// Return the canonical My Sadhna business date, not the UTC date.
// Keep timestamps/instants in UTC; only date-only business rules use this.
function getIndiaBusinessDate(): string {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: "Asia/Kolkata",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(new Date());

  const values = Object.fromEntries(
    parts
      .filter((part) => part.type !== "literal")
      .map((part) => [part.type, part.value]),
  );

  return `${values.year}-${values.month}-${values.day}`;
}

function readKeyMap(name: string): string | null {
  const raw = Deno.env.get(name);
  if (!raw) return null;
  try {
    const parsed = JSON.parse(raw) as Record<string, string>;
    return parsed.default ?? Object.values(parsed).find((value) =>
      Boolean(value)
    ) ?? null;
  } catch {
    return null;
  }
}

function getPublishableKey(): string | null {
  return readKeyMap("SUPABASE_PUBLISHABLE_KEYS") ??
    Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ??
    Deno.env.get("SUPABASE_ANON_KEY") ??
    null;
}

function getSecretKey(): string | null {
  return readKeyMap("SUPABASE_SECRET_KEYS") ??
    Deno.env.get("SUPABASE_SECRET_KEY") ??
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ??
    null;
}

function base64Url(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
}

function pemToBytes(pem: string): Uint8Array {
  const clean = pem.replace(
    /-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g,
    "",
  );
  const binary = atob(clean);
  return Uint8Array.from(binary, (char) => char.charCodeAt(0));
}

async function getGoogleAccessToken(
  serviceAccount: Record<string, string>,
): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const header = base64Url(
    new TextEncoder().encode(JSON.stringify({ alg: "RS256", typ: "JWT" })),
  );
  const claims = base64Url(new TextEncoder().encode(JSON.stringify({
    iss: serviceAccount.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3500,
  })));
  const unsigned = header + "." + claims;
  const privateKeyBytes = pemToBytes(serviceAccount.private_key);
  const privateKey = await crypto.subtle.importKey(
    "pkcs8",
    privateKeyBytes.buffer as ArrayBuffer,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = new Uint8Array(
    await crypto.subtle.sign(
      "RSASSA-PKCS1-v1_5",
      privateKey,
      new TextEncoder().encode(unsigned),
    ),
  );
  const assertion = unsigned + "." + base64Url(signature);
  const response = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  const data = await response.json();
  if (!response.ok || !data.access_token) {
    console.error("Google OAuth token exchange failed", response.status);
    throw new Error("Google authentication failed");
  }
  return data.access_token as string;
}

async function fetchActiveRoleCodes(
  admin: ReturnType<typeof createClient>,
  devoteeIds: string[],
  activeRoleCodes: Set<string>,
  today: string,
): Promise<Map<string, Set<string>>> {
  const result = new Map<string, Set<string>>();
  for (let start = 0; start < devoteeIds.length; start += 500) {
    const idChunk = devoteeIds.slice(start, start + 500);
    let lastAssignmentId: string | null = null;
    while (true) {
      let assignmentQuery = admin
        .from("devotee_role_assignments")
        .select("id, devotee_id, role_code")
        .in("devotee_id", idChunk)
        .eq("is_active", true)
        .lte("starts_on", today)
        .or("ends_on.is.null,ends_on.gte." + today)
        .order("id", { ascending: true })
        .limit(500);
      if (lastAssignmentId) {
        assignmentQuery = assignmentQuery.gt("id", lastAssignmentId);
      }
      const { data, error } = await assignmentQuery;
      if (error) throw error;
      const rows = (data ?? []) as Array<{
        id: string;
        devotee_id: string;
        role_code: string;
      }>;
      for (const row of rows) {
        const roleCode = String(row.role_code);
        if (!activeRoleCodes.has(roleCode)) continue;
        const devoteeId = String(row.devotee_id);
        if (!result.has(devoteeId)) result.set(devoteeId, new Set<string>());
        result.get(devoteeId)!.add(roleCode);
      }
      if (rows.length < 500) break;
      lastAssignmentId = String(rows[rows.length - 1].id);
    }
  }
  return result;
}

async function collectRecipients(
  admin: ReturnType<typeof createClient>,
  targetGroup: string,
  targetCircleId: string | null,
): Promise<Map<string, TokenRecipient>> {
  const today = getIndiaBusinessDate();
  const { data: roleRows, error: roleError } = await admin
    .from("app_roles")
    .select("role_code")
    .eq("is_active", true);
  if (roleError) throw roleError;
  const activeRoleCodes = new Set(
    ((roleRows ?? []) as Array<{ role_code: string }>).map((row) =>
      String(row.role_code)
    ),
  );

  const tokenMap = new Map<string, TokenRecipient>();
  let lastDevoteeId: string | null = null;

  while (true) {
    let query = admin
      .from("devotees")
      .select("id, account_user_id, preacher_circle_id")
      .eq("is_active", true)
      .eq("is_approved", true)
      .not("account_user_id", "is", null)
      .order("id", { ascending: true })
      .limit(500);

    if (lastDevoteeId) query = query.gt("id", lastDevoteeId);

    if (
      targetGroup === "my_counsellees" ||
      targetGroup === "specific_preacher_counsellees"
    ) {
      if (!targetCircleId) throw new Error("Missing authorized circle");
      query = query.eq("preacher_circle_id", targetCircleId);
    }

    const { data, error } = await query;
    if (error) throw error;
    const page = (data ?? []) as Candidate[];
    if (page.length === 0) break;

    const rolesByDevotee = await fetchActiveRoleCodes(
      admin,
      page.map((row) => row.id),
      activeRoleCodes,
      today,
    );

    const selected = page.filter((candidate) => {
      const roles = rolesByDevotee.get(candidate.id) ?? new Set<string>();
      if (targetGroup === "all_preachers") {
        // Include devotees who hold sub_preacher, admin, or super_admin roles so
        // senior preachers who have been promoted are not accidentally excluded.
        return roles.has("sub_preacher") ||
          roles.has("admin") ||
          roles.has("super_admin");
      }
      if (
        targetGroup === "all_counsellees" ||
        targetGroup === "my_counsellees" ||
        targetGroup === "specific_preacher_counsellees"
      ) {
        // A devotee is in the counsellee audience if they hold the base "devotee"
        // role and do NOT hold any higher-level preacher / admin role.
        // Secondary operational roles (mentor, accountant, caretaker, etc.) do
        // NOT disqualify a devotee from receiving counsellee-targeted notifications.
        const preacherRoles = new Set(["sub_preacher", "admin", "super_admin"]);
        return roles.has("devotee") &&
          ![...roles].some((role) => preacherRoles.has(role));
      }
      return targetGroup === "all";
    });

    const accountIds = [
      ...new Set(selected.map((row) => row.account_user_id).filter(Boolean)),
    ];
    for (let start = 0; start < accountIds.length; start += 500) {
      const idChunk = accountIds.slice(start, start + 500);
      const { data: profiles, error: profileError } = await admin
        .from("profiles")
        .select("id, fcm_token")
        .in("id", idChunk)
        .not("fcm_token", "is", null)
        .neq("fcm_token", "");
      if (profileError) throw profileError;

      for (
        const profile of (profiles ?? []) as Array<{
          id: string;
          fcm_token: string | null;
        }>
      ) {
        const token = String(profile.fcm_token ?? "").trim();
        const profileId = String(profile.id);
        if (!token) continue;
        if (!tokenMap.has(token)) {
          tokenMap.set(token, { token, profileIds: new Set<string>() });
        }
        tokenMap.get(token)!.profileIds.add(profileId);
      }
    }

    if (page.length < 500) break;
    lastDevoteeId = String(page[page.length - 1].id);
  }

  return tokenMap;
}

async function sendOne(
  projectId: string,
  accessToken: string,
  recipient: TokenRecipient,
  title: string,
  body: string,
): Promise<{ ok: boolean; stale: boolean }> {
  const endpoint = "https://fcm.googleapis.com/v1/projects/" + projectId +
    "/messages:send";
  for (let attempt = 0; attempt < 3; attempt++) {
    try {
      const response = await fetch(endpoint, {
        method: "POST",
        headers: {
          Authorization: "Bearer " + accessToken,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          message: {
            token: recipient.token,
            notification: { title, body },
            data: { type: "my_sadhna_announcement" },
            android: { priority: "high" },
            webpush: { headers: { Urgency: "high" } },
          },
        }),
      });

      if (response.ok) return { ok: true, stale: false };
      const errorText = await response.text();
      const stale = errorText.includes("UNREGISTERED") ||
        errorText.includes("registration-token-not-registered");
      if (stale) return { ok: false, stale: true };

      const retryable = response.status === 429 || response.status >= 500;
      if (!retryable || attempt === 2) {
        console.error(
          "FCM delivery failed",
          response.status,
          errorText.slice(0, 400),
        );
        return { ok: false, stale: false };
      }
    } catch (error) {
      if (attempt === 2) {
        console.error("FCM request failed", error);
        return { ok: false, stale: false };
      }
    }
    await new Promise((resolve) => setTimeout(resolve, 300 * (2 ** attempt)));
  }
  return { ok: false, stale: false };
}

async function sendWithConcurrency(
  projectId: string,
  accessToken: string,
  recipients: TokenRecipient[],
  title: string,
  body: string,
): Promise<
  { sentCount: number; failureCount: number; staleProfileIds: Set<string> }
> {
  let nextIndex = 0;
  let sentCount = 0;
  let failureCount = 0;
  const staleProfileIds = new Set<string>();
  const worker = async () => {
    while (true) {
      const index = nextIndex++;
      if (index >= recipients.length) return;
      const recipient = recipients[index];
      const result = await sendOne(
        projectId,
        accessToken,
        recipient,
        title,
        body,
      );
      if (result.ok) {
        sentCount++;
      } else {
        failureCount++;
        if (result.stale) {
          for (const id of recipient.profileIds) staleProfileIds.add(id);
        }
      }
    }
  };
  const workerCount = Math.min(10, recipients.length);
  await Promise.all(Array.from({ length: workerCount }, () => worker()));
  return { sentCount, failureCount, staleProfileIds };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse(405, { error: "Method not allowed" });
  }

  try {
    const contentLength = Number(req.headers.get("content-length") ?? "0");
    if (contentLength > 8192) {
      return jsonResponse(413, { error: "Request too large." });
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const publishableKey = getPublishableKey();
    const secretKey = getSecretKey();
    const serviceAccountRaw = Deno.env.get("FIREBASE_SERVICE_ACCOUNT_JSON");
    if (!supabaseUrl || !publishableKey || !secretKey || !serviceAccountRaw) {
      console.error("Push function server configuration is incomplete");
      return jsonResponse(500, {
        error: "Notification service is not configured.",
      });
    }

    const authorization = req.headers.get("Authorization");
    if (!authorization?.startsWith("Bearer ")) {
      return jsonResponse(401, { error: "Authentication required." });
    }

    const jwt = authorization.slice("Bearer ".length).trim();
    if (!jwt) return jsonResponse(401, { error: "Authentication required." });

    const userClient = createClient(supabaseUrl, publishableKey, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    // Explicitly validate the bearer JWT; Edge Functions do not have a browser session.
    const { data: authData, error: authError } = await userClient.auth.getUser(
      jwt,
    );
    if (authError || !authData.user) {
      return jsonResponse(401, { error: "Invalid session." });
    }

    const { data: capabilities, error: capabilityError } = await userClient.rpc(
      "my_sadhna_get_broadcast_capabilities",
    );
    if (
      capabilityError || !capabilities || capabilities.can_broadcast !== true
    ) {
      return jsonResponse(403, {
        error: "You are not authorized to send push broadcasts.",
      });
    }

    let bodyData: Record<string, unknown>;
    try {
      bodyData = await req.json();
    } catch {
      return jsonResponse(400, { error: "Invalid request body." });
    }

    const targetGroup = String(bodyData.target_group ?? "");
    const allowedGroups = Array.isArray(capabilities.allowed_groups)
      ? capabilities.allowed_groups.map((value: unknown) => String(value))
      : [];
    if (!allowedGroups.includes(targetGroup)) {
      return jsonResponse(403, {
        error: "You are not authorized for this audience.",
      });
    }

    const isSuperAdmin = capabilities.is_super_admin === true;
    const authorizedCircleId = capabilities.preacher_circle_id
      ? String(capabilities.preacher_circle_id)
      : null;
    const requestedCircleId = bodyData.target_preacher_id
      ? String(bodyData.target_preacher_id).trim()
      : null;
    let targetCircleId: string | null = null;

    if (!isSuperAdmin) {
      if (targetGroup !== "my_counsellees" || !authorizedCircleId) {
        return jsonResponse(403, {
          error: "Only your assigned circle is available.",
        });
      }
      if (requestedCircleId && requestedCircleId !== authorizedCircleId) {
        return jsonResponse(403, {
          error: "The requested circle is not assigned to you.",
        });
      }
      targetCircleId = authorizedCircleId;
    } else if (targetGroup === "specific_preacher_counsellees") {
      targetCircleId = requestedCircleId;
      if (!targetCircleId) {
        return jsonResponse(400, { error: "Choose an active circle." });
      }
      const { data: circle, error: circleError } = await createClient(
        supabaseUrl,
        secretKey,
        {
          auth: { persistSession: false, autoRefreshToken: false },
        },
      ).from("preachers")
        .select("id")
        .eq("id", targetCircleId)
        .eq("is_active", true)
        .maybeSingle();
      if (circleError || !circle) {
        return jsonResponse(400, {
          error: "The selected circle is unavailable.",
        });
      }
    }

    const title = String(bodyData.title ?? "").trim();
    const messageBody = String(bodyData.body ?? "").trim();
    if (!title || !messageBody) {
      return jsonResponse(400, { error: "Title and message are required." });
    }
    if (title.length > 120 || messageBody.length > 2000) {
      return jsonResponse(400, {
        error: "Title or message exceeds the allowed length.",
      });
    }

    let serviceAccount: Record<string, string>;
    try {
      serviceAccount = JSON.parse(serviceAccountRaw) as Record<string, string>;
    } catch {
      console.error("Firebase service account JSON is invalid");
      return jsonResponse(500, {
        error: "Notification service is not configured.",
      });
    }
    if (
      serviceAccount.project_id !== "my-sadhna1" ||
      !serviceAccount.client_email ||
      !serviceAccount.private_key
    ) {
      console.error("Firebase service account configuration is invalid");
      return jsonResponse(500, {
        error: "Notification service is not configured.",
      });
    }

    const admin = createClient(supabaseUrl, secretKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const recipientMap = await collectRecipients(
      admin as unknown as ReturnType<typeof createClient>,
      targetGroup,
      targetCircleId,
    );
    const recipients = [...recipientMap.values()];

    let accessToken: string | null = null;
    if (recipients.length > 0) {
      accessToken = await getGoogleAccessToken(serviceAccount);
    }

    const { error: insertError } = await admin.from("notification_broadcasts")
      .insert({
        sender_id: authData.user.id,
        target_group: targetGroup,
        target_preacher_id: targetCircleId,
        title,
        body: messageBody,
        recipient_count: recipients.length,
      });
    if (insertError) throw insertError;

    if (recipients.length === 0) {
      return jsonResponse(200, {
        recipientCount: 0,
        sentCount: 0,
        failureCount: 0,
      });
    }

    const delivery = await sendWithConcurrency(
      serviceAccount.project_id,
      accessToken!,
      recipients,
      title,
      messageBody,
    );

    const staleIds = [...delivery.staleProfileIds];
    for (let start = 0; start < staleIds.length; start += 500) {
      const idChunk = staleIds.slice(start, start + 500);
      const { error: cleanupError } = await admin
        .from("profiles")
        .update({ fcm_token: null })
        .in("id", idChunk);
      if (cleanupError) {
        console.error("Stale FCM token cleanup failed", cleanupError.message);
      }
    }

    return jsonResponse(200, {
      recipientCount: recipients.length,
      sentCount: delivery.sentCount,
      failureCount: delivery.failureCount,
    });
  } catch (error) {
    console.error("send-push-notification-v3 failed", error);
    return jsonResponse(500, {
      error: "Notification delivery could not be completed.",
    });
  }
});
