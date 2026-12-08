// amazon-execute: runs ONE approved change right after someone approves it in the Change Queue.
// POST {id} with the signed-in user's token. The user must have access to the Amazon section.
// The change must already be approved (api_amz_approve): this function cannot approve anything,
// and svc_amz_claim lets exactly one caller run it. If the browser closes first, the 5-minute cron runs it.
// POST {id, check: true}: asks Amazon whether a WAITING change would be accepted (validation only, nothing is sent).
// POST {check_all: true} (cron token or Admin): the same for waiting changes not checked yet, a few per call.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { execute, precheck } from "../_shared/amazon_exec.ts";
import { asUser, cors, cronOk, json, HttpError, loadApi, rpc, scrub } from "../_shared/amazon_deno.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  if (req.method !== "POST") return json(req, 405, { detail: "Use POST" });
  let secrets: Record<string, string> = {};
  try {
    const cron = await cronOk(req);
    const body = await req.json().catch(() => ({}));
    if (cron && !body.check_all) throw new HttpError(400, "The cron token can only check waiting changes");
    const access = cron ? { can_view: true, is_admin: true } : await asUser(req, "api_amz_access");
    if (!access?.can_view) throw new HttpError(403, "You do not have access to the Amazon section");
    if (body.check_all) {
      const ids: string[] = await rpc("svc_amz_precheck_list", { p_limit: Math.min(Number(body.limit) || 25, 40), p_force: body.force === true && !!access.is_admin });
      const loadedAll = await loadApi();
      secrets = loadedAll.secrets;
      const t0 = Date.now(); const out: Record<string, number> = {};
      for (const cid of ids) {
        if (Date.now() - t0 > 110_000) break;
        const r = await precheck(rpc, loadedAll.api, secrets, cid);
        const k = r?.state ?? "gone"; out[k] = (out[k] || 0) + 1;
      }
      return json(req, 200, { checked: Object.values(out).reduce((a, b) => a + b, 0), waiting: ids.length, ...out });
    }
    const { id } = body;
    if (!/^[0-9a-f-]{36}$/.test(String(id ?? ""))) throw new HttpError(400, "Missing change id");
    const loaded = await loadApi();
    secrets = loaded.secrets;
    if (body.check === true) return json(req, 200, (await precheck(rpc, loaded.api, secrets, id)) ?? { state: "gone", message: "This change is no longer waiting." });
    const result = await execute(rpc, loaded.api, secrets, id, { settleMs: 4000 });
    return json(req, 200, result);
  } catch (e) {
    const status = e instanceof HttpError ? e.status : 500;
    const msg = scrub(e instanceof Error ? e.message : String(e), secrets);
    console.error("amazon-execute", msg);
    return json(req, status, { detail: e instanceof HttpError ? e.message : `Could not run the change: ${msg.slice(0, 200)}` });
  }
});
