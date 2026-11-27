import { createClient } from "npm:@supabase/supabase-js@2";
import { canRecoverCompletedClaim } from "./claim_recovery.ts";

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

function getPublicKey(): string | null {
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

function normalizeCode(value: unknown): string {
  return String(value ?? "").toUpperCase().replaceAll("-", "").replaceAll(
    " ",
    "",
  ).trim();
}

async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(value),
  );
  return Array.from(new Uint8Array(digest)).map((byte) =>
    byte.toString(16).padStart(2, "0")
  ).join("");
}

function createClaimCode(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  const hex = Array.from(bytes).map((byte) =>
    byte.toString(16).padStart(2, "0")
  ).join("").toUpperCase();
  return hex.match(/.{1,4}/g)!.join("-");
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse(405, { error: "Method not allowed." });
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const publicKey = getPublicKey();
    const secretKey = getSecretKey();
    if (!supabaseUrl || !publicKey || !secretKey) {
      return jsonResponse(500, {
        error:
          "Supabase Edge Function environment configuration is incomplete.",
      });
    }

    const authorization = req.headers.get("Authorization");
    if (!authorization?.startsWith("Bearer ")) {
      return jsonResponse(401, { error: "Sign in to My Sadhna first." });
    }

    const userClient = createClient(supabaseUrl, publicKey, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: authData, error: authError } = await userClient.auth
      .getUser();
    if (authError || !authData.user) {
      return jsonResponse(401, {
        error: "Your sign-in session is invalid. Sign in again.",
      });
    }

    const admin = createClient(supabaseUrl, secretKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const body = await req.json().catch(() => ({}));
    const action = String(body.action ?? "");

    if (action === "create") {
      const devoteeId = String(body.devotee_id ?? "").trim();
      const email = String(body.email ?? "").trim().toLowerCase();
      if (
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i
          .test(devoteeId)
      ) {
        return jsonResponse(400, {
          error: "The selected devotee record is invalid.",
        });
      }
      if (email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
        return jsonResponse(400, {
          error: "Enter a valid email address supplied by the devotee.",
        });
      }

      // Authorization is evaluated under the caller's own JWT and reporting scope.
      const { data: canManage, error: scopeError } = await userClient.rpc(
        "my_sadhna_can_manage_devotee",
        { p_target_devotee_id: devoteeId },
      );
      if (scopeError || canManage !== true) {
        return jsonResponse(403, {
          error: "You cannot manage this devotee record.",
        });
      }

      const { data: devotee, error: devoteeError } = await admin
        .from("devotees")
        .select("id, full_name, devotee_code, account_user_id, is_active")
        .eq("id", devoteeId)
        .maybeSingle();
      if (devoteeError) throw devoteeError;
      if (!devotee || devotee.is_active !== true) {
        return jsonResponse(404, {
          error: "The devotee record is unavailable or inactive.",
        });
      }
      if (devotee.account_user_id) {
        return jsonResponse(409, {
          error: "This devotee already has a linked login account.",
        });
      }

      const code = createClaimCode();
      const tokenHash = await sha256Hex(normalizeCode(code));
      const expiresAt = new Date(Date.now() + 7 * 24 * 60 * 60 * 1000)
        .toISOString();

      // SQL32 serializes replacement and redemption per canonical devotee.
      const { error: createClaimError } = await admin.rpc(
        "my_sadhna_create_devotee_account_claim",
        {
          p_devotee_id: devoteeId,
          p_requested_email: email,
          p_token_hash: tokenHash,
          p_requested_by_user_id: authData.user.id,
          p_expires_at: expiresAt,
        },
      );
      if (createClaimError) throw createClaimError;

      return jsonResponse(200, {
        success: true,
        claim_code: code,
        expires_at: expiresAt,
        devotee_name: devotee.full_name,
        devotee_code: devotee.devotee_code,
        requested_email: email,
        message:
          "Share this one-time code with the devotee through a trusted channel. It can be redeemed only by a signed-in account with this verified email address.",
      });
    }

    if (action === "claim") {
      const user = authData.user;
      const email = String(user.email ?? "").trim().toLowerCase();
      if (!email || !user.email_confirmed_at) {
        return jsonResponse(403, {
          error:
            "Verify your account email first, then sign in again before claiming this devotee record.",
        });
      }
      const code = normalizeCode(body.code);
      if (!/^[0-9A-F]{32}$/.test(code)) {
        return jsonResponse(400, {
          error: "Enter the complete 32-character claim code.",
        });
      }
      const tokenHash = await sha256Hex(code);

      const { data: claim, error: claimError } = await admin
        .from("devotee_account_claims")
        .select(
          "id, devotee_id, requested_email, expires_at, claimed_at, claimed_by_user_id",
        )
        .eq("token_hash", tokenHash)
        .maybeSingle();
      if (claimError) throw claimError;
      if (!claim) {
        return jsonResponse(400, {
          error:
            "This code is invalid, expired or has already been used. Ask your counsellor for a new code.",
        });
      }
      if (String(claim.requested_email).trim().toLowerCase() !== email) {
        return jsonResponse(403, {
          error:
            "This code was issued for a different email address. Sign in with the exact verified email provided to your counsellor.",
        });
      }

      if (claim.claimed_at) {
        if (claim.claimed_by_user_id !== user.id) {
          return jsonResponse(400, {
            error:
              "This code is invalid, expired or has already been used. Ask your counsellor for a new code.",
          });
        }

        // Redemption may have committed even if the previous response was
        // lost. Only the same verified account can recover its completed claim.
        const { data: profile, error: profileError } = await admin
          .from("profiles")
          .select("devotee_id")
          .eq("id", user.id)
          .maybeSingle();
        if (profileError) throw profileError;
        if (
          !canRecoverCompletedClaim({
            claimedAt: claim.claimed_at,
            claimedByUserId: claim.claimed_by_user_id,
            authenticatedUserId: user.id,
            profileDevoteeId: profile?.devotee_id ?? null,
            claimDevoteeId: claim.devotee_id,
          })
        ) {
          return jsonResponse(400, {
            error:
              "This code is invalid, expired or has already been used. Ask your counsellor for a new code.",
          });
        }

        const { data: canonicalDevotee, error: canonicalError } = await admin
          .from("devotees")
          .select("id, full_name, devotee_code")
          .eq("id", claim.devotee_id)
          .single();
        if (canonicalError) throw canonicalError;

        return jsonResponse(200, {
          success: true,
          devotee_id: canonicalDevotee.id,
          devotee_name: canonicalDevotee.full_name,
          devotee_code: canonicalDevotee.devotee_code,
          message:
            "Your login is now linked to the existing devotee record. Existing Sadhana history has been retained.",
        });
      }

      if (new Date(claim.expires_at).getTime() <= Date.now()) {
        return jsonResponse(400, {
          error:
            "This code is invalid, expired or has already been used. Ask your counsellor for a new code.",
        });
      }

      const { data: canonicalDevoteeId, error: completeError } = await admin
        .rpc(
          "my_sadhna_claim_devotee_account_claim",
          { p_claim_id: claim.id, p_user_id: user.id },
        );
      if (completeError) throw completeError;

      const { data: canonicalDevotee, error: canonicalError } = await admin
        .from("devotees")
        .select("id, full_name, devotee_code")
        .eq("id", canonicalDevoteeId)
        .single();
      if (canonicalError) throw canonicalError;

      return jsonResponse(200, {
        success: true,
        devotee_id: canonicalDevotee.id,
        devotee_name: canonicalDevotee.full_name,
        devotee_code: canonicalDevotee.devotee_code,
        message:
          "Your login is now linked to the existing devotee record. Existing Sadhana history has been retained.",
      });
    }

    return jsonResponse(400, {
      error: "Unsupported action. Use create or claim.",
    });
  } catch (error) {
    console.error("devotee-account-claim failed", error);
    return jsonResponse(500, {
      error: error instanceof Error
        ? error.message
        : "Unexpected account-claim error.",
    });
  }
});
