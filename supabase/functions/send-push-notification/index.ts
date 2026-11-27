import { createClient } from "npm:@supabase/supabase-js@2";
import {
  type BroadcastCapabilities,
  evaluateLegacyBroadcastAuth,
} from "./auth_helper.ts";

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

function readDefaultKeyMap(name: string): string | null {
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
  return readDefaultKeyMap("SUPABASE_PUBLISHABLE_KEYS") ??
    Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ??
    Deno.env.get("SUPABASE_ANON_KEY") ??
    null;
}

function getSecretKey(): string | null {
  return readDefaultKeyMap("SUPABASE_SECRET_KEYS") ??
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
  const claims = base64Url(
    new TextEncoder().encode(JSON.stringify({
      iss: serviceAccount.client_email,
      scope: "https://www.googleapis.com/auth/firebase.messaging",
      aud: "https://oauth2.googleapis.com/token",
      iat: now,
      exp: now + 3500,
    })),
  );
  const unsigned = `${header}.${claims}`;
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
  const assertion = `${unsigned}.${base64Url(signature)}`;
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
      if (targetGroup === "all_preachers") return roles.has("sub_preacher");
      if (
        targetGroup === "all_counsellees" ||
        targetGroup === "my_counsellees" ||
        targetGroup === "specific_preacher_counsellees"
      ) {
        return roles.has("devotee") &&
          [...roles].every((role) => role === "devotee");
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
    const anonKey = getPublishableKey();
    const serviceRoleKey = getSecretKey();
    const serviceAccountRaw = Deno.env.get("FIREBASE_SERVICE_ACCOUNT_JSON");
    if (!supabaseUrl || !anonKey || !serviceRoleKey || !serviceAccountRaw) {
      return jsonResponse(500, {
        error: "Missing Supabase or Firebase server secrets.",
      });
    }

    const authorization = req.headers.get("Authorization");
    if (!authorization?.startsWith("Bearer ")) {
      return jsonResponse(401, { error: "Authentication required." });
    }
    const jwt = authorization.slice("Bearer ".length).trim();
    if (!jwt) {
      return jsonResponse(401, { error: "Authentication required." });
    }

    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: authData, error: authError } = await userClient.auth.getUser(
      jwt,
    );
    if (authError || !authData.user) {
      return jsonResponse(401, { error: "Invalid session." });
    }

    let body: Record<string, unknown>;
    try {
      const parsed = await req.json();
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        return jsonResponse(400, { error: "Invalid request body." });
      }
      body = parsed as Record<string, unknown>;
    } catch {
      return jsonResponse(400, { error: "Invalid request body." });
    }

    const targetGroup = String(body.target_group ?? "");
    const requestedPreacherId = body.target_preacher_id
      ? String(body.target_preacher_id).trim()
      : null;
    const title = String(body.title ?? "").trim().slice(0, 120);
    const messageBody = String(body.body ?? "").trim().slice(0, 2000);
    if (!title || !messageBody) {
      return jsonResponse(400, { error: "Title and message are required." });
    }

    // Authorize strictly via canonical active-role broadcast RPC; never trust
    // legacy profiles.role.
    const { data: capabilities, error: capabilityError } = await userClient.rpc(
      "my_sadhna_get_broadcast_capabilities",
    );
    const authDecision = evaluateLegacyBroadcastAuth({
      capabilityError,
      capabilities: (capabilities ?? null) as BroadcastCapabilities | null,
      targetGroup,
      requestedPreacherId,
    });
    if (!authDecision.allowed) {
      return jsonResponse(authDecision.status, {
        error: authDecision.error ??
          "You are not authorized to send push broadcasts.",
      });
    }

    const admin = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const targetPreacherId = authDecision.targetCircleId;

    if (
      targetGroup === "specific_preacher_counsellees" ||
      targetGroup === "my_counsellees"
    ) {
      if (!targetPreacherId) {
        return jsonResponse(400, { error: "A preacher circle is required." });
      }
      const { data: targetCircle, error: circleError } = await admin
        .from("preachers")
        .select("id")
        .eq("id", targetPreacherId)
        .eq("is_active", true)
        .maybeSingle();
      if (circleError || !targetCircle) {
        return jsonResponse(400, {
          error: "The selected preacher circle is not active.",
        });
      }
    }

    const tokenMap = await collectRecipients(
      admin as unknown as ReturnType<typeof createClient>,
      targetGroup,
      targetPreacherId,
    );
    const uniqueRecipients = [...tokenMap.values()];

    const { error: insertError } = await admin
      .from("notification_broadcasts")
      .insert({
        sender_id: authData.user.id,
        target_group: targetGroup,
        target_preacher_id: targetPreacherId,
        title,
        body: messageBody,
        recipient_count: uniqueRecipients.length,
      });
    if (insertError) throw insertError;

    if (uniqueRecipients.length === 0) {
      return jsonResponse(200, {
        recipientCount: 0,
        sentCount: 0,
        failureCount: 0,
      });
    }

    const serviceAccount = JSON.parse(serviceAccountRaw) as Record<
      string,
      string
    >;
    if (
      serviceAccount.project_id !== "my-sadhna1" ||
      !serviceAccount.client_email ||
      !serviceAccount.private_key
    ) {
      return jsonResponse(500, {
        error: "Notification service is not configured.",
      });
    }
    const accessToken = await getGoogleAccessToken(serviceAccount);
    let sentCount = 0;
    let failureCount = 0;
    const staleProfileIds = new Set<string>();

    const deliveryBatchSize = 10;
    for (
      let offset = 0;
      offset < uniqueRecipients.length;
      offset += deliveryBatchSize
    ) {
      const batch = uniqueRecipients.slice(offset, offset + deliveryBatchSize);
      const results = await Promise.all(batch.map(async (recipient) => {
        try {
          const fcmResponse = await fetch(
            `https://fcm.googleapis.com/v1/projects/${serviceAccount.project_id}/messages:send`,
            {
              method: "POST",
              headers: {
                Authorization: `Bearer ${accessToken}`,
                "Content-Type": "application/json",
              },
              body: JSON.stringify({
                message: {
                  token: recipient.token,
                  notification: { title, body: messageBody },
                  data: { type: "my_sadhna_announcement" },
                  android: { priority: "high" },
                  webpush: { headers: { Urgency: "high" } },
                },
              }),
            },
          );
          if (fcmResponse.ok) return true;

          const errorText = await fcmResponse.text();
          if (
            errorText.includes("UNREGISTERED") ||
            errorText.includes("registration-token-not-registered")
          ) {
            for (const id of recipient.profileIds) staleProfileIds.add(id);
          }
          console.error(
            "FCM delivery failed",
            fcmResponse.status,
            errorText.slice(0, 500),
          );
          return false;
        } catch (deliveryError) {
          console.error(
            "FCM delivery request failed",
            deliveryError,
          );
          return false;
        }
      }));

      sentCount += results.filter(Boolean).length;
      failureCount += results.length - results.filter(Boolean).length;
    }

    const staleIds = [...staleProfileIds];
    for (let start = 0; start < staleIds.length; start += 500) {
      const idChunk = staleIds.slice(start, start + 500);
      const { error: clearTokenError } = await admin
        .from("profiles")
        .update({ fcm_token: null })
        .in("id", idChunk);
      if (clearTokenError) {
        console.error(
          "Failed to clear unregistered FCM token",
          clearTokenError.message,
        );
      }
    }

    return jsonResponse(200, {
      recipientCount: uniqueRecipients.length,
      sentCount,
      failureCount,
    });
  } catch (error) {
    console.error("send-push-notification failed", error);
    return jsonResponse(500, {
      error: "Notification delivery could not be completed.",
    });
  }
});
