import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";
import {
  type CounseleeAuthRpcResult,
  evaluateCounseleeAuthRpcResult,
  evaluateExistingTargetAccount,
  getIndiaBusinessDate,
  UUID_RE,
} from "./auth_helper.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function jsonResponse(status: number, payload: unknown) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

const clean = (value: unknown) => String(value ?? "").trim();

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

async function findAuthUserByEmail(
  admin: SupabaseClient,
  email: string,
) {
  const normalizedEmail = email.trim().toLowerCase();
  if (!normalizedEmail) return null;

  // Fast path: O(1) lookup via synced public.profiles.email, then verify
  // exact normalized email on the Auth user record via getUserById.
  const { data: profileRow, error: profileError } = await admin
    .from("profiles")
    .select("id")
    .ilike("email", normalizedEmail)
    .limit(1)
    .maybeSingle();

  if (!profileError && profileRow?.id) {
    const { data: userData, error: userError } = await admin.auth.admin
      .getUserById(String(profileRow.id));
    if (!userError && userData?.user) {
      if ((userData.user.email ?? "").trim().toLowerCase() === normalizedEmail) {
        return userData.user;
      }
    }
  }

  // Fallback for Auth users without a synced profile row: paginate through
  // listUsers without an arbitrary 10-page ceiling until the final page.
  const perPage = 1000;
  let page = 1;
  while (true) {
    const { data, error } = await admin.auth.admin.listUsers({
      page,
      perPage,
    });
    if (error) throw error;
    const users = data?.users ?? [];
    const found = users.find((user) =>
      (user.email ?? "").trim().toLowerCase() === normalizedEmail
    );
    if (found) return found;
    if (users.length < perPage) return null;
    page += 1;
  }
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse(405, { error: "Method not allowed" });
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const anonKey = getPublishableKey();
    const serviceRoleKey = getSecretKey();
    if (!supabaseUrl || !anonKey || !serviceRoleKey) {
      return jsonResponse(500, {
        error: "Missing Supabase Edge Function environment configuration.",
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

    const requestedPreacherId = clean(body.preacher_id) || null;
    if (requestedPreacherId && !UUID_RE.test(requestedPreacherId)) {
      return jsonResponse(400, { error: "Choose a valid preacher circle." });
    }

    // Authorize strictly via canonical role/permission/scope RPC under the
    // caller's JWT. Never trust legacy profiles.role for authorization.
    const { data: authRpcData, error: authRpcError } = await userClient.rpc(
      "my_sadhna_can_create_counselee",
      { p_target_circle_id: requestedPreacherId },
    );
    const authDecision = evaluateCounseleeAuthRpcResult({
      rpcError: authRpcError,
      rpcData: (authRpcData ?? null) as CounseleeAuthRpcResult | null,
      requestedCircleId: requestedPreacherId,
    });
    if (!authDecision.allowed || !authDecision.authorizedCircleId) {
      return jsonResponse(authDecision.status, {
        error: authDecision.error ?? "Not authorized to add counselees.",
      });
    }

    const preacherId = authDecision.authorizedCircleId;
    const fullName = clean(body.full_name);
    const email = clean(body.email).toLowerCase();
    const phone = clean(body.phone_number);
    const profession = clean(body.profession);
    const education = clean(body.education);
    const city = clean(body.city);
    const state = clean(body.state);

    if (fullName.length < 2) {
      return jsonResponse(400, { error: "Enter the counselee's full name." });
    }
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
      return jsonResponse(400, { error: "Enter a valid email address." });
    }
    if (!/^[6-9]\d{9}$/.test(phone)) {
      return jsonResponse(400, {
        error: "Enter a valid 10-digit Indian mobile number.",
      });
    }
    if (!profession || !education || !city || !state) {
      return jsonResponse(400, {
        error: "Profession, qualification, state and city are required.",
      });
    }

    const admin = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const { data: preacher, error: preacherError } = await admin
      .from("preachers")
      .select("id, is_active")
      .eq("id", preacherId)
      .maybeSingle();
    if (preacherError || !preacher || preacher.is_active !== true) {
      return jsonResponse(400, {
        error: "The selected preacher circle is not active.",
      });
    }

    let authUser = await findAuthUserByEmail(admin, email);
    let invitationSent = false;
    if (!authUser) {
      // Use Supabase Auth Admin instead of writing directly to auth.users.
      // Supabase sends an invitation link so this account has a supported sign-in path.
      const { data: inviteData, error: inviteError } = await admin.auth.admin
        .inviteUserByEmail(email, {
          data: {
            full_name: fullName,
            name: fullName,
            preacher_id: preacherId,
            preacher_referral: preacherId,
          },
          redirectTo: "https://mysadhna.vercel.app",
        });
      if (inviteError || !inviteData.user) {
        return jsonResponse(400, {
          error: inviteError?.message ??
            "Supabase could not create the invitation.",
        });
      }
      authUser = inviteData.user;
      invitationSent = true;
    }

    const { data: existingProfile, error: profileReadError } = await admin
      .from("profiles")
      .select(
        "id, devotee_id, role, full_name, email, phone_number, preacher_id, profession, education, address, city, state, avatar_url, is_approved, hide_name_on_leaderboard",
      )
      .eq("id", authUser.id)
      .maybeSingle();
    if (profileReadError) throw profileReadError;

    const today = getIndiaBusinessDate();
    let activeRoleCodes: string[] = [];
    if (existingProfile?.devotee_id) {
      const { data: roleRows, error: roleReadError } = await admin
        .from("devotee_role_assignments")
        .select("role_code, app_roles!inner(is_active)")
        .eq("devotee_id", existingProfile.devotee_id)
        .eq("is_active", true)
        .eq("app_roles.is_active", true)
        .lte("starts_on", today)
        .or(`ends_on.is.null,ends_on.gte.${today}`);
      if (roleReadError) throw roleReadError;
      activeRoleCodes = (roleRows ?? []).map((row) =>
        String((row as { role_code: string }).role_code)
      );
    }

    const targetCheck = evaluateExistingTargetAccount({
      existingProfileRole: existingProfile
        ? String(existingProfile.role)
        : null,
      existingProfileCircleId: existingProfile?.preacher_id
        ? String(existingProfile.preacher_id)
        : null,
      activeRoleCodes,
      targetCircleId: preacherId,
      canReassignCircle: authDecision.canReassignCircle,
    });
    if (!targetCheck.allowed) {
      return jsonResponse(targetCheck.status, {
        error: targetCheck.error ?? "Target account cannot be modified.",
      });
    }

    const metadata = authUser.user_metadata ?? {};
    const avatarUrl = clean(metadata.avatar_url ?? metadata.picture) || null;
    const values: Record<string, unknown> = {
      id: authUser.id,
      role: "counselee",
      full_name: clean(existingProfile?.full_name) || fullName,
      email,
      phone_number: clean(existingProfile?.phone_number) || phone,
      preacher_id: preacherId,
      profession: clean(existingProfile?.profession) || profession,
      education: clean(existingProfile?.education) || education,
      address: clean(existingProfile?.address) ||
        `${clean(existingProfile?.city) || city}, ${
          clean(existingProfile?.state) || state
        }`,
      city: clean(existingProfile?.city) || city,
      state: clean(existingProfile?.state) || state,
      avatar_url: clean(existingProfile?.avatar_url) || avatarUrl,
      is_approved: existingProfile?.is_approved ?? true,
      updated_at: new Date().toISOString(),
    };
    if (!existingProfile) values.hide_name_on_leaderboard = false;

    const { error: upsertError } = await admin.from("profiles").upsert(
      values,
      { onConflict: "id" },
    );
    if (upsertError) throw upsertError;

    // Ensure the canonical base 'devotee' role assignment points to the active
    // reporting parent when one can be resolved.
    if (authDecision.reportingParentAssignmentId) {
      const { data: syncedProfile, error: syncedError } = await admin
        .from("profiles")
        .select("devotee_id")
        .eq("id", authUser.id)
        .maybeSingle();
      if (syncedError) throw syncedError;

      const devoteeId = syncedProfile?.devotee_id
        ? String(syncedProfile.devotee_id)
        : null;
      if (devoteeId) {
        const baseQuery = admin
          .from("devotee_role_assignments")
          .select("id, supervisor_assignment_id")
          .eq("devotee_id", devoteeId)
          .eq("role_code", "devotee")
          .eq("is_active", true)
          .order("created_at", { ascending: true })
          .limit(1);
        const { data: baseRows, error: baseReadError } = await baseQuery;
        if (baseReadError) throw baseReadError;

        const baseAssignment = baseRows?.[0] as
          | { id: string; supervisor_assignment_id: string | null }
          | undefined;
        const circleChanged = Boolean(
          existingProfile?.preacher_id &&
            String(existingProfile.preacher_id) !== preacherId,
        );
        if (
          baseAssignment &&
          (!baseAssignment.supervisor_assignment_id || circleChanged)
        ) {
          const { error: linkError } = await admin
            .from("devotee_role_assignments")
            .update({
              supervisor_assignment_id:
                authDecision.reportingParentAssignmentId,
              updated_at: new Date().toISOString(),
            })
            .eq("id", baseAssignment.id);
          if (linkError) throw linkError;
        }
      }
    }

    return jsonResponse(200, {
      success: true,
      user_id: authUser.id,
      existing_account: !invitationSent,
      invitation_sent: invitationSent,
      profile_complete: false,
      reporting_parent_assignment_id: authDecision.reportingParentAssignmentId,
      message: invitationSent
        ? "Invitation created. The counselee must complete date of birth at first sign-in."
        : "Existing account attached to the selected preacher circle. Missing details are required at next sign-in.",
    });
  } catch (error) {
    console.error("create-counselee failed", error);
    return jsonResponse(500, {
      error: error instanceof Error
        ? error.message
        : "Unexpected server error.",
    });
  }
});
