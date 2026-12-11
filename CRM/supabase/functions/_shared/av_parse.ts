// Parsers for Aviation auctions (migration 165). Pure functions, no network: tested by supabase/tests/aviation/parse.test.ts.
// Each returns items in the shape svc_av_save takes.

export type AvItem = {
  source_key: string; title: string; asset_type: string; country?: string | null; location?: string | null;
  seller?: string | null; seller_type?: string | null; platform?: string | null;
  opens_on?: string | null; closes_on?: string | null; deposit_deadline?: string | null;
  reserve_price?: number | null; currency?: string | null; price_text?: string | null; emd_text?: string | null;
  registration?: string | null; contact_name?: string | null; contact_email?: string | null; contact_phone?: string | null;
  official_url: string; other_links?: { label: string; url: string }[]; image_url?: string | null; description?: string | null;
  dedup_key?: string | null; verified?: boolean; verify_note?: string | null; extra?: Record<string, unknown>;
};

const ENT: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", "#038": "&", "#8211": "-", "#8217": "'" };
export const unescape = (s: string) =>
  s.replace(/&(#x?[0-9a-f]+|[a-z]+);/gi, (m, e: string) => {
    if (ENT[e.toLowerCase()] !== undefined) return ENT[e.toLowerCase()];
    if (e[0] === "#") { const n = e[1] === "x" || e[1] === "X" ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10); return Number.isFinite(n) ? String.fromCodePoint(n) : m; }
    return m;
  });
export const text = (html: string) => unescape(html.replace(/<(script|style)[\s\S]*?<\/\1>/gi, " ").replace(/<br\s*\/?>/gi, "\n")
  .replace(/<\/(p|div|li|tr|h\d)>/gi, "\n").replace(/<[^>]+>/g, " ")).replace(/[ \t\r\f\v]+/g, " ").replace(/\n\s*/g, "\n").trim();

// ---------------------------------------------------------------------------------------------- what counts as aviation
const AVIATION = new RegExp([
  "\\baircraft\\b", "\\bairplanes?\\b", "\\baeroplanes?\\b", "\\bhelicopters?\\b", "\\bairframes?\\b", "\\bfuselage\\b",
  "\\bavionics?\\b", "\\blanding gears?\\b", "\\bAPUs?\\b", "auxiliary power unit", "\\bturbo ?(prop|fan|shaft|jet)s?\\b",
  "\\bjet engines?\\b", "\\baircraft engines?\\b", "\\bpropellers?\\b", "\\brotor blades?\\b", "\\brotables?\\b",
  "\\b(cessna|beechcraft|beech|piper|cirrus sr\\d+|diamond da\\d+|king air|learjet|gulfstream|citation|bombardier|embraer|airbus|boeing|"
    + "atr ?\\d+|dash ?8|sikorsky|bell \\d{3}|eurocopter|airbus helicopters|robinson r\\d+|agusta|leonardo aw|pilatus|hawker|dassault falcon|"
    + "cfm56|leap-1|pw\\d{3,4}|pt6|v2500|cf6|cf34|jt8d|trent|honeywell tpe|garrett)\\b",
  "\\bairlines?\\b", "\\bairways\\b", "\\baviation\\b", "\\baerospace\\b", "\\bMRO\\b", "\\bground support equipment\\b",
].join("|"), "i");
// office machines etc. that mention "jet" or "engine" without being aviation
const NOT_AVIATION = /\b(laser ?jet|desk ?jet|design ?jet|office ?jet|ink ?jet|jet ?ski|jetted tub|pressure washer|lawn ?mower|outboard|boat|vessel|fire engine|search engine|engineering)\b/i;

export const isAviation = (s: string) => AVIATION.test(s) && !(NOT_AVIATION.test(s) && !/\b(aircraft|helicopter|airframe|avionic)/i.test(s));

export function classify(s: string): string {
  const t = s.toLowerCase();
  if (/\b(tow ?bars?|jacks?|ground support|gse|tugs?|ground power|stairs|loaders?|deicer|de-icer|refuel(l)?er)\b/.test(t) && !/\b(engine|apu)\b/.test(t)) return "ground_equipment";
  if (/\bhelicopters?\b|\b(sikorsky|bell \d{3}|eurocopter|robinson r\d+|agusta|leonardo aw|uh-\d+|ah-\d+|ch-\d+|black ?hawk)\b/.test(t)) return "helicopter";
  if (/\bapus?\b|auxiliary power unit/.test(t) && !/\b(aircraft boeing|installed with)\b/.test(t)) return "apu";
  if (/landing gears?/.test(t)) return "landing_gear";
  if (/\bavionics?\b|\b(transponder|radar|autopilot|nav\/?com|gps|efis|fms)\b/.test(t)) return "avionics";
  if (/\b(aircraft|airplanes?|aeroplanes?|airframes?|cessna|beech|king air|learjet|gulfstream|citation|piper|cirrus sr\d+|pilatus|hawker|dassault|embraer|airbus a\d|boeing [b7]?\d{3}|b7\d7|atr ?\d+|c-\d+[a-z]?)\b/.test(t)
      && !/\b(parts?|components?|inventory|spares?)\b/.test(t)) return "aircraft";
  if (/\b(jet engines?|aircraft engines?|turbo ?(fan|prop|shaft|jet)|cfm56|leap-1|pw\d{3,4}|pt6|v2500|cf6|cf34|jt8d|trent|tpe331)\b/.test(t)) return "engine";
  if (/\b(parts?|components?|inventory|spares?|rotables?|expendables?|propellers?|rotor blades?|actuators?|tooling)\b/.test(t)) return "parts";
  return isAviation(s) ? "parts" : "other";
}

// MSN / serial / registration for de-duplication.
export function serialOf(s: string): string | null {
  const m = s.match(/\b(?:MSN|S\/N|SN|Serial(?: No\.?| Number)?)\s*[:#-]?\s*([A-Z0-9-]{4,})/i)
    ?? s.match(/\b(N\d{1,5}[A-Z]{0,2}|VT-[A-Z]{3}|G-[A-Z]{4}|[A-Z]{1,2}-[A-Z]{3,4})\b/);
  const v = m ? m[1].toUpperCase().replace(/[^A-Z0-9]/g, "") : "";
  return /\d/.test(v) && v.length >= 4 ? v : null;
}

// ---------------------------------------------------------------------------------------------- dates / money
const MON: Record<string, number> = { jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6, jul: 7, aug: 8, sep: 9, oct: 10, nov: 11, dec: 12 };
export const dmy = (s?: string | null) => {       // 24-12-2026 or 24/12/2026 -> 2026-12-24
  const m = (s ?? "").match(/(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})/);
  if (!m || m[3] === "1970") return null;
  return `${m[3]}-${m[2].padStart(2, "0")}-${m[1].padStart(2, "0")}`;
};
export const monthDate = (s: string) => {         // "Jan 20th, 2027" -> 2027-01-20
  const m = s.match(/\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+(\d{1,2})\s*(?:st|nd|rd|th)?\s*,?\s*(\d{4})/i);
  return m ? `${m[3]}-${String(MON[m[1].toLowerCase()]).padStart(2, "0")}-${m[2].padStart(2, "0")}` : null;
};
export const amount = (s?: string | null) => {
  const v = (s ?? "").replace(/[^0-9.]/g, "");
  const n = v ? Number(v) : NaN;
  return Number.isFinite(n) && n > 0 ? n : null;
};

// ---------------------------------------------------------------------------------------------- trusted sites
const GOV = /(^|\.)(gov|mil)(\.[a-z]{2})?$|(^|\.)(gov|gob|gouv|govt|go|gv|gc|nic|bund|admin)\.[a-z]{2}$|(^|\.)europa\.eu$|(^|\.)gov\.uk$/i;
const TRUSTED = [
  "ibbi.gov.in", "baanknet.com", "ibbi.baanknet.com", "eauction.gov.in", "mstcecommerce.com", "mstcindia.co.in", "gem.gov.in",
  "gsaauctions.gov", "treasury.gov", "usmarshals.gov", "cbp.gov", "govdeals.com", "govplanet.com", "rbauction.com", "ritchiebros.com",
  "liquidityservices.com", "allsurplus.com", "hgpauction.com", "hilcoglobal.com", "hilcoind.com", "hilcoaviation.com", "bidspotter.co.uk",
  "bidspotter.com", "i-bidder.com", "euro-auctions.com", "troostwijkauctions.com", "surplex.com", "industrial-auctions.com", "go-dove.com",
  "bankeauctions.com", "auctiontiger.net", "eauctions.co.in", "ibapi.in", "sbi.co.in", "bankofbaroda.in", "pnbindia.in", "canarabank.com",
  "unionbankofindia.co.in", "bankofindia.co.in", "iob.in", "centralbankofindia.co.in", "ucobank.com", "idbibank.in", "axisbank.com",
  "hdfcbank.com", "icicibank.com", "pawanhans.co.in", "aai.aero", "hal-india.co.in", "airindia.com", "sarfaesi.com",
  "aero-auction.com", "aeroauction.com", "avbid.com", "jetstreamauction.com", "aircraftauctions.com", "aerobid.com",
];
// Listing / aggregator sites: never "Verified". Items only found there show as "Unverified lead".
const AGGREGATORS = [
  "tenderdetail.com", "tendersinfo.com", "globaltenders.com", "tender247.com", "bidassist.com", "tendertiger.com", "eauctionsindia.com",
  "foreclosureindia.com", "bankauctions.in", "auctionbazaar.com", "controller.com", "machinio.com", "aircraft.com", "globalair.com",
  "avbuyer.com", "aso.com", "trade-a-plane.com", "planecheck.com", "mylittlesalesman.com", "auctionzip.com", "liveauctioneers.com",
  "proxibid.com", "hibid.com", "equipmentfacts.com", "airfleets.net", "planespotters.net",
];
export const isAggregator = (url: string) => {
  try { const h = new URL(url).hostname.toLowerCase().replace(/^www\./, ""); return AGGREGATORS.some((d) => h === d || h.endsWith("." + d)); }
  catch { return false; }
};
export function siteTrust(url: string): { trusted: boolean; kind: string; host: string } {
  let host = "";
  try { host = new URL(url).hostname.toLowerCase().replace(/^www\./, ""); } catch { return { trusted: false, kind: "bad", host }; }
  if (isAggregator(url)) return { trusted: false, kind: "aggregator", host };
  if (GOV.test(host)) return { trusted: true, kind: "government", host };
  if (TRUSTED.some((d) => host === d || host.endsWith("." + d))) return { trusted: true, kind: "recognised", host };
  return { trusted: false, kind: "unknown", host };
}

// ---------------------------------------------------------------------------------------------- GSA Auctions (US federal)
// deno-lint-ignore no-explicit-any
export function parseGsa(feed: any, today: string): AvItem[] {
  const out: AvItem[] = [];
  for (const r of feed?.Results ?? []) {
    const name = String(r.itemName ?? "").trim();
    const info = text(String(r.lotInfo ?? ""));
    if (!name || !isAviation(`${name} ${info.slice(0, 400)}`) || NOT_AVIATION.test(name)) continue;
    if (r.aucEndDt && r.aucEndDt < today) continue;
    const loc = [r.propertyCity, r.propertyState].map((x: unknown) => String(x ?? "").trim()).filter(Boolean).join(", ");
    const email = info.match(/[\w.+-]+@[\w-]+(\.[\w-]+)+/)?.[0] ?? (r.coEmail || null);
    const phone = info.match(/\(?\d{3}\)?[\s.-]?\d{3}[\s.-]\d{4}/)?.[0] ?? (r.coPhone || null);
    out.push({
      source_key: `${r.saleNo}/${r.lotNo}`, title: name, asset_type: classify(name) === "other" ? classify(`${name} ${info.slice(0, 200)}`) : classify(name), country: "US", location: loc || null,
      seller: [r.agencyName, r.bureauName].map((x: unknown) => String(x ?? "").trim()).filter(Boolean).join(" - ") || "US Government (GSA)",
      seller_type: "government", platform: "GSA Auctions",
      opens_on: r.aucStartDt ?? null, closes_on: r.aucEndDt ?? null,
      reserve_price: Number(r.reserve) > 0 ? Number(r.reserve) : null, currency: "USD",
      price_text: Number(r.highBidAmount) > 0 ? `Current bid USD ${Number(r.highBidAmount).toLocaleString("en-US")}` : null,
      registration: "Register free on GSA Auctions (gsaauctions.gov) with a Login.gov account. Inspection by appointment; buyer removes the item.",
      contact_name: r.contractOfficer ? String(r.contractOfficer).trim() : null, contact_email: email, contact_phone: phone,
      official_url: r.itemDescURL || `https://www.gsaauctions.gov/auctions/preview/${encodeURIComponent(r.saleNo)}`,
      image_url: r.imageURL || null, description: info.slice(0, 1500) || null,
      dedup_key: serialOf(name) ?? serialOf(info), verified: true, verify_note: "US government feed (GSA Auctions)",
      extra: { sale_no: r.saleNo, lot_no: r.lotNo, bidders: r.biddersCount ?? null },
    });
  }
  return out;
}

// ---------------------------------------------------------------------------------------------- IBBI liquidation notices (India)
export function parseIbbi(html: string, today: string): AvItem[] {
  const out: AvItem[] = [];
  const body = html.slice(html.indexOf("<tbody"));
  for (const row of body.split(/<tr>/i).slice(1)) {
    const cells = row.split(/<td[^>]*>/i).slice(1).map((c) => c.split(/<\/td>/i)[0]);
    if (cells.length < 10) continue;
    const nature = text(cells[7].match(/<p[^>]*>([\s\S]*?)<\/p>/i)?.[1] ?? cells[7]);
    const debtor = text(cells[2]);
    if (!isAviation(`${nature} ${debtor}`)) continue;
    const links = [...row.matchAll(/href=["']?(https:\/\/ibbi\.gov\.in\/uploads\/[^\s"'>]+)/gi)].map((m) => m[1]);
    const notice = links[0] ?? null, details = links.find((l) => /digital_pdf/.test(l)) ?? links[links.length - 1];
    if (!details) continue;
    const auction = dmy(text(cells[3])), emd = dmy(text(cells[8]));
    if ((auction ?? emd ?? "9999") < today) continue;
    const reserve = amount(text(cells[6]));
    out.push({
      source_key: details.split("/").pop()!, title: nature.slice(0, 380), asset_type: classify(nature), country: "IN", location: null,
      seller: `${debtor} (in liquidation)`, seller_type: "court_liquidator", platform: "See notice (IBBI e-auction platform)",
      closes_on: auction, deposit_deadline: emd, reserve_price: reserve, currency: reserve ? "INR" : null,
      price_text: reserve ? `Reserve INR ${text(cells[6])}` : null,
      registration: `Register on the e-auction platform named in the notice and pay the EMD${emd ? ` by ${emd}` : ""}. Sale under the IBC (as is, where is).`,
      contact_name: `${text(cells[4])} (Liquidator)`, official_url: details,
      other_links: notice ? [{ label: "Full auction notice (PDF)", url: notice }] : [],
      description: `${text(cells[0])} dated ${text(cells[1])}. Corporate debtor: ${debtor}. Assets: ${nature}`,
      dedup_key: serialOf(nature), verified: true, verify_note: "Insolvency and Bankruptcy Board of India",
      extra: { notice_date: dmy(text(cells[1])), liquidator: text(cells[4]) },
    });
  }
  return out;
}

// ---------------------------------------------------------------------------------------------- Heritage Global Partners
const COUNTRIES: [RegExp, string][] = [[/\b(US|USA|United States)\b/, "US"], [/\b(UK|United Kingdom|England|Scotland)\b/, "GB"],
  [/\bCanada\b/, "CA"], [/\bGermany\b/, "DE"], [/\bFrance\b/, "FR"], [/\bIreland\b/, "IE"], [/\bNetherlands\b/, "NL"], [/\bSpain\b/, "ES"],
  [/\bItaly\b/, "IT"], [/\bMexico\b/, "MX"], [/\bIndia\b/, "IN"], [/\b(UAE|Dubai|United Arab Emirates)\b/, "AE"], [/\bSingapore\b/, "SG"],
  [/\bAustralia\b/, "AU"], [/\bBrazil\b/, "BR"], [/\bBangladesh\b/, "BD"], [/\b(Kenya|Nairobi)\b/, "KE"], [/\bNepal\b/, "NP"],
  [/\bPakistan\b/, "PK"], [/\bSri Lanka\b/, "LK"], [/\bNigeria\b/, "NG"], [/\bSouth Africa\b/, "ZA"], [/\bSaudi\b/, "SA"], [/\bQatar\b/, "QA"],
  [/\bIndonesia\b/, "ID"], [/\bMalaysia\b/, "MY"], [/\bPhilippines\b/, "PH"], [/\bThailand\b/, "TH"], [/\bVietnam\b/, "VN"], [/\bJapan\b/, "JP"],
  [/\bChina\b/, "CN"], [/\bRussia\b/, "RU"], [/\bTurkey|Türkiye\b/, "TR"], [/\bEgypt\b/, "EG"], [/\bArgentina\b/, "AR"], [/\bNew Zealand\b/, "NZ"],
  [/\bOman\b/, "OM"], [/\bKuwait\b/, "KW"], [/\bBahrain\b/, "BH"]];
export const countryIn = (s: string) => COUNTRIES.find(([re]) => re.test(s))?.[1] ?? null;

// deno-lint-ignore no-explicit-any
export function hgpRecent(list: any[], today: string, days = 150) {
  const since = new Date(new Date(today).getTime() - days * 864e5).toISOString().slice(0, 10);
  return (list ?? []).filter((p) => String(p.modified ?? p.date ?? "").slice(0, 10) >= since)
    .map((p) => ({ id: String(p.id), link: String(p.link), title: unescape(String(p.title?.rendered ?? "")) }));
}
export function parseHgpPage(html: string, post: { id: string; link: string; title: string }, today: string): AvItem | null {
  const t = text(html).replace(/\n/g, " ");
  const start = monthDate(t.match(/Starting:\s*(.{0,40})/i)?.[1]?.replace(/\s+/g, " ") ?? "");
  const end = monthDate(t.match(/Ending:\s*(.{0,40})/i)?.[1]?.replace(/\s+/g, " ") ?? "") ?? start;
  if (!end || end < today) return null;
  const og = unescape(html.match(/<meta property="og:description" content="([^"]*)"/i)?.[1] ?? "");
  const img = html.match(/<meta property="og:image" content="([^"]*)"/i)?.[1] ?? null;
  const email = t.match(/[\w.+-]+@hgpauction\.com/i)?.[0] ?? null;
  const phone = email ? t.slice(Math.max(0, t.indexOf(email) - 60), t.indexOf(email)).match(/\d{3}[-.\s]\d{3}[-.\s]\d{4}/)?.[0] ?? null : null;
  const person = email ? t.slice(Math.max(0, t.indexOf(email) - 90), t.indexOf(email)).match(/([A-Z][a-z]+ [A-Z][a-z]+)\s+\d{3}/)?.[1] ?? null : null;
  const loc = og.match(/([^.!]*(Location|Locations)[^.!]*)/i)?.[1]?.trim() ?? null;
  const desc = `${post.title}: ${og}`.trim();
  return {
    source_key: post.id, title: `${post.title}${og ? " - " + og.slice(0, 200) : ""}`, asset_type: classify(desc),
    country: countryIn(og) ?? countryIn(loc ?? ""), location: loc, seller: post.title, seller_type: "auction_house",
    platform: "Heritage Global Partners", opens_on: start, closes_on: end,
    registration: "Register for the online auction on hgpauction.com (bidder deposit / card may be required). Preview by appointment.",
    contact_name: person, contact_email: email, contact_phone: phone, official_url: post.link, image_url: img,
    description: desc, dedup_key: serialOf(og), verified: true, verify_note: "Heritage Global Partners auction page",
  };
}

// ---------------------------------------------------------------------------------------------- web sweep items (from Claude)
// deno-lint-ignore no-explicit-any
export function cleanSweepItem(x: any): AvItem | null {
  const url = String(x?.official_url ?? "").trim();
  const title = String(x?.title ?? "").trim();
  if (!/^https?:\/\//i.test(url) || title.length < 4) return null;
  const date = (v: unknown) => /^\d{4}-\d{2}-\d{2}$/.test(String(v ?? "")) ? String(v) : null;
  const str = (v: unknown, n: number) => { const s = String(v ?? "").trim(); return s ? s.slice(0, n) : null; };
  const desc = str(x.description, 1500);
  const all = `${title} ${desc ?? ""}`;
  if (!isAviation(all)) return null;
  const others = Array.isArray(x.other_urls) ? x.other_urls.filter((u: unknown) => /^https?:\/\//.test(String(u))).slice(0, 5)
    .map((u: string, i: number) => ({ label: `Also listed ${i + 1}`, url: u })) : [];
  let key = url;
  try { const u = new URL(url); u.hash = ""; key = u.toString().replace(/\/$/, ""); } catch { /* keep */ }
  return {
    source_key: key, title: title.slice(0, 380),
    asset_type: ["aircraft", "helicopter", "engine", "apu", "landing_gear", "avionics", "parts", "ground_equipment"].includes(x.asset_type) ? x.asset_type : classify(all),
    country: /^[A-Za-z]{2}$/.test(String(x.country ?? "")) ? String(x.country).toUpperCase() : null, location: str(x.location, 200),
    seller: str(x.seller, 200), seller_type: str(x.seller_type, 40), platform: str(x.platform, 200),
    opens_on: date(x.opens_on), closes_on: date(x.closes_on), deposit_deadline: date(x.deposit_deadline),
    reserve_price: Number(x.reserve_price) > 0 ? Number(x.reserve_price) : null, currency: /^[A-Za-z]{3}$/.test(String(x.currency ?? "")) ? String(x.currency).toUpperCase() : null,
    price_text: str(x.price_text, 200), emd_text: str(x.emd_text, 200), registration: str(x.registration, 1200),
    contact_name: str(x.contact_name, 200), contact_email: /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(String(x.contact_email ?? "")) ? String(x.contact_email) : null,
    contact_phone: str(x.contact_phone, 60), official_url: url, other_links: others, description: desc,
    dedup_key: str(x.msn_or_serial, 40) ?? str(x.registration_mark, 20) ?? serialOf(all), verified: false,
    extra: { ...(x.lead === true || isAggregator(url) ? { lead: true } : {}),
      ...(/^https?:\/\//.test(String(x.news_url ?? "")) ? { news_url: String(x.news_url).slice(0, 1000) } : {}) },
  };
}

// ---------------------------------------------------------------------------------------------- news leads (Google News RSS)
// A news story is never an auction notice: it becomes an "Unverified lead" and the Mac web search tries to find the official notice.
const NEWS_ASSET = /\b(aircraft|airplanes?|aeroplanes?|planes?|jets?|jetliners?|airliners?|helicopters?|choppers?|turboprops?|airframes?|engines?|APUs?|avionics|landing gear|aircraft parts|boeing|airbus|atr ?\d+|dash ?8|cessna|embraer|bombardier|gulfstream|learjet|king air|sikorsky|bell \d{3}|mi-\d+|c-130|hercules)\b/i;
const NEWS_SALE = /\b(auction(s|ed|ing)?|e-auction|to (sell|auction)|for sale|on sale|put up for sale|sale notice|disposal|dispose|scrap(ped|ping|yard)?|headed for scrap|liquidat(ion|or|ed)|repossess(ed|ion)?|seized|bids? (invited|sought)|tender for (the )?sale|surplus|sell(s|ing)? off)\b/i;
const NEWS_NOT = /\b(fuel|saf|spectrum|slots?|watch|painting|art|car|cars|boat|yacht|stamp|coin|toy|model kit|shares?|stock|ipo|ticket|seat sale|fare sale|black friday|flash sale)\b/i;
export const newsRelevant = (t: string) => NEWS_ASSET.test(t) && NEWS_SALE.test(t) && !NEWS_NOT.test(t);

export function parseGoogleNews(xml: string, day: string, maxAgeDays = 7): AvItem[] {
  const since = new Date(new Date(day).getTime() - maxAgeDays * 864e5);
  const out: AvItem[] = [];
  for (const raw of xml.split(/<item>/i).slice(1)) {
    const tag = (n: string) => unescape(raw.match(new RegExp(`<${n}[^>]*>([\\s\\S]*?)</${n}>`, "i"))?.[1] ?? "").trim();
    const full = tag("title"), link = tag("link"), outlet = tag("source");
    const site = raw.match(/<source url="([^"]+)"/i)?.[1] ?? null;
    const pub = new Date(tag("pubDate"));
    const title = outlet && full.endsWith(` - ${outlet}`) ? full.slice(0, -(outlet.length + 3)) : full;
    if (!title || !/^https?:\/\//.test(link) || !newsRelevant(title)) continue;
    if (!Number.isNaN(pub.getTime()) && pub < since) continue;
    out.push({
      source_key: tag("guid") || link, title: title.slice(0, 380), asset_type: classify(title), country: countryIn(title),
      official_url: link, description: `${outlet || "News"}${Number.isNaN(pub.getTime()) ? "" : `, ${pub.toISOString().slice(0, 10)}`}: ${title}`,
      other_links: site ? [{ label: `${outlet || "News site"} (home page)`, url: site }] : [], dedup_key: serialOf(title),
      verified: false, verify_note: `Unverified lead (news): ${outlet || "news story"}. Find the official notice before acting`,
      extra: { lead: true, news: true, outlet, published: Number.isNaN(pub.getTime()) ? null : pub.toISOString() },
    });
  }
  return out;
}
