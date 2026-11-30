import { createClient } from "npm:@supabase/supabase-js@2.119.2";

const allowedOrigins = new Set([
  "https://pinoyproto3d.stream",
  "https://www.pinoyproto3d.stream",
]);
function isAllowedOrigin(origin: string | null): origin is string {
  if (!origin) return false;
  if (allowedOrigins.has(origin)) return true;

  try {
    const url = new URL(origin);
    return (
      (url.protocol === "http:" || url.protocol === "https:") &&
      (url.hostname === "localhost" || url.hostname === "127.0.0.1") &&
      url.origin === origin
    );
  } catch {
    return false;
  }
}
const bucket = "customer-inquiry-files";
const maxBodyLength = 12_000;
const maxFileBytes = 100 * 1024 * 1024;
const maxReferenceImageBytes = 10 * 1024 * 1024;
const referenceImageExtensions = new Set(["png", "jpg", "jpeg", "webp"]);
const supportedExtensions = new Set(["stl", "obj", "step", "stp", "3mf", "zip", ...referenceImageExtensions]);

const responseHeaders = (origin: string | null) => ({
  ...(isAllowedOrigin(origin) ? { "Access-Control-Allow-Origin": origin } : {}),
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers": "content-type, apikey",
  "Content-Type": "application/json; charset=utf-8",
  "Vary": "Origin",
});
const reply = (origin: string | null, status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), { status, headers: responseHeaders(origin) });

function configuredKey(value: string | undefined, fallback: string | undefined) {
  if (!value) return fallback || null;
  try {
    const parsed: unknown = JSON.parse(value);
    if (parsed && typeof parsed === "object" && "default" in parsed) {
      const key = (parsed as { default?: unknown }).default;
      return typeof key === "string" && key ? key : null;
    }
  } catch (error) {
    console.error("Could not read configured Supabase publishable keys.", error);
  }
  return null;
}

function readText(value: unknown, maximum: number) {
  if (typeof value !== "string") return null;
  const text = value.trim();
  return text.length > 0 && text.length <= maximum ? text : null;
}

async function verifyTurnstile(token: string, secret: string, origin: string) {
  const response = await fetch("https://challenges.cloudflare.com/turnstile/v0/siteverify", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ secret, response: token, idempotency_key: crypto.randomUUID() }),
  });
  if (!response.ok) return false;
  const result: unknown = await response.json();
  return Boolean(result && typeof result === "object" && !Array.isArray(result) &&
    (result as { success?: unknown }).success === true &&
    (result as { action?: unknown }).action === "customer_inquiry" &&
    (result as { hostname?: unknown }).hostname === new URL(origin).hostname);
}

Deno.serve(async (request: Request) => {
  const origin = request.headers.get("origin");
  if (request.method === "OPTIONS") {
    return isAllowedOrigin(origin)
      ? new Response(null, { status: 204, headers: responseHeaders(origin) })
      : reply(origin, 403, { error: "This website is not allowed to upload inquiry files." });
  }
  if (request.method !== "POST") return reply(origin, 405, { error: "Use POST to prepare file uploads." });
  if (!isAllowedOrigin(origin)) return reply(origin, 403, { error: "This website is not allowed to upload inquiry files." });
  if (request.headers.get("content-type")?.split(";")[0].trim() !== "application/json") {
    return reply(origin, 415, { error: "Send upload details as JSON." });
  }
  if (Number(request.headers.get("content-length") || 0) > maxBodyLength) {
    return reply(origin, 413, { error: "The upload request is too large." });
  }

  const publishableKey = configuredKey(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS"), Deno.env.get("SUPABASE_ANON_KEY"));
  if (!publishableKey || request.headers.get("apikey") !== publishableKey) {
    return reply(origin, 401, { error: "The inquiry upload endpoint is unavailable to this client." });
  }

  let body: Record<string, unknown>;
  try {
    const raw = await request.text();
    if (raw.length > maxBodyLength) return reply(origin, 413, { error: "The upload request is too large." });
    const parsed: unknown = JSON.parse(raw);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return reply(origin, 400, { error: "Upload details are invalid." });
    body = parsed as Record<string, unknown>;
  } catch {
    return reply(origin, 400, { error: "Upload details could not be read." });
  }

  const token = readText(body.turnstileToken, 2048);
  const files = body.files;
  if (!token || !Array.isArray(files) || files.length < 1 || files.length > 5) {
    return reply(origin, 400, { error: "Select up to 5 supported files and complete spam protection." });
  }

  const checkedFiles: Array<{ name: string; size: number; extension: string }> = [];
  let referenceImageCount = 0;
  for (const item of files) {
    if (!item || typeof item !== "object" || Array.isArray(item)) return reply(origin, 400, { error: "A selected file is invalid." });
    const name = readText((item as { name?: unknown }).name, 180);
    const size = (item as { size?: unknown }).size;
    const extension = name?.split(".").pop()?.toLowerCase() || "";
    const isReferenceImage = referenceImageExtensions.has(extension);
    if (isReferenceImage) referenceImageCount += 1;
    const maxSize = isReferenceImage ? maxReferenceImageBytes : maxFileBytes;
    if (!name || !supportedExtensions.has(extension) || typeof size !== "number" || !Number.isSafeInteger(size) || size < 1 || size > maxSize) {
      return reply(origin, 400, { error: "Use STL, OBJ, STEP, 3MF, or ZIP files up to 100 MB, and at most one PNG, JPG, or WebP reference image up to 10 MB." });
    }
    if (referenceImageCount > 1) return reply(origin, 400, { error: "Attach no more than one reference image." });
    checkedFiles.push({ name, size, extension });
  }

  const turnstileSecret = Deno.env.get("TURNSTILE_SECRET_KEY");
  if (!turnstileSecret) return reply(origin, 503, { error: "Online inquiry uploads are not configured yet." });
  try {
    if (!await verifyTurnstile(token, turnstileSecret, origin)) {
      return reply(origin, 400, { error: "Spam protection check failed. Please try again." });
    }
  } catch (error) {
    console.error("Inquiry upload Turnstile verification failed.", error);
    return reply(origin, 502, { error: "Spam protection could not be verified. Please try again." });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const secretKey = configuredKey(Deno.env.get("SUPABASE_SECRET_KEYS"), Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"));
  if (!supabaseUrl || !secretKey) return reply(origin, 503, { error: "Inquiry uploads are temporarily unavailable." });
  const forwardedIp = request.headers.get("x-forwarded-for")?.split(",")[0]?.trim() || "unknown";
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(forwardedIp));
  const ipHash = Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("");
  const supabase = createClient(supabaseUrl, secretKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: allowed, error: rateError } = await supabase.rpc("consume_customer_inquiry_upload_rate_limit", { p_ip_hash: ipHash });
  if (rateError || !allowed) {
    if (rateError) console.error("Inquiry file upload rate check failed:", rateError.message);
    return reply(origin, rateError ? 503 : 429, { error: rateError ? "Inquiry uploads are temporarily unavailable." : "Too many upload batches from this connection. Please try again in an hour." });
  }

  const batchId = crypto.randomUUID();
  const uploads = [];
  for (const file of checkedFiles) {
    const safeName = `${crypto.randomUUID()}.${file.extension}`;
    const path = `${batchId}/${safeName}`;
    const { data, error } = await supabase.storage.from(bucket).createSignedUploadUrl(path, { upsert: false });
    if (error || !data?.signedUrl || !data.token) {
      console.error("Could not prepare a private inquiry file upload:", error?.message);
      return reply(origin, 503, { error: "Could not prepare file uploads. Please try again." });
    }
    uploads.push({ path, signedUrl: data.signedUrl, token: data.token, name: file.name, size: file.size });
  }
  return reply(origin, 200, { batchId, files: uploads });
});
