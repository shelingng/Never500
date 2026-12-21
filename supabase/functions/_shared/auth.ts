import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";

export const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

export function json(status: number, body: Record<string, unknown>, withCors = true): Response {
  const headers = new Headers({ "Content-Type": "application/json" });
  if (withCors) {
    for (const [key, value] of Object.entries(corsHeaders)) headers.set(key, value);
  }
  return new Response(JSON.stringify(body), { status, headers });
}

export function serviceClient(): SupabaseClient {
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) throw new Error("Supabase service role is not configured.");
  return createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
}

export async function requireUser(req: Request): Promise<{ id: string; email: string | null } | Response> {
  const header = req.headers.get("Authorization");
  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  if (!header || !url || !anon) return json(401, { error: "Sign in to pay." });
  const client = createClient(url, anon, {
    global: { headers: { Authorization: header } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return json(401, { error: "Sign in to pay." });
  return { id: data.user.id, email: data.user.email ?? null };
}

// The database decides who is an admin, using the caller's own token.
export async function requireAdmin(req: Request): Promise<{ id: string } | Response> {
  const user = await requireUser(req);
  if (user instanceof Response) return user;
  const client = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: req.headers.get("Authorization")! } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data, error } = await client.rpc("is_admin");
  if (error || data !== true) return json(403, { error: "Only an admin can send refunds." });
  return { id: user.id };
}
