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
const services = new Set([
  "3D Modelling (CAD only)",
  "3D Print (3D print only)",
  "3D Modelling & Print (Both)",
]);
const maxBodyLength = 12_000;
const maxModelFileBytes = 100 * 1024 * 1024;
const maxReferenceImageBytes = 10 * 1024 * 1024;
const inquiryFilePathPattern = /^([0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12})\/([0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12})\.(stl|obj|step|stp|3mf|zip|png|jpg|jpeg|webp)$/i;
const intendedUses = new Set([
  "Functional part or component",
  "Replacement part",
  "Prototype or product testing",
  "Cosplay, miniature, or decoration",
  "Educational or demonstration model",
  "Business or product use",
  "Other",
]);
const supportedModelExtensions = new Set(["stl", "obj", "step", "stp", "3mf", "zip"]);
const supportedReferenceImageExtensions = new Set(["png", "jpg", "jpeg", "webp"]);

class RequestBodyTooLargeError extends Error {}

const responseHeaders = (origin: string | null) => ({
  ...(isAllowedOrigin(origin) ? { "Access-Control-Allow-Origin": origin } : {}),
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers": "content-type, apikey",
  "Content-Type": "application/json; charset=utf-8",
  "Vary": "Origin",
});

const reply = (origin: string | null, status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), { status, headers: responseHeaders(origin) });

function readText(value: unknown, minLength: number, maxLength: number) {
  if (typeof value !== "string") return null;
  const text = value.trim();
  return text.length >= minLength && text.length <= maxLength ? text : null;
}

function readColorNames(value: unknown): string[] | null {
  if (value === undefined) return [];
  if (!Array.isArray(value) || value.length > 100) return null;
  const colors: string[] = [];
  const normalizedColors = new Set<string>();
  for (const item of value) {
    const color = readText(item, 1, 80);
    if (!color || normalizedColors.has(color.toLowerCase())) return null;
    colors.push(color);
    normalizedColors.add(color.toLowerCase());
  }
  return colors;
}

function readReferenceUrl(value: unknown): { valid: boolean; value: string | null } {
  if (value === undefined || value === null || value === "") return { valid: true, value: null };
  if (typeof value !== "string") return { valid: false, value: null };
  const text = value.trim();
  if (!text) return { valid: true, value: null };
  if (text.length > 500) return { valid: false, value: null };
  try {
    const url = new URL(text);
    if (url.protocol !== "https:" && url.protocol !== "http:") {
      return { valid: false, value: null };
    }
    return { valid: true, value: url.toString() };
  } catch {
    return { valid: false, value: null };
  }
}

function readDefaultKey(value: string | undefined, fallback: string | undefined) {
  if (value) {
    try {
      const parsed: unknown = JSON.parse(value);
      if (parsed && typeof parsed === "object" && "default" in parsed) {
        const key = (parsed as { default?: unknown }).default;
        if (typeof key === "string" && key) return key;
      }
      throw new Error("The configured key set has no default key.");
    } catch (error) {
      console.error("Could not read the configured Supabase key set.", error);
      return null;
    }
  }
  return fallback || null;
}

async function readRequestBody(request: Request) {
  const reader = request.body?.getReader();
  if (!reader) return "";
  const chunks: Uint8Array[] = [];
  let length = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    length += value.byteLength;
    if (length > maxBodyLength) {
      await reader.cancel();
      throw new RequestBodyTooLargeError();
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(length);
  let offset = 0;
  chunks.forEach((chunk) => {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  });
  return new TextDecoder().decode(bytes);
}

Deno.serve(async (request: Request) => {
  const origin = request.headers.get("origin");
  const allowedOrigin = isAllowedOrigin(origin);

  if (request.method === "OPTIONS") {
    return allowedOrigin
      ? new Response(null, { status: 204, headers: responseHeaders(origin) })
      : reply(origin, 403, { error: "This website is not allowed to submit inquiries." });
  }
  if (request.method !== "POST") {
    return reply(origin, 405, { error: "Use POST to send an inquiry." });
  }
  if (!allowedOrigin) {
    return reply(origin, 403, { error: "This website is not allowed to submit inquiries." });
  }

  const publishableKey = readDefaultKey(
    Deno.env.get("SUPABASE_PUBLISHABLE_KEYS"),
    Deno.env.get("SUPABASE_ANON_KEY"),
  );
  if (!publishableKey || request.headers.get("apikey") !== publishableKey) {
    return reply(origin, 401, { error: "This inquiry endpoint is unavailable to this client." });
  }
  if (request.headers.get("content-type")?.split(";")[0].trim() !== "application/json") {
    return reply(origin, 415, { error: "Send the inquiry as JSON." });
  }
  if (Number(request.headers.get("content-length") || 0) > maxBodyLength) {
    return reply(origin, 413, { error: "The inquiry is too large." });
  }

  let rawBody: string;
  try {
    rawBody = await readRequestBody(request);
  } catch (error) {
    if (error instanceof RequestBodyTooLargeError) {
      return reply(origin, 413, { error: "The inquiry is too large." });
    }
    console.error("Could not read customer inquiry request.", error);
    return reply(origin, 400, { error: "The inquiry details could not be read." });
  }

  let payload: Record<string, unknown>;
  try {
    const parsed: unknown = JSON.parse(rawBody);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return reply(origin, 400, { error: "The inquiry details are invalid." });
    }
    payload = parsed as Record<string, unknown>;
  } catch {
    return reply(origin, 400, { error: "The inquiry details could not be read." });
  }

  if (
    payload.website !== undefined &&
    (typeof payload.website !== "string" || payload.website.trim())
  ) {
    return reply(origin, 400, { error: "The inquiry could not be accepted." });
  }

  const customerName = readText(payload.customerName, 1, 120);
  const contact = readText(payload.contact, 3, 160);
  const service = readText(payload.service, 1, 80);
  const projectName = readText(payload.projectName, 1, 120);
  const details = readText(payload.details, 1, 10000);
  const intendedUse = payload.intendedUse === undefined || payload.intendedUse === "" ? null : readText(payload.intendedUse, 1, 100);
  const quantity = payload.quantity === undefined || payload.quantity === "" ? null : Number(payload.quantity);
  const uploadedFiles = payload.uploadedFiles === undefined ? [] : payload.uploadedFiles;
  const turnstileToken = readText(payload.turnstileToken, 1, 2048);
  const reference = readReferenceUrl(payload.referenceUrl);
  const colors = readColorNames(payload.colors);
  const consent = payload.consent === true || payload.consent === "on";

  if (
    !customerName || !contact || !service || !services.has(service) ||
    !projectName || !details || !reference.valid || !consent || !turnstileToken ||
    (intendedUse !== null && !intendedUses.has(intendedUse)) ||
    !colors ||
    (quantity !== null && (!Number.isSafeInteger(quantity) || quantity < 1 || quantity > 10000)) ||
    !Array.isArray(uploadedFiles) || uploadedFiles.length > 5
  ) {
    return reply(origin, 400, { error: "Check the required fields and spam-protection check." });
  }

  const digitsInContact = contact.replace(/\D/g, "").length;
  const isEmail = /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(contact);
  if (!isEmail && digitsInContact < 7) {
    return reply(origin, 400, { error: "Enter a valid email address or phone number so we can reply." });
  }

  const isPrintService = service === "3D Print (3D print only)" || service === "3D Modelling & Print (Both)";
  const isModelService = service === "3D Modelling (CAD only)" || service === "3D Modelling & Print (Both)";
  if (colors.length > 0 && !isPrintService) {
    return reply(origin, 400, { error: "Preferred filament colors are only available for 3D print inquiries." });
  }
  if (isPrintService && (!intendedUse || !intendedUses.has(intendedUse))) {
    return reply(origin, 400, { error: "Choose an intended use for the 3D print." });
  }
  const checkedUploads: Array<{ path: string; name: string; size: number; batchId: string; objectName: string; kind: "model" | "reference-image" }> = [];
  let referenceImageCount = 0;
  for (const item of uploadedFiles) {
    if (!item || typeof item !== "object" || Array.isArray(item)) return reply(origin, 400, { error: "One of the uploaded files is invalid." });
    const path = readText((item as { path?: unknown }).path, 1, 120);
    const name = readText((item as { name?: unknown }).name, 1, 180);
    const size = (item as { size?: unknown }).size;
    const extension = name?.split(".").pop()?.toLowerCase() || "";
    const isReferenceImage = supportedReferenceImageExtensions.has(extension);
    const match = path ? inquiryFilePathPattern.exec(path) : null;
    const maxSize = isReferenceImage ? maxReferenceImageBytes : maxModelFileBytes;
    if (!path || !match || match[3].toLowerCase() !== extension || !name || (!supportedModelExtensions.has(extension) && !isReferenceImage)) {
      return reply(origin, 400, { error: "One of the uploaded files has an unsupported type." });
    }
    if (typeof size !== "number" || !Number.isSafeInteger(size) || size < 1 || size > maxSize) {
      return reply(origin, 400, { error: isReferenceImage ? "A reference image exceeds 10 MB." : "A 3D file exceeds 100 MB." });
    }
    if (isReferenceImage) {
      referenceImageCount += 1;
      if (!isModelService || referenceImageCount > 1) {
        return reply(origin, 400, { error: "Add at most one reference image to a modelling inquiry." });
      }
    } else if (!isPrintService) {
      return reply(origin, 400, { error: "3D model files can only be attached to a 3D print inquiry." });
    }
    checkedUploads.push({
      path,
      name,
      size,
      batchId: match[1],
      objectName: match[2] + "." + match[3],
      kind: isReferenceImage ? "reference-image" : "model",
    });
  }
  if (new Set(checkedUploads.map((file) => file.path)).size !== checkedUploads.length) {
    return reply(origin, 400, { error: "The same file was attached more than once." });
  }
  if (service === "3D Print (3D print only)" && !reference.value && checkedUploads.length === 0) {
    return reply(origin, 400, { error: "Upload a 3D file or provide a Google Drive link for 3D Print." });
  }

  const turnstileSecret = Deno.env.get("TURNSTILE_SECRET_KEY");
  if (!turnstileSecret) {
    console.error("TURNSTILE_SECRET_KEY is not configured.");
    return reply(origin, 503, { error: "Online inquiry submissions are not configured yet." });
  }

  type TurnstileVerification = {
    success?: boolean;
    hostname?: string;
    action?: string;
    "error-codes"?: string[];
  };
  let verification: TurnstileVerification;
  try {
    const verifyResponse = await fetch("https://challenges.cloudflare.com/turnstile/v0/siteverify", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        secret: turnstileSecret,
        response: turnstileToken,
        idempotency_key: crypto.randomUUID(),
      }),
    });
    if (!verifyResponse.ok) {
      console.error("Turnstile verification returned HTTP", verifyResponse.status);
      return reply(origin, 502, { error: "Spam protection could not be verified. Please try again." });
    }
    const parsed: unknown = await verifyResponse.json();
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      console.error("Turnstile verification returned an invalid response.");
      return reply(origin, 502, { error: "Spam protection could not be verified. Please try again." });
    }
    verification = parsed as TurnstileVerification;
  } catch (error) {
    console.error("Turnstile verification request failed.", error);
    return reply(origin, 502, { error: "Spam protection could not be verified. Please try again." });
  }

  if (
    verification.success !== true ||
    verification.action !== "customer_inquiry" ||
    verification.hostname !== new URL(origin!).hostname
  ) {
    console.warn("Turnstile rejected a customer inquiry.", verification["error-codes"] || []);
    return reply(origin, 400, { error: "Spam protection check failed. Please try again." });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const secretKey = readDefaultKey(
    Deno.env.get("SUPABASE_SECRET_KEYS"),
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),
  );
  if (!supabaseUrl || !secretKey) {
    console.error("Inquiry function is missing server-side Supabase configuration.");
    return reply(origin, 503, { error: "Inquiry submissions are temporarily unavailable. Please try again later." });
  }

  const forwardedIp = request.headers.get("x-forwarded-for")?.split(",")[0]?.trim() || "unknown";
  const ipDigest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(forwardedIp));
  const ipHash = Array.from(new Uint8Array(ipDigest), (byte) => byte.toString(16).padStart(2, "0")).join("");
  const supabase = createClient(supabaseUrl, secretKey, { auth: { persistSession: false, autoRefreshToken: false } });

  if (colors.length > 0) {
    const { data: availableColors, error: inventoryError } = await supabase
      .from("filament_inventory")
      .select("color_name")
      .in("color_name", colors)
      .gt("spools_available", 0);
    if (inventoryError) {
      console.error("Could not verify requested filament colors:", inventoryError.message);
      return reply(origin, 503, { error: "Filament availability could not be verified. Please try again later." });
    }
    if (!availableColors) {
      console.error("Filament availability query returned no data during inquiry validation.");
      return reply(origin, 503, { error: "Filament availability could not be verified. Please try again later." });
    }
    const availableNames = new Set(availableColors.map((item) => item.color_name.toLocaleLowerCase()));
    if (colors.some((color) => !availableNames.has(color.toLocaleLowerCase()))) {
      return reply(origin, 400, { error: "One or more selected colors are no longer in stock. Refresh the page and choose again." });
    }
  }

  const { data: allowed, error: rateError } = await supabase.rpc(
    "consume_customer_inquiry_rate_limit",
    { p_ip_hash: ipHash },
  );
  if (rateError) {
    console.error("Inquiry rate check failed:", rateError.message);
    return reply(origin, 503, { error: "Inquiry submissions are temporarily unavailable. Please try again later." });
  }
  if (!allowed) {
    return reply(origin, 429, { error: "Too many inquiries were sent from this connection. Please try again in an hour." });
  }

  const uploadedFileRows: Array<{ path: string; name: string; size: number }> = [];
  for (const batchId of new Set(checkedUploads.map((file) => file.batchId))) {
    const { data: objects, error: listError } = await supabase.storage.from("customer-inquiry-files").list(batchId, { limit: 5 });
    if (listError || !objects) {
      console.error("Could not verify uploaded inquiry files:", listError?.message);
      return reply(origin, 503, { error: "Uploaded files could not be verified. Please try again." });
    }
    for (const file of checkedUploads.filter((item) => item.batchId === batchId)) {
      const object = objects.find((item) => item.name === file.objectName);
      if (!object || Number(object.metadata?.size) !== file.size) {
        return reply(origin, 400, { error: "An uploaded file is missing or incomplete. Upload it again before sending." });
      }
      const maxSize = file.kind === "reference-image" ? maxReferenceImageBytes : maxModelFileBytes;
      if (Number(object.metadata?.size) > maxSize) {
        return reply(origin, 400, { error: file.kind === "reference-image" ? "The reference image exceeds 10 MB." : "A 3D file exceeds 100 MB." });
      }
      uploadedFileRows.push({ path: file.path, name: file.name, size: file.size });
    }
  }

  const { data, error } = await supabase
    .from("customer_inquiries")
    .insert({
      customer_name: customerName,
      contact,
      service,
      project_name: projectName,
      details,
      reference_url: reference.value,
      uploaded_files: uploadedFileRows,
    })
    .select("id")
    .single();

  if (error || !data) {
    console.error("Could not save customer inquiry:", error?.message);
    return reply(origin, 500, { error: "We couldn't save your inquiry. Please try again." });
  }

  return reply(origin, 201, { receipt: data.id });
});
