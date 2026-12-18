// CRM > Google > Websites > <site> > Business Profile: one-click "Sign in with Google" (migration 179).
//   POST {site?, label?} with the Admin's CRM sign-in  -> {url}: Google's sign-in page (scope business.manage, offline access)
//   GET  ?code&state from Google                         -> keeps the refresh token in Vault, then sends the person back to the CRM
// Deploy with --no-verify-jwt: Google's redirect carries no CRM sign-in. The POST checks the caller itself (api_gbp_oauth_start
// is Admin only), and the GET only accepts a one-time state made by that POST in the last 20 minutes.
// Google's redirect address to add to the OAuth client (Google Cloud > Clients > Authorized redirect URIs):
//   https://syytqcadmtgowckdnbqh.supabase.co/functions/v1/crm-gbp-oauth
// The refresh token never leaves this function and Vault.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { asUser, cors, json, HttpError, rpc } from "../_shared/ads_deno.ts";

// Exactly as registered in Google Cloud (We One Ads > Clients > Google Ads > Authorized redirect URIs).
const REDIRECT = "https://syytqcadmtgowckdnbqh.supabase.co/functions/v1/crm-gbp-oauth";
const SCOPE = "https://www.googleapis.com/auth/business.manage openid email";
const FALLBACK = "https://crm.weoneaviation.in";

function back(origin: string, site: string | null, params: Record<string, string>) {
  const q = new URLSearchParams({ ...(site ? { site } : {}), ...params }).toString();
  const where = site ? "website/gbp" : "gbp/manage";          // started from a website's tab, or from Profiles & logins
  return new Response(null, { status: 302, headers: { Location: `${origin}/#/${where}?${q}`, "Cache-Control": "no-store" } });
}
// The email of the Google user, from the id_token Google just returned over TLS to this function.
function emailOf(idToken: unknown): string | null {
  if (typeof idToken !== "string") return null;
  try {
    const p = idToken.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
    const o = JSON.parse(atob(p + "=".repeat((4 - (p.length % 4)) % 4)));
    return typeof o.email === "string" && o.email_verified !== false ? o.email.slice(0, 200) : null;
  } catch { return null; }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  const u = new URL(req.url);

  if (req.method === "GET") {
    const state = u.searchParams.get("state") ?? "";
    if (!/^[0-9a-f]{64}$/.test(state)) return new Response("This sign-in link is not valid. Start again from the CRM.", { status: 400 });
    const t = await rpc("svc_gbp_oauth_take", { p_state: state }).catch(() => null) as { site_id: string | null; origin: string } | null;
    if (!t) return back(FALLBACK, null, { gbp: "expired" });
    const gErr = u.searchParams.get("error");
    if (gErr) return back(t.origin, t.site_id, { gbp: gErr === "access_denied" ? "cancelled" : "google_error" });
    const code = u.searchParams.get("code") ?? "";
    try {
      const c = await rpc("svc_gbp_oauth_client") as { client_id: string | null; client_secret: string | null };
      if (!c?.client_id || !c?.client_secret) return back(t.origin, t.site_id, { gbp: "no_client" });
      const res = await fetch("https://oauth2.googleapis.com/token", {
        method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ grant_type: "authorization_code", code, client_id: c.client_id, client_secret: c.client_secret, redirect_uri: REDIRECT }).toString(),
      });
      const tok = await res.json().catch(() => ({}));
      if (!res.ok) { console.error("crm-gbp-oauth token", res.status, String(tok?.error ?? "")); return back(t.origin, t.site_id, { gbp: String(tok?.error ?? "google_error").slice(0, 40) }); }
      if (!tok.refresh_token) return back(t.origin, t.site_id, { gbp: "no_refresh_token" });
      await rpc("svc_gbp_oauth_save", { p_state: state, p_refresh_token: tok.refresh_token, p_email: emailOf(tok.id_token) });
      return back(t.origin, t.site_id, { gbp: "connected" });
    } catch (e) {
      console.error("crm-gbp-oauth save", String(e).slice(0, 300));
      return back(t.origin, t.site_id, { gbp: "save_failed" });
    }
  }

  if (req.method !== "POST") return json(req, 405, { detail: "GET or POST only" });
  try {
    // deno-lint-ignore no-explicit-any
    let body: any = {};
    try { body = await req.json(); } catch { /* empty */ }
    const site = typeof body?.site === "string" && /^[0-9a-f-]{36}$/i.test(body.site) ? body.site : null;
    const label = typeof body?.label === "string" ? body.label.slice(0, 60) : null;
    const origin = req.headers.get("Origin") ?? "";
    const s = await asUser(req, "api_gbp_oauth_start", { p_site: site, p_label: label, p_origin: origin }) as { state: string };
    const c = await rpc("svc_gbp_oauth_client") as { client_id: string | null };
    if (!c?.client_id) throw new HttpError(422, "Save the Google OAuth client under Connections & keys first");
    const url = "https://accounts.google.com/o/oauth2/v2/auth?" + new URLSearchParams({
      client_id: c.client_id, redirect_uri: REDIRECT, response_type: "code", scope: SCOPE,
      access_type: "offline", prompt: "consent select_account", include_granted_scopes: "true", state: s.state,
    }).toString();
    return json(req, 200, { url, redirect_uri: REDIRECT });
  } catch (e) {
    const status = e instanceof HttpError ? e.status : 500;
    if (status === 500) console.error("crm-gbp-oauth error", String(e).slice(0, 300));
    return json(req, status, { detail: status === 500 ? "Something went wrong" : (e as Error).message });
  }
});
