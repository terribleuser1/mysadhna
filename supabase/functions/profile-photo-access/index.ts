import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const BUCKET = "profile-photos";
const MAX_PHOTO_BYTES = 153600;
const SIGNED_URL_SECONDS = 120;
const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const IMMUTABLE_PHOTO_FILENAME_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\.jpg$/i;

function isOwnedPhotoPath(userId: string, path: string): boolean {
  if (path === `${userId}/profile.jpg`) return true;
  const prefix = `${userId}/`;
  return path.startsWith(prefix) &&
    IMMUTABLE_PHOTO_FILENAME_RE.test(path.slice(prefix.length));
}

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

function isSafeHttpsUrl(value: unknown): value is string {
  if (typeof value !== "string" || value.length > 2048) return false;
  try {
    const url = new URL(value);
    return url.protocol === "https:" && url.username === "" &&
      url.password === "";
  } catch {
    return false;
  }
}

function decodeJpegBase64(value: unknown): Uint8Array {
  if (typeof value !== "string" || value.length === 0) {
    throw new Error("Choose a profile photo before uploading.");
  }
  if (value.length > Math.ceil(MAX_PHOTO_BYTES * 4 / 3) + 8) {
    throw new Error("Profile photo exceeds the 150 KB limit.");
  }

  const binary = atob(value);
  const bytes = Uint8Array.from(binary, (character) => character.charCodeAt(0));
  if (bytes.length === 0 || bytes.length > MAX_PHOTO_BYTES) {
    throw new Error("Profile photo must be no larger than 150 KB.");
  }
  if (
    bytes.length < 3 || bytes[0] !== 0xff || bytes[1] !== 0xd8 ||
    bytes[2] !== 0xff
  ) {
    throw new Error("Only compressed JPEG profile photos are accepted.");
  }
  return bytes;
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
      return jsonResponse(401, { error: "Authentication required." });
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
    const callerId = authData.user.id;
    const body = await req.json().catch(() => ({}));
    const action = String(body.action ?? "");

    if (action === "upload") {
      const bytes = decodeJpegBase64(body.image_base64);
      const path = `${callerId}/${crypto.randomUUID()}.jpg`;
      const { error: uploadError } = await admin.storage.from(BUCKET).upload(
        path,
        bytes,
        {
          contentType: "image/jpeg",
          cacheControl: "60",
          upsert: false,
        },
      );
      if (uploadError) throw uploadError;

      // If the RPC response is ambiguous, retain this unique object. The DB
      // may have committed the pointer swap even if the client saw a timeout.
      const { data: oldPath, error: savePathError } = await userClient.rpc(
        "my_sadhna_replace_own_profile_photo_path_v2",
        { p_path: path },
      );
      if (savePathError) {
        // A failed response can still follow a committed RPC. Confirm the
        // profile pointer before deleting the newly uploaded object.
        const { data: savedProfile, error: verifyError } = await admin
          .from("profiles")
          .select("avatar_storage_path")
          .eq("id", callerId)
          .maybeSingle();

        if (verifyError) {
          console.error(
            "Could not verify profile photo pointer after RPC error",
            callerId,
            verifyError,
          );
          throw savePathError;
        }

        if (savedProfile?.avatar_storage_path === path) {
          // The pointer swap committed despite the lost/failed response.
          // Keep the current object; the former object can be cleaned later.
          return jsonResponse(200, { success: true, user_id: callerId });
        }

        const { error: rollbackError } = await admin.storage
          .from(BUCKET)
          .remove([path]);
        if (rollbackError) {
          console.error(
            "Failed to remove uncommitted profile photo",
            callerId,
            rollbackError,
          );
        }
        throw savePathError;
      }

      if (
        typeof oldPath === "string" &&
        oldPath !== path &&
        isOwnedPhotoPath(callerId, oldPath)
      ) {
        const { error: cleanupError } = await admin.storage
          .from(BUCKET)
          .remove([oldPath]);
        if (cleanupError) {
          console.error(
            "Previous private profile photo cleanup failed",
            cleanupError,
          );
        }
      }

      return jsonResponse(200, { success: true, user_id: callerId });
    }

    if (action === "delete") {
      const { data: oldPath, error: clearPathError } = await userClient.rpc(
        "my_sadhna_clear_own_profile_photo_path_v2",
      );
      if (clearPathError) throw clearPathError;

      if (typeof oldPath === "string" && isOwnedPhotoPath(callerId, oldPath)) {
        const { error: removeError } = await admin.storage
          .from(BUCKET)
          .remove([oldPath]);
        if (removeError) {
          // The DB pointer is already cleared; a failed cleanup leaves only
          // an unreferenced private object for later safe cleanup.
          console.error("Private profile photo cleanup failed", removeError);
        }
      }
      return jsonResponse(200, { success: true, user_id: callerId });
    }

    if (action === "resolve") {
      const ids: string[] = Array.isArray(body.user_ids)
        ? [
          ...new Set(
            (body.user_ids as unknown[]).map((value) => String(value).trim()),
          ),
        ]
        : [];
      if (
        ids.length === 0 || ids.length > 100 ||
        ids.some((id) => !UUID_RE.test(id))
      ) {
        return jsonResponse(400, {
          error: "Supply between 1 and 100 valid profile IDs.",
        });
      }

      const context = String(body.context ?? "profile");
      if (context !== "profile" && context !== "leaderboard") {
        return jsonResponse(400, {
          error: "Unsupported photo access context.",
        });
      }

      // This RPC runs under the caller's JWT. The service-role client is used
      // only after the database has authorized each requested profile.
      const { data: refs, error: refsError } = await userClient.rpc(
        "my_sadhna_get_profile_photo_refs",
        { p_user_ids: ids, p_context: context },
      );
      if (refsError) throw refsError;

      const photos: Array<{ user_id: string; url: string }> = [];
      for (const row of (refs ?? []) as Array<Record<string, unknown>>) {
        const userId = String(row.user_id ?? "");
        if (!UUID_RE.test(userId) || !ids.includes(userId)) continue;

        const storagePath = row.avatar_storage_path == null
          ? ""
          : String(row.avatar_storage_path).trim();

        if (storagePath) {
          // Never accept a path supplied by the client or an arbitrary DB path.
          if (!isOwnedPhotoPath(userId, storagePath)) continue;
          const { data: signed, error: signError } = await admin.storage
            .from(BUCKET)
            .createSignedUrl(storagePath, SIGNED_URL_SECONDS);
          if (signError || !signed?.signedUrl) {
            console.error("Private photo signing failed", userId, signError);
            continue;
          }
          photos.push({ user_id: userId, url: signed.signedUrl });
          continue;
        }

        if (isSafeHttpsUrl(row.avatar_url)) {
          photos.push({ user_id: userId, url: row.avatar_url });
        }
      }

      return jsonResponse(200, { success: true, photos });
    }

    return jsonResponse(400, {
      error: "Unsupported action. Use resolve, upload or delete.",
    });
  } catch (error) {
    console.error("profile-photo-access failed", error);
    return jsonResponse(400, {
      error: error instanceof Error
        ? error.message
        : "Unexpected profile photo error.",
    });
  }
});
