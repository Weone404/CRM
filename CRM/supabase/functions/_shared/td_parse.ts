// TenderDetail HTML parsing for the tenderdetail-sync Edge Function (migration 161). Plain string/regex parsing on purpose:
// a list page is ~800 KB and Edge Functions get 2 s of CPU, so no DOM library. Pure functions, no Deno APIs, so the same
// file runs under Node for tests (supabase/tests/tenders/parse.test.mjs).
//
// Page shapes (checked on 9 Dec 2026 while signed in):
//   Dashboard      <tr><td>Query name</td><td ...>07-01-2027</td> ... href="/registeruser/indiatenders/{id}/1" ...
//   Live list      /registeruser/indiatenders/{id}/2/{page}: "Showing 1 of N Pages from X tenders", 50 per page. Each tender
//                  is drawn twice (desktop row + mobile card); only the desktop row `<div class="row d-none d-md-flex">`
//                  is read. data-rownumber is the position in the whole list (page 2 starts at 51).
//   Notice         POST /RegisterUser/IndianTenderNotice: label/value table rows (<td class="font-weight-bold">Label</td><td>..)
//                  The row number is resolved against the page this session fetched last, so a notice must be asked for
//                  right after its own list page. The TDR in the answer is always checked.

export type TdQuery = { id: number; name: string; renewal: string | null };
export type TdRow = {
  tdr: number; rownumber: number; authority: string | null; city: string | null; state: string | null; title: string; corrigendum: boolean;
  tender_no: string | null; value_text: string | null; value_inr: number | null; closing_date: string | null;
};
export type TdPage = { rows: TdRow[]; pages: number; total: number };
export type TdDoc = { name: string; description: string | null; path: string | null };
export type TdNotice = {
  tdr: number; authority: string | null; tender_no: string | null; brief: string | null; city: string | null; state: string | null;
  doc_fee: string | null; emd: string | null; value_text: string | null; value_inr: number | null; tender_type: string | null;
  bidding_type: string | null; category: string | null; competition_type: string | null; exemption: string | null;
  publish_date: string | null; closing_date: string | null; source_url: string | null; documents: TdDoc[];
};

const ENT: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", "#39": "'" };
export function text(html: string | null | undefined): string {
  if (!html) return "";
  return html
    .replace(/<svg[\s\S]*?<\/svg>/gi, " ")
    .replace(/<[^>]+>/g, " ")
    .replace(/&(#\d+|#x[0-9a-f]+|[a-z]+);/gi, (m, e: string) => {
      if (e[0] === "#") return String.fromCodePoint(e[1] === "x" || e[1] === "X" ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10));
      return ENT[e.toLowerCase()] ?? m;
    })
    .replace(/\s+/g, " ")
    .trim();
}
const orNull = (s: string) => (s && s !== "-" ? s : null);

// "Ref. Document" -> null; "1.65 Lakh" -> 165000; "2.5 Crore" -> 25000000; "INR 100000.0 /-" -> 100000.
export function rupees(v: string | null | undefined): number | null {
  if (!v) return null;
  const s = v.replace(/,/g, "");
  const m = /(\d+(?:\.\d+)?)\s*(lakh|lac|crore|cr|thousand|k)?\b/i.exec(s);
  if (!m) return null;
  const n = Number(m[1]);
  if (!Number.isFinite(n)) return null;
  const unit = (m[2] || "").toLowerCase();
  const mult = unit.startsWith("lak") || unit === "lac" ? 1e5 : unit.startsWith("cr") ? 1e7 : unit === "thousand" || unit === "k" ? 1e3 : 1;
  return Math.round(n * mult * 100) / 100;
}

const MON: Record<string, string> = { jan: "01", feb: "02", mar: "03", apr: "04", may: "05", jun: "06", jul: "07", aug: "08", sep: "09", oct: "10", nov: "11", dec: "12" };
// "Jan 11, 2027" or "11-01-2027" (dd-mm-yyyy) -> "2027-01-11"
export function isoDate(v: string | null | undefined): string | null {
  if (!v) return null;
  let m = /([A-Za-z]{3})[a-z]*\.?\s+(\d{1,2}),?\s+(\d{4})/.exec(v);
  if (m && MON[m[1].toLowerCase()]) return `${m[3]}-${MON[m[1].toLowerCase()]}-${m[2].padStart(2, "0")}`;
  m = /(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})/.exec(v);
  if (m) {
    const d = Number(m[1]), mo = Number(m[2]);
    if (d >= 1 && d <= 31 && mo >= 1 && mo <= 12) return `${m[3]}-${String(mo).padStart(2, "0")}-${String(d).padStart(2, "0")}`;
  }
  return null;
}

function cap(s: string | null): string | null {
  if (!s) return s;
  return s.toLowerCase().replace(/(^|[\s(/&.-])([a-z])/g, (_, a: string, b: string) => a + b.toUpperCase());
}

export function isLoginPage(html: string): boolean { return /id="frmLogin"/.test(html); }
export function isSignedIn(html: string): boolean { return /Account\/Logout/i.test(html) && !isLoginPage(html); }
export function antiForgery(html: string): string | null {
  const form = /<form[^>]*id="frmLogin"[\s\S]*?<\/form>/i.exec(html)?.[0] ?? html;
  return /name="__RequestVerificationToken"[^>]*value="([^"]+)"/i.exec(form)?.[1]
    ?? /value="([^"]+)"[^>]*name="__RequestVerificationToken"/i.exec(form)?.[1] ?? null;
}

export function parseDashboard(html: string): TdQuery[] {
  const out: TdQuery[] = [];
  const seen = new Set<number>();
  const re = /<tr>\s*<td>([^<]{1,120})<\/td>\s*<td[^>]*>\s*([0-9]{2}-[0-9]{2}-[0-9]{4})?\s*<\/td>([\s\S]{0,1500}?)href="\/registeruser\/indiatenders\/(\d+)\/1"/gi;
  for (const m of html.matchAll(re)) {
    const id = Number(m[4]);
    if (!id || seen.has(id)) continue;
    seen.add(id);
    out.push({ id, name: text(m[1]), renewal: isoDate(m[2] ?? null) });
  }
  return out;
}

const ROW_START = '<div class="row d-none d-md-flex">';
export function parseList(html: string): TdPage {
  const pg = /Showing\s+\d+\s+of\s+(\d+)\s+Pages?\s+from\s+(\d+)\s+tenders/i.exec(html);
  const pages = pg ? Number(pg[1]) : 0;
  const total = pg ? Number(pg[2]) : 0;
  const rows: TdRow[] = [];
  let i = html.indexOf(ROW_START);
  while (i >= 0) {
    const mobile = html.indexOf("tcard-mobile", i);
    const next = html.indexOf(ROW_START, i + ROW_START.length);
    const end = [mobile, next].filter((x) => x > i).reduce((a, b) => Math.min(a, b), html.length);
    const block = html.slice(i, end);
    i = next;
    const tdr = Number(/TDR\s*:\s*(\d{5,})/.exec(block)?.[1]);
    const rn = Number(/data-rownumber="(\d+)"/.exec(block)?.[1]);
    if (!tdr || !rn) continue;
    const authority = cap(orNull(text(/<span class="text-primary text-capitalize[^"]*">([\s\S]*?)<\/span>/.exec(block)?.[1])));
    const loc = text(/title="Tender Location">([\s\S]*?)<\/span>/.exec(block)?.[1]);
    const [cityRaw, ...stateParts] = loc.split(",");
    // "TDR : n</strong> [<span class=text-danger>Corrigendum :</span>] <span>title</span></div>"
    const head = /TDR\s*:\s*\d+<\/strong>([\s\S]*?)<\/div>/.exec(block)?.[1] ?? "";
    const corrigendum = /Corrigendum\s*:/i.test(head);
    const title = text(head).replace(/^Corrigendum\s*:\s*/i, "");
    const tenderNo = orNull(text(/Tender ID:\s*<span[^>]*>([\s\S]*?)<\/span>/.exec(block)?.[1]));
    const valueText = orNull(text(/title="Tender Value">([\s\S]*?)<\/span>/.exec(block)?.[1]));
    const closing = isoDate(text(/title="Closing Date">([\s\S]*?)<\/span>/.exec(block)?.[1]));
    rows.push({
      tdr, rownumber: rn, authority, title: title || "(no title)", corrigendum,
      city: cap(orNull(cityRaw.trim())), state: cap(orNull(stateParts.join(",").trim())),
      tender_no: tenderNo, value_text: valueText, value_inr: rupees(valueText), closing_date: closing,
    });
  }
  return { rows, pages, total };
}

// Label/value pairs from every notice table: <td ... class="font-weight-bold">Label</td> <td ...>value</td>
function noticeFields(html: string): Map<string, string> {
  const f = new Map<string, string>();
  const re = /<td[^>]*class="font-weight-bold"[^>]*>([\s\S]*?)<\/td>\s*<td[^>]*>([\s\S]*?)<\/td>/gi;
  for (const m of html.matchAll(re)) {
    const k = text(m[1]).toLowerCase();
    if (k && !f.has(k)) f.set(k, m[2]);
  }
  return f;
}

export function parseNotice(html: string): TdNotice | null {
  const f = noticeFields(html);
  const tdr = Number(/id="HDNOurrefno"\s+value="(\d+)"/.exec(html)?.[1] ?? text(f.get("tdr")).match(/\d{5,}/)?.[0]);
  if (!tdr) return null;
  const v = (k: string) => orNull(text(f.get(k)));
  const docs: TdDoc[] = [];
  const tb = /FileName<\/th>[\s\S]*?<tbody>([\s\S]*?)<\/tbody>/i.exec(html)?.[1] ?? "";
  for (const m of tb.matchAll(/<tr>\s*<td>\s*<a[^>]*href="([^"]*)"[\s\S]*?<\/td>\s*<td>([\s\S]*?)<\/td>\s*<td>([\s\S]*?)<\/td>/gi)) {
    const name = text(m[2]);
    if (name) docs.push({ name, description: orNull(text(m[3])), path: m[1] ? m[1].replace(/&amp;/g, "&") : null });
  }
  const source = /Information Source<\/td>\s*<td>\s*<a[^>]*href="([^"]+)"/i.exec(html)?.[1] ?? v("information source");
  return {
    tdr,
    authority: cap(v("tendering authority")), tender_no: v("tender no") ?? v("tender id"), brief: v("tender brief"),
    city: cap(v("city")), state: cap(v("state")), doc_fee: v("document fees"), emd: v("emd"),
    value_text: v("tender value"), value_inr: rupees(v("tender value")), tender_type: v("tender type"),
    bidding_type: v("bidding type"), category: v("tender category"), competition_type: v("competition type"),
    exemption: v("exemption"), publish_date: isoDate(v("publish date")), closing_date: isoDate(v("last date of bid submission")),
    source_url: source && /^https?:\/\//i.test(source) ? source : null, documents: docs.slice(0, 40),
  };
}
