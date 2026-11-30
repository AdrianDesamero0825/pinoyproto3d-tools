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

function readKeySet(value: string | undefined, fallback: string | undefined) {
  if (!value) return fallback || null;
  try {
    const parsed: unknown = JSON.parse(value);
    if (parsed && typeof parsed === "object" && "default" in parsed) {
      const key = (parsed as { default?: unknown }).default;
      return typeof key === "string" && key ? key : null;
    }
  } catch (error) {
    console.error("Could not read the configured Supabase key set.", error);
  }
  return null;
}

function responseHeaders(origin: string | null) {
  return {
    ...(isAllowedOrigin(origin) ? { "Access-Control-Allow-Origin": origin } : {}),
    "Access-Control-Allow-Methods": "GET, OPTIONS",
    "Access-Control-Allow-Headers": "content-type, apikey",
    "Cache-Control": "no-store",
    "Content-Type": "application/json; charset=utf-8",
    "Vary": "Origin",
  };
}

function reply(origin: string | null, status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), { status, headers: responseHeaders(origin) });
}

Deno.serve(async (request: Request) => {
  const origin = request.headers.get("origin");
  if (request.method === "OPTIONS") {
    return isAllowedOrigin(origin)
      ? new Response(null, { status: 204, headers: responseHeaders(origin) })
      : reply(origin, 403, { error: "This website is not allowed to read filament availability." });
  }
  if (request.method !== "GET") return reply(origin, 405, { error: "Use GET to read filament availability." });
  if (!isAllowedOrigin(origin)) {
    return reply(origin, 403, { error: "This website is not allowed to read filament availability." });
  }

  const publishableKey = readKeySet(
    Deno.env.get("SUPABASE_PUBLISHABLE_KEYS"),
    Deno.env.get("SUPABASE_ANON_KEY"),
  );
  if (!publishableKey || request.headers.get("apikey") !== publishableKey) {
    return reply(origin, 401, { error: "Filament availability is unavailable to this client." });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const secretKey = readKeySet(
    Deno.env.get("SUPABASE_SECRET_KEYS"),
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),
  );
  if (!supabaseUrl || !secretKey) {
    console.error("Filament availability is missing server-side Supabase configuration.");
    return reply(origin, 503, { error: "Filament availability is temporarily unavailable." });
  }

  const supabase = createClient(supabaseUrl, secretKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data, error } = await supabase
    .from("filament_inventory")
    .select("color_name, color_hex")
    .gt("spools_available", 0)
    .order("color_name", { ascending: true });

  if (error || !data) {
    console.error("Could not read available filament colors:", error?.message || "No data returned.");
    return reply(origin, 503, { error: "Filament availability is temporarily unavailable." });
  }

  return reply(origin, 200, {
    colors: data.map((item) => ({ name: item.color_name, hex: item.color_hex })),
  });
});
