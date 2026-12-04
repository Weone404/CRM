// Fleet: one filter model for the list, the map, the counts and the saved views (so they can never disagree).
import { isLive, isSpecial, mapPos } from './kit';

// ---------------------------------------------------------------- categories
// Industry size classes, from the model names on the DGCA list.
const JET = [
  ['airliner', /A3(19|20)|B737|737|EMBRAER 190|LINEAGE|ERJ ?170|EMB-?135LR/],
  ['heavy', /GLOBAL|BD-?700|G ?6000|G ?7500|G-?550|GV-SP|FALCON ?(7X|6X|900)|LEGACY|EMB-?135 ?BJ|EMB ?135|CHALLENGER (60|65)|CL-?60|CL ?600|604|605|650 CL/],
  ['supermid', /HAWKER-? ?4000|BD-?100|CHALLENGER ?(300|350|3500)|G-?200|GULFSTREAM G-?200|FALCON ?2000|PRAETOR|LEGACY 500/],
  ['midsize', /560 ?XL|XLS|EXCEL|HAWKER ?(750|800|850|900)|G-?150|GULFSTREAM G-?150|CITATION III|650\)|LEARJET[- ]?(45|60|75)|SOVEREIGN|LATITUDE/],
  ['light', /PHENOM|CJ|525|PREMIER|HAWKER 400|CITATION II\b|MUSTANG|PC-?24|LEARJET[- ]?(31|40)|HONDAJET/],
];
const TWIN_HELI = /A109|\b109[ESP]|AW ?-?109|AW ?-?1[36]9|BELL ?-? ?4(12|27|29)|DAUPHIN|AS ?-?365|SA ?365|EC ?-?135|H ?145|BK ?117|MBB|H160|MI-?17|S-?76|SIKORSKY|AS-?355|AS355|ALH|DHRUV|GRAND/;

export function subOf(a) {
  const m = (a.model || '').toUpperCase();
  if (a.cls === 'jet') return (JET.find(([, re]) => re.test(m)) || ['midsize'])[0];
  if (a.cls === 'helicopter') return TWIN_HELI.test(m) ? 'twin' : 'single';
  return null;
}
export const CATS = [
  { id: 'jet', label: 'Jets', subs: [['light', 'Light'], ['midsize', 'Midsize'], ['supermid', 'Super-mid'], ['heavy', 'Heavy'], ['airliner', 'VIP airliner']] },
  { id: 'helicopter', label: 'Helicopters', subs: [['single', 'Single-engine'], ['twin', 'Twin-engine']] },
  { id: 'turboprop', label: 'Turboprops', subs: [] },
  { id: 'piston', label: 'Piston', subs: [] },
];
export const SUB_LABEL = Object.fromEntries(CATS.flatMap((c) => c.subs));

export const SEAT_BANDS = [['1-4', '1–4', 1, 4], ['5-8', '5–8', 5, 8], ['9-13', '9–13', 9, 13], ['14+', '14+', 14, 999]];

// ---------------------------------------------------------------- location
const REGION_OF = {
  'IN-DL': 'North', 'IN-HR': 'North', 'IN-PB': 'North', 'IN-CH': 'North', 'IN-HP': 'North', 'IN-JK': 'North', 'IN-LA': 'North', 'IN-UT': 'North', 'IN-UP': 'North', 'IN-RJ': 'North',
  'IN-MM': 'West', 'IN-MH': 'West', 'IN-GJ': 'West', 'IN-GA': 'West', 'IN-DH': 'West', 'IN-DD': 'West', 'IN-DN': 'West',
  'IN-KA': 'South', 'IN-KL': 'South', 'IN-TN': 'South', 'IN-TG': 'South', 'IN-AP': 'South', 'IN-PY': 'South', 'IN-LD': 'South', 'IN-AN': 'South',
  'IN-WB': 'East', 'IN-OR': 'East', 'IN-BR': 'East', 'IN-JH': 'East',
  'IN-AS': 'North-East', 'IN-AR': 'North-East', 'IN-ML': 'North-East', 'IN-MN': 'North-East', 'IN-MZ': 'North-East', 'IN-NL': 'North-East', 'IN-SK': 'North-East', 'IN-TR': 'North-East',
  'IN-MP': 'Central', 'IN-CT': 'Central',
};
export const REGIONS = ['North', 'West', 'South', 'East', 'North-East', 'Central'];
// Metro areas as people say them: "Delhi" means the whole NCR.
const GROUPS = [
  ['Delhi NCR', /^(new delhi|delhi|gurugram|gurgaon|noida|greater noida|ghaziabad|faridabad|rohini|hindon|jhajjar|dwarka)$/],
  ['Mumbai', /^(mumbai|thane|navi mumbai|juhu|bombay|santacruz)$/],
  ['Bengaluru', /^(bengaluru|bangalore|devanahalli)$/],
  ['Kolkata', /^(kolkata|calcutta|north 24 parganas|barrackpore|dum dum)$/],
  ['Chennai', /^(chennai|madras|tambaram)$/],
  ['Hyderabad', /^(hyderabad|secunderabad|shamshabad|begumpet)$/],
  ['Ahmedabad', /^(ahmedabad|gandhinagar)$/],
  ['Pune', /^(pune|lohegaon)$/],
  ['Kochi', /^(kochi|cochin|nedumbassery|thrissur)$/],
  ['Goa', /^(goa|vasco da gama|dabolim|mopa|panaji)$/],
];
export function groupOf(p) {
  if (!p) return null;
  const raw = String(p.city || p.n || '').replace(/\s*\(.*?\)\s*/g, ' ').trim();
  const g = GROUPS.find(([, re]) => re.test(raw.toLowerCase()));
  return g ? g[0] : raw || null;
}
export const regionOf = (p) => (p?.st ? REGION_OF[p.st] || null : null);
export const GROUP_NAMES = GROUPS.map((g) => g[0]);

// The place an aircraft "is" for the chosen meaning of location.
export function placeFor(a, mode, now, opBase) {
  if (mode === 'office') return opBase || null;
  if (mode === 'base') return a.home || null;
  const deskFresh = a.desk?.pl && a.desk.at && now - a.desk.at < 48 * 3600;
  if (deskFresh) return a.desk.pl;
  if (a.pl) return a.pl;                                   // parked / last seen near
  return a.home || null;                                   // never seen: its usual base is the best guess
}

export function km(lat1, lon1, lat2, lon2) {
  const r = (d) => d * Math.PI / 180;
  const h = Math.sin(r(lat2 - lat1) / 2) ** 2 + Math.cos(r(lat1)) * Math.cos(r(lat2)) * Math.sin(r(lon2 - lon1) / 2) ** 2;
  return 12742 * Math.asin(Math.min(1, Math.sqrt(h)));
}

// ---------------------------------------------------------------- the filter state
export const EMPTY = {
  q: '', mode: 'now', region: null, group: null, area: null, near: null, radius: 300,
  cats: [], seats: null, status: 'all', fresh: null, desk: null, partner: false, permit: false, special: false, emptyLegs: false, sort: 'smart',
};
export const FRESH = [['today', 'Seen today'], ['week', 'Seen this week']];
export const DESK = [['confirmed', 'Confirmed by desk'], ['available', 'Said available']];
export const STATUS = [['air', 'Flying'], ['ground', 'Parked'], ['lost', 'Last seen flying'], ['desk', 'Confirmed'], ['unseen', 'Not seen yet']];
export const SORTS = [['smart', 'Best first'], ['nearest', 'Nearest'], ['recent', 'Last seen'], ['seats', 'Most seats'], ['partner', 'Partners first'], ['wins', 'Most wins'], ['busy', 'Busiest (30 days)'], ['idle', 'Least flown (30 days)']];

// Enrich once per board load: everything the filters need, computed once.
export function enrich(aircraft, ops, places, now, whereOf) {
  return aircraft.map((a) => {
    const o = ops.get(a.op);
    const opBase = o?.base && places[o.base] ? { c: o.base, ...places[o.base] } : null;
    const w = whereOf(a, now);
    const pos = mapPos(a, now);
    return { a, w, o, sub: subOf(a), opBase, pos, live: isLive(a, now), special: isSpecial(a) };
  });
}

function locOf(r, mode, now) {
  const p = placeFor(r.a, mode, now, r.opBase);
  return { p, region: regionOf(p), group: groupOf(p), area: mode === 'office' ? null : p?.c || null };
}
function coordsOf(r, mode) {
  if (mode === 'office') return r.opBase ? [r.opBase.lat, r.opBase.lon] : null;
  if (mode === 'base') return r.a.home ? [r.a.home.lat, r.a.home.lon] : null;
  return r.pos ? [r.pos.lat, r.pos.lon] : null;
}

// skip: a facet name whose own choice is ignored (so its option counts show what you would get by picking them)
export function test(r, f, ctx, skip) {
  const { a, w, o } = r;
  if (skip !== 'special' && !f.special && r.special) return false;
  if (f.emptyLegs && !ctx.emptyIds.has(a.id)) return false;
  if (skip !== 'cats' && f.cats.length) {
    const ok = f.cats.some((t) => { const [c, s] = t.split(':'); return a.cls === c && (!s || r.sub === s); });
    if (!ok) return false;
  }
  if (skip !== 'seats' && f.seats) { const b = SEAT_BANDS.find((x) => x[0] === f.seats); if (!(a.seats >= b[2] && a.seats <= b[3])) return false; }
  if (skip !== 'status' && f.status !== 'all' && w.key !== f.status) return false;
  if (skip !== 'fresh' && f.fresh) { const lim = f.fresh === 'today' ? 86400 : 7 * 86400; if (!(a.seen && ctx.now - a.seen < lim) && !(a.desk?.at && ctx.now - a.desk.at < lim)) return false; }
  if (skip !== 'desk' && f.desk) {
    const fresh = a.desk?.at && ctx.now - a.desk.at < 48 * 3600;
    if (!fresh) return false;
    if (f.desk === 'available' && a.desk.st !== 'available') return false;
  }
  if (f.partner && !o?.partner) return false;
  if (f.permit && ctx.expired.has(a.op)) return false;
  if (skip !== 'region' && skip !== 'group' && skip !== 'area' && (f.region || f.group || f.area)) {
    const L = locOf(r, f.mode, ctx.now);
    if (f.region && L.region !== f.region) return false;
    if (f.group && L.group !== f.group) return false;
    if (f.area && L.area !== f.area) return false;
  } else if (skip === 'group' && f.region) { if (locOf(r, f.mode, ctx.now).region !== f.region) return false; }
  else if (skip === 'area' && (f.region || f.group)) { const L = locOf(r, f.mode, ctx.now); if ((f.region && L.region !== f.region) || (f.group && L.group !== f.group)) return false; }
  if (f.near) {
    const c = coordsOf(r, f.mode);
    if (!c) return false;
    r.dist = km(f.near.lat, f.near.lon, c[0], c[1]);
    if (r.dist > f.radius) return false;
  }
  if (skip !== 'q' && f.q) {
    const t = f.q.toLowerCase();
    const hay = `${a.reg} ${a.reg.replace('-', '')} ${a.model} ${o?.name || ''} ${o?.city || ''} ${a.pl?.city || ''} ${a.pl?.c || ''} ${a.pl?.n || ''} ${a.home?.city || ''} ${a.home?.n || ''}`.toLowerCase();
    if (!t.split(/\s+/).every((x) => hay.includes(x))) return false;
  }
  return true;
}

const ORDER = { air: 0, desk: 1, ground: 2, lost: 3, unseen: 4 };
export function sortRows(rows, f) {
  const by = {
    smart: (x, y) => (f.near ? (x.dist - y.dist) : 0) || (ORDER[x.w.key] - ORDER[y.w.key]) || ((y.a.seen || 0) - (x.a.seen || 0)),
    nearest: (x, y) => (x.dist ?? 1e9) - (y.dist ?? 1e9),
    recent: (x, y) => (Math.max(y.a.seen || 0, y.a.desk?.at || 0)) - (Math.max(x.a.seen || 0, x.a.desk?.at || 0)),
    seats: (x, y) => (y.a.seats || 0) - (x.a.seats || 0),
    partner: (x, y) => (y.o?.partner ? 1 : 0) - (x.o?.partner ? 1 : 0) || (ORDER[x.w.key] - ORDER[y.w.key]),
    wins: (x, y) => (y.o?.won || 0) - (x.o?.won || 0),
    busy: (x, y) => (y.a.f30 || 0) - (x.a.f30 || 0),
    idle: (x, y) => (x.a.f30 || 0) - (y.a.f30 || 0) || (ORDER[x.w.key] - ORDER[y.w.key]),
  }[f.sort] || (() => 0);
  return rows.sort((x, y) => by(x, y) || x.a.reg.localeCompare(y.a.reg));
}

// counts for every option of every facet, each computed with that facet's own choice ignored
export function facets(rows, f, ctx) {
  const c = { region: {}, group: {}, area: {}, cats: {}, seats: {}, status: {}, fresh: {}, desk: {}, special: 0, areaNames: {} };
  const inc = (o, k) => { if (k) o[k] = (o[k] || 0) + 1; };
  for (const r of rows) {
    const L = locOf(r, f.mode, ctx.now);
    if (test(r, f, ctx, 'region')) inc(c.region, L.region);
    if (test(r, f, ctx, 'group')) inc(c.group, L.group);
    if (test(r, f, ctx, 'area') && L.area) { inc(c.area, L.area); c.areaNames[L.area] = L.p; }
    if (test(r, f, ctx, 'cats')) { inc(c.cats, r.a.cls); if (r.sub) inc(c.cats, `${r.a.cls}:${r.sub}`); }
    if (test(r, f, ctx, 'seats')) { const b = SEAT_BANDS.find((x) => r.a.seats >= x[2] && r.a.seats <= x[3]); if (b) inc(c.seats, b[0]); }
    if (test(r, f, ctx, 'status')) inc(c.status, r.w.key);
    if (test(r, f, ctx, 'fresh')) { if ((r.a.seen && ctx.now - r.a.seen < 86400) || (r.a.desk?.at && ctx.now - r.a.desk.at < 86400)) inc(c.fresh, 'today'); if ((r.a.seen && ctx.now - r.a.seen < 7 * 86400) || (r.a.desk?.at && ctx.now - r.a.desk.at < 7 * 86400)) inc(c.fresh, 'week'); }
    if (test(r, f, ctx, 'desk') && r.a.desk?.at && ctx.now - r.a.desk.at < 48 * 3600) { inc(c.desk, 'confirmed'); if (r.a.desk.st === 'available') inc(c.desk, 'available'); }
    if (r.special && test(r, { ...f, special: true }, ctx, 'special')) c.special++;
  }
  return c;
}

// Removable chips for everything that is set.
export function activeChips(f) {
  const out = [];
  if (f.emptyLegs) out.push(['emptyLegs', 'Possible empty legs']);
  if (f.near) out.push(['near', `Within ${f.radius} km of ${f.near.kind === 'locality' ? f.near.name : f.near.city || f.near.name}`]);
  if (f.region) out.push(['region', f.region]);
  if (f.group) out.push(['group', f.group]);
  if (f.area) out.push(['area', f.areaLabel || f.area]);
  if (f.mode !== 'now' && (f.region || f.group || f.area || f.near)) out.push(['mode', f.mode === 'base' ? 'By usual base' : 'By operator office']);
  for (const t of f.cats) { const [c, s] = t.split(':'); out.push([`cat:${t}`, s ? SUB_LABEL[s] + (c === 'helicopter' ? ' heli' : ' jet') : CATS.find((x) => x.id === c)?.label]); }
  if (f.seats) out.push(['seats', `${SEAT_BANDS.find((x) => x[0] === f.seats)[1]} seats`]);
  if (f.status !== 'all') out.push(['status', STATUS.find((x) => x[0] === f.status)?.[1]]);
  if (f.fresh) out.push(['fresh', FRESH.find((x) => x[0] === f.fresh)[1]]);
  if (f.desk) out.push(['desk', DESK.find((x) => x[0] === f.desk)[1]]);
  if (f.partner) out.push(['partner', 'Partners only']);
  if (f.permit) out.push(['permit', 'Permit valid']);
  if (f.special) out.push(['special', 'Incl. cargo & special']);
  if (f.q) out.push(['q', `“${f.q}”`]);
  return out;
}
export function removeChip(f, key) {
  if (key.startsWith('cat:')) return { ...f, cats: f.cats.filter((t) => `cat:${t}` !== key) };
  const reset = { region: { region: null, group: null, area: null }, group: { group: null, area: null }, area: { area: null, areaLabel: null }, near: { near: null },
    mode: { mode: 'now' }, seats: { seats: null }, status: { status: 'all' }, fresh: { fresh: null }, desk: { desk: null }, partner: { partner: false },
    permit: { permit: false }, special: { special: false }, q: { q: '' }, emptyLegs: { emptyLegs: false } }[key];
  return { ...f, ...reset };
}

// ---------------------------------------------------------------- smart search: "6 seats jet near Delhi", "twin heli dehradun"
const WORDS = [
  [/\b(heavy)\b/, (f) => addCat(f, 'jet:heavy')], [/\b(super ?-?mid(size)?)\b/, (f) => addCat(f, 'jet:supermid')], [/\b(mid ?-?size|midsize|mid)\b/, (f) => addCat(f, 'jet:midsize')],
  [/\b(light)\b/, (f) => addCat(f, 'jet:light')], [/\b(airliner|vip airliner|bbj|acj)\b/, (f) => addCat(f, 'jet:airliner')],
  [/\b(twin)\b/, (f) => addCat(f, 'helicopter:twin')], [/\b(single)\b/, (f) => addCat(f, 'helicopter:single')],
  [/\b(jets?)\b/, (f) => (f.cats.some((t) => t.startsWith('jet')) ? f : addCat(f, 'jet'))],
  [/\b(heli(copter)?s?|choppers?)\b/, (f) => (f.cats.some((t) => t.startsWith('helicopter')) ? f : addCat(f, 'helicopter'))],
  [/\b(turbo ?props?)\b/, (f) => addCat(f, 'turboprop')], [/\b(piston)\b/, (f) => addCat(f, 'piston')],
  [/\b(flying|airborne)\b/, (f) => ({ ...f, status: 'air' })], [/\b(parked)\b/, (f) => ({ ...f, status: 'ground' })],
  [/\b(available)\b/, (f) => ({ ...f, desk: 'available' })], [/\b(confirmed)\b/, (f) => ({ ...f, desk: 'confirmed' })],
  [/\b(today)\b/, (f) => ({ ...f, fresh: 'today' })], [/\b(partners?)\b/, (f) => ({ ...f, partner: true })],
  [/\b(empty ?legs?)\b/, (f) => ({ ...f, emptyLegs: true })],
];
function addCat(f, t) { return f.cats.includes(t) ? f : { ...f, cats: [...f.cats.filter((x) => !(t.includes(':') && x === t.split(':')[0])), t] }; }

// Returns {f, used: [labels]} or null when nothing structured was found. Places: metro names and cities the board knows.
export function parseQuery(text, f, cityList) {
  let s = ` ${String(text || '').toLowerCase()} `; let g = { ...f, cats: [...f.cats] }; let hit = false;
  const m = s.match(/(\d{1,2})\s*\+?\s*(seats?|pax|people|passengers?|persons?)/);
  if (m) { const n = Number(m[1]); const b = SEAT_BANDS.find((x) => n >= x[2] && n <= x[3]); g.seats = b ? b[0] : g.seats; s = s.replace(m[0], ' '); hit = true; }
  for (const [re, fn] of WORDS) { if (re.test(s)) { g = fn(g); s = s.replace(re, ' '); hit = true; } }
  s = s.replace(/\b(near|in|at|around|from|for|with|a|an|the|aircraft|plane|planes)\b/g, ' ');
  const words = s.replace(/\s+/g, ' ').trim();
  if (words) {
    const esc = (x) => x.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const delhi = /\b(ncr|delhi|new delhi|gurgaon|gurugram|noida)\b/g;
    let place = null;
    if (delhi.test(words)) { place = 'Delhi NCR'; s = words.replace(delhi, ' '); }
    else {
      const name = [...GROUP_NAMES, ...cityList].find((c) => c && c.length > 2 && new RegExp(`\\b${esc(c.toLowerCase())}\\b`).test(words));
      if (name) { place = name; s = words.replace(new RegExp(`\\b${esc(name.toLowerCase())}\\b`, 'g'), ' '); }
    }
    if (place) { g = { ...g, group: place, region: null, area: null }; hit = true; }
  }
  const rest = s.replace(/\s+/g, ' ').trim();
  if (!hit) return null;
  return { f: { ...g, q: rest } };
}

// ---------------------------------------------------------------- saved views
export const BUILTIN_VIEWS = [
  { id: 'ready-delhi', name: 'Ready near Delhi', f: { group: 'Delhi NCR', fresh: 'week' } },
  { id: 'chardham', name: 'Char Dham helicopters', f: { cats: ['helicopter'], near: { name: 'Dehradun', city: 'Dehradun', lat: 30.1897, lon: 78.1803 }, radius: 300 } },
  { id: 'heavy', name: 'Heavy jets', f: { cats: ['jet:heavy', 'jet:airliner'] } },
  { id: 'twin', name: 'Twin-engine helicopters', f: { cats: ['helicopter:twin'] } },
  { id: 'empty', name: 'Empty legs', f: { emptyLegs: true } },
  { id: 'flying', name: 'Flying now', f: { status: 'air' } },
];
const VKEY = 'fleet.views.v1', FKEY = 'fleet.filters.v1';
const safe = (fn, d) => { try { return fn(); } catch { return d; } };
export const loadViews = () => safe(() => JSON.parse(localStorage.getItem(VKEY)) || [], []);
export const saveViews = (v) => safe(() => localStorage.setItem(VKEY, JSON.stringify(v)));
export const loadFilters = () => safe(() => ({ ...EMPTY, ...(JSON.parse(localStorage.getItem(FKEY)) || {}) }), { ...EMPTY });
export const saveFilters = (f) => safe(() => localStorage.setItem(FKEY, JSON.stringify(f)));
export const applyView = (v) => ({ ...EMPTY, ...v.f, view: v.id });
