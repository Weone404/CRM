// Meta Ads > Automate (migration 110): pure helpers for the ads-sync job meta_actions (quick actions, rule actions, split tests).
import { minor } from "./meta_build.ts";
import { metaMinorToUnits } from "./ads_core.ts";

export interface Live { status: string | null; effective_status: string | null; daily_budget: number | null; lifetime_budget: number | null; name: string | null }
export const FIELDS: Record<string, string> = {
  campaign: "name,status,effective_status,daily_budget,lifetime_budget",
  adset: "name,status,effective_status,daily_budget,lifetime_budget",
  ad: "name,status,effective_status",
};
export function live(b: any, currency: string | null): Live {
  return { status: b?.status ?? null, effective_status: b?.effective_status ?? null, name: b?.name ?? null,
    daily_budget: metaMinorToUnits(b?.daily_budget, currency), lifetime_budget: metaMinorToUnits(b?.lifetime_budget, currency) };
}

// What to send to Meta for one action, given the object as it is now. "skip" = already in the wanted state.
export function plan(kind: string, level: string, params: any, now: Live, currency: string | null, lo: number, hi: number):
  { send?: Record<string, string>; path?: "object" | "copies"; skip?: string; error?: string; daily?: number; limits?: { adset_id: string; send: Record<string, string> }[] } {
  if (now.status === "DELETED" || now.status === "ARCHIVED") return { error: `The ${level} is ${String(now.status).toLowerCase()} in Meta` };
  if (kind === "pause") return now.status === "PAUSED" ? { skip: "Already paused" } : { path: "object", send: { status: "PAUSED" } };
  if (kind === "activate") return now.status === "ACTIVE" ? { skip: "Already on" } : { path: "object", send: { status: "ACTIVE" } };
  if (kind === "duplicate") {
    const send: Record<string, string> = { status_option: "PAUSED", rename_strategy: "ONLY_TOP_LEVEL_RENAME", rename_suffix: " - copy (CRM)" };
    if (level !== "ad") send.deep_copy = "true";
    return { path: "copies", send };
  }
  if (kind === "budget") {
    if (level === "ad") return { error: "Ads have no budget of their own" };
    if (now.daily_budget === null) return { error: now.lifetime_budget !== null ? "This object has a lifetime budget, not a daily one" : `This ${level === "adset" ? "ad set" : level} has no daily budget of its own (the ${level === "adset" ? "campaign" : "ad sets"} hold it)` };
    const target = params?.daily !== undefined && params?.daily !== null ? Number(params.daily) : Math.round(now.daily_budget * (1 + Number(params?.pct) / 100));
    if (!Number.isFinite(target)) return { error: "No new budget given" };
    const daily = Math.min(hi, Math.max(lo, Math.round(target)));
    if (daily === Math.round(now.daily_budget)) return { skip: `Budget already ₹${daily}` };
    return { path: "object", send: { daily_budget: String(minor(daily, currency)) }, daily };
  }
  if (kind === "campaign_budget") {   // migration 158: one campaign budget (Advantage campaign budget) plus ad-set spend limits
    if (level !== "campaign") return { error: "Only a campaign can hold a campaign budget" };
    const daily = Math.round(Number(params?.daily));
    if (!Number.isFinite(daily) || daily < lo || daily > hi) return { error: `Campaign budget must be between ₹${lo} and ₹${hi}` };
    const limits: { adset_id: string; send: Record<string, string> }[] = [];
    for (const l of Array.isArray(params?.limits) ? params.limits : []) {
      const r = limitSend(l, daily, currency);
      if ("error" in r) return { error: r.error };
      limits.push(r);
    }
    const same = now.daily_budget !== null && Math.round(now.daily_budget) === daily;
    if (same && !limits.length) return { skip: `Campaign budget already ₹${daily}` };
    return { path: "object", send: same ? {} : { daily_budget: String(minor(daily, currency)), bid_strategy: "LOWEST_COST_WITHOUT_CAP" }, daily, limits };
  }
  return { error: `Unknown action ${kind}` };
}

// One ad set's daily spend limits under a campaign budget: max -> daily_spend_cap, min -> daily_min_spend_target (minor units,
// like budgets). 0 removes a limit. Each must be within the campaign budget and min may not exceed max.
export function limitSend(l: any, daily: number, currency: string | null): { adset_id: string; send: Record<string, string> } | { error: string } {
  const id = String(l?.adset_id ?? "");
  if (!/^[0-9]{3,25}$/.test(id)) return { error: "Unknown ad set in the spend limits" };
  const mx = l?.max === undefined || l?.max === null ? null : Number(l.max);
  const mn = l?.min === undefined || l?.min === null ? null : Number(l.min);
  if (mx === null && mn === null) return { error: "Give a minimum or a maximum for each ad set" };
  for (const v of [mx, mn]) if (v !== null && (!Number.isFinite(v) || v < 0 || v > daily)) return { error: `Spend limits must be between ₹0 and the campaign budget ₹${daily}` };
  if (mx !== null && mn !== null && mx > 0 && mn > mx) return { error: "An ad set's minimum is above its maximum" };
  const send: Record<string, string> = {};
  if (mx !== null) send.daily_spend_cap = mx > 0 ? String(minor(mx, currency)) : "0";
  if (mn !== null) send.daily_min_spend_target = mn > 0 ? String(minor(mn, currency)) : "0";
  return { adset_id: id, send };
}

// Did Meta keep the limits we sent? (Meta reads back 0 or nothing for a removed limit.)
export const limitsKept = (sent: Record<string, string>, back: any): boolean =>
  Object.entries(sent).every(([k, v]) => String(Number(back?.[k] ?? 0)) === String(Number(v)));

// The lowest daily budget an action may set: the Budget split card's own minimum (migration 129) for its requests,
// the normal minimum (meta_action_min_daily) for everything else.
export const actionFloor = (params: any, lo: number, splitLo?: number | null): number =>
  params?.split === true && splitLo !== null && splitLo !== undefined && Number.isFinite(Number(splitLo)) ? Number(splitLo) : lo;

// Did Meta end up where we asked?
export function verified(kind: string, after: Live, daily?: number): boolean {
  if (kind === "pause") return after.status === "PAUSED";
  if (kind === "activate") return after.status === "ACTIVE";
  if (kind === "budget" || kind === "campaign_budget") return after.daily_budget !== null && Math.abs(after.daily_budget - Number(daily)) < 1;
  return true;
}

// A Meta split test (ad study): equal shares, non-overlapping audiences, times in UNIX seconds (IST day boundaries).
export function studyParams(t: { name: string; hypothesis?: string | null; level: string; cells: { name: string; ids: string[] }[]; start_date: string; end_date: string }, nowSec: number) {
  const n = t.cells.length;
  const share = Math.floor(100 / n);
  const key = t.level === "campaign" ? "campaigns" : "adsets";
  const start = Math.max(nowSec + 600, Math.floor(Date.parse(`${t.start_date}T00:00:00+05:30`) / 1000));
  const end = Math.floor(Date.parse(`${t.end_date}T23:59:59+05:30`) / 1000);
  return {
    name: `${t.name} (CRM)`.slice(0, 100), description: String(t.hypothesis ?? "").slice(0, 300), type: "SPLIT_TEST",
    start_time: String(start), end_time: String(end),
    cells: JSON.stringify(t.cells.map((c) => ({ name: c.name, treatment_percentage: share, [key]: c.ids }))),
  };
}
