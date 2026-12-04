// Fleet: shared words, colours and small helpers. One place so the map, the list and the cards always agree.
import { waNumber } from '../ui/QuickActions';

export const CLASSES = [
  { id: 'jet', label: 'Jets', one: 'Jet' },
  { id: 'turboprop', label: 'Turboprops', one: 'Turboprop' },
  { id: 'helicopter', label: 'Helicopters', one: 'Helicopter' },
  { id: 'piston', label: 'Piston', one: 'Piston' },
];
export const classLabel = (c) => (CLASSES.find((x) => x.id === c)?.one || (c === 'balloon' ? 'Balloon' : c));

// Status colours: flying = green, parked = sky, out of coverage = amber, not seen = grey, desk-confirmed = gold.
export const TONE = { air: '#30D158', ground: '#64D2FF', lost: '#FFB340', unseen: '#8E8E93', desk: '#E9C46A', busy: '#FF6B6B' };

export const isSpecial = (a) => !!a.sn || a.cls === 'balloon';
// Positions are checked once a day (and on Refresh): "in the air" older than 30 min is a last sighting, not live.
export const isLive = (a, now) => a.st === 'air' && a.seen && now - a.seen < 1800;

// "12 min ago", "3 h ago", "2 Dec"
export function ago(epoch, now = Date.now() / 1000) {
  if (!epoch) return '';
  const s = Math.max(0, now - epoch);
  if (s < 90) return 'just now';
  if (s < 3600) return `${Math.round(s / 60)} min ago`;
  if (s < 86400) return `${Math.round(s / 3600)} h ago`;
  if (s < 86400 * 6) return `${Math.round(s / 86400)} d ago`;
  return new Date(epoch * 1000).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' });
}

export const placeName = (p) => (p ? (p.city && !p.n.toLowerCase().includes(p.city.toLowerCase()) ? `${p.city} · ${p.n}` : p.n) : '');
export const shortPlaceName = (p) => (p ? String(p.city || p.n).replace(/\s*\(.*?\)\s*/g, ' ').trim() : '');

// The one-line answer to "where is it?" plus the colour and a freshness word.
export function whereOf(a, now) {
  const deskFresh = a.desk && a.desk.at && now - a.desk.at < 48 * 3600;
  if (deskFresh && a.desk.st === 'maintenance') return { tone: TONE.busy, label: 'Maintenance', line: a.desk.pl ? shortPlaceName(a.desk.pl) : 'Operator confirmed', when: ago(a.desk.at, now), key: 'desk' };
  if (deskFresh && a.desk.st === 'busy') return { tone: TONE.busy, label: 'Busy', line: a.desk.pl ? shortPlaceName(a.desk.pl) : 'Operator confirmed', when: ago(a.desk.at, now), key: 'desk' };
  if (deskFresh && a.desk.pl) return { tone: TONE.desk, label: 'Confirmed', line: shortPlaceName(a.desk.pl), when: ago(a.desk.at, now), key: 'desk' };
  if (a.st === 'air' && !isLive(a, now)) return { tone: TONE.lost, label: 'Last seen flying', line: `${a.alt ? `${Math.round(a.alt / 100) * 100} ft` : 'in the air'}`, when: ago(a.seen, now), key: 'lost' };
  if (a.st === 'air') return { tone: TONE.air, label: 'Flying', line: `${a.alt ? `${Math.round(a.alt / 100) * 100} ft` : ''}${a.gs ? ` · ${a.gs} kt` : ''}`.replace(/^ · /, '') || 'In the air', when: ago(a.seen, now), key: 'air' };
  if (a.st === 'ground') return { tone: TONE.ground, label: 'Parked', line: a.pl ? shortPlaceName(a.pl) : 'On the ground', when: ago(a.since || a.seen, now), key: 'ground' };
  if (a.st === 'lost') return { tone: TONE.lost, label: 'Last seen flying', line: a.pl ? `near ${shortPlaceName(a.pl)}` : 'last seen in flight', when: ago(a.seen, now), key: 'lost' };
  return { tone: TONE.unseen, label: 'Not seen yet', line: a.home ? `base ${shortPlaceName(a.home)}` : 'no position yet', when: '', key: 'unseen' };
}

// Where to draw it: live position, parked airport, desk place, or its base (faint).
export function mapPos(a, now) {
  if (a.desk?.pl && a.desk.at && now - a.desk.at < 48 * 3600) return { lat: a.desk.pl.lat, lon: a.desk.pl.lon, alt: 0, place: a.desk.pl.c, kind: 'desk' };
  if (a.st === 'air' && a.lat != null) return isLive(a, now) ? { lat: a.lat, lon: a.lon, alt: a.alt || 0, kind: 'air' } : { lat: a.lat, lon: a.lon, alt: 0, kind: 'lost' };
  if (a.st === 'ground') return a.pl ? { lat: a.pl.lat, lon: a.pl.lon, alt: 0, place: a.pl.c, kind: 'ground' } : (a.lat != null ? { lat: a.lat, lon: a.lon, alt: 0, kind: 'ground' } : null);
  if (a.st === 'lost' && a.lat != null) return { lat: a.lat, lon: a.lon, alt: 0, kind: 'lost' };
  if (a.home) return { lat: a.home.lat, lon: a.home.lon, alt: 0, place: a.home.c, kind: 'base' };
  return null;
}

export const telHref = (p) => {
  const d = String(p || '').replace(/[^\d+]/g, '');
  if (!d) return '';
  if (d.startsWith('+')) return `tel:${d}`;
  const n = d.replace(/^0+/, '');
  return `tel:${n.length >= 10 ? `+91${n.slice(-10)}` : d}`;
};
export const waHref = (p, text = '') => {
  const n = waNumber(p);
  return n && n.length >= 11 ? `https://wa.me/${n}${text ? `?text=${encodeURIComponent(text)}` : ''}` : '';
};
// Landlines (011-…, 022-…) cannot take WhatsApp; only offer it for mobiles.
export const isMobile = (p) => { const d = String(p || '').replace(/\D/g, '').replace(/^91(?=\d{10}$)/, '').replace(/^0+/, ''); return /^[6-9]\d{9}$/.test(d); };

export const minutes = (m) => (m == null ? '' : m < 60 ? `${m} min` : `${Math.floor(m / 60)} h ${m % 60 ? `${m % 60} min` : ''}`.trim());
export const inr = (n) => (n == null ? '' : `₹${Number(n).toLocaleString('en-IN')}`);

// Lead → search words: "Delhi — Indira Gandhi International (DEL)" -> "DEL"; otherwise the city before the dash.
export function placeQuery(s) {
  const t = String(s || '');
  const iata = t.match(/\(([A-Z]{3})\)/);
  return iata ? iata[1] : t.split(' — ')[0].split(',')[0].trim();
}
export const PREF_CLASS = { 'private-jet': 'jet', helicopter: 'helicopter', turboprop: 'turboprop', 'executive-airliner': 'jet', 'group-charter': 'jet' };

// ---------------------------------------------------------------- trip check
// Typical still-air range (km) and cruise (km/h) by size class. Approximate figures for a first check only: payload, weather and
// the operator's own planning decide the real answer, so the screen always says "typical" and "check with the operator".
export const PERF = {
  light: { range: 2000, kmh: 700 }, midsize: { range: 3500, kmh: 780 }, supermid: { range: 5500, kmh: 820 }, heavy: { range: 9000, kmh: 860 },
  airliner: { range: 6000, kmh: 820 }, turboprop: { range: 2000, kmh: 480 }, piston: { range: 900, kmh: 260 },
  single: { range: 550, kmh: 220 }, twin: { range: 650, kmh: 250 }, balloon: { range: 0, kmh: 0 },
};
export const perfOf = (cls, sub) => PERF[sub] || PERF[cls] || PERF.midsize;
export function kmBetween(a, b) {
  const r = (d) => d * Math.PI / 180;
  const h = Math.sin(r(b.lat - a.lat) / 2) ** 2 + Math.cos(r(a.lat)) * Math.cos(r(b.lat)) * Math.sin(r(b.lon - a.lon) / 2) ** 2;
  return 12742 * Math.asin(Math.min(1, Math.sqrt(h)));
}
// block time ≈ distance at cruise + 15 min for climb, descent and taxi
export const flightMin = (km, kmh) => (kmh ? Math.round((km / kmh) * 60 + 15) : null);

// Sunrise / sunset (NOAA algorithm), in IST, for a date 'YYYY-MM-DD' at lat/lon. Returns { rise, set } as "HH:MM".
export function sunTimes(lat, lon, dateStr) {
  const d = dateStr ? new Date(`${dateStr}T12:00:00+05:30`) : new Date();
  const day = Math.floor((Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate()) - Date.UTC(d.getUTCFullYear(), 0, 0)) / 86400000);
  const g = (2 * Math.PI / 365) * (day - 1);
  const eq = 229.18 * (0.000075 + 0.001868 * Math.cos(g) - 0.032077 * Math.sin(g) - 0.014615 * Math.cos(2 * g) - 0.040849 * Math.sin(2 * g));
  const decl = 0.006918 - 0.399912 * Math.cos(g) + 0.070257 * Math.sin(g) - 0.006758 * Math.cos(2 * g) + 0.000907 * Math.sin(2 * g) - 0.002697 * Math.cos(3 * g) + 0.00148 * Math.sin(3 * g);
  const la = lat * Math.PI / 180;
  const cosH = (Math.cos(90.833 * Math.PI / 180) / (Math.cos(la) * Math.cos(decl))) - Math.tan(la) * Math.tan(decl);
  if (cosH > 1 || cosH < -1) return null;
  const ha = Math.acos(cosH) * 180 / Math.PI;
  const toIst = (minUtc) => { const m = Math.round(minUtc + 330 + 1440) % 1440; return `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`; };
  return { rise: toIst(720 - 4 * (lon + ha) - eq), set: toIst(720 - 4 * (lon - ha) - eq) };
}

// METAR -> one short line for the desk
export function wxLine(m) {
  if (!m) return 'No weather report';
  const vis = m.visib == null ? null : String(m.visib).includes('+') ? '10+ km' : `${(Number(m.visib) * 1.609).toFixed(Number(m.visib) * 1.609 < 5 ? 1 : 0)} km`;
  const wind = m.wspd ? `wind ${m.wdir === 'VRB' ? 'variable' : `${m.wdir}°`} ${m.wspd} kt` : 'calm';
  return [m.cat, m.temp != null ? `${m.temp}°C` : null, vis ? `vis ${vis}` : null, wind, m.wx].filter(Boolean).join(' · ');
}
export const CAT_TONE = { VFR: '#248A3D', MVFR: '#0A63CE', IFR: '#D70015', LIFR: '#AF52DE' };

// Customer-facing aircraft name: "CESSNA CITATION 560XL EXCEL" -> "Cessna Citation 560XL Excel" (no registration, no operator)
export function niceModel(m) {
  return String(m || '').replace(/\s*\(.*?\)\s*/g, ' ').replace(/[-_]/g, ' ').replace(/\s+/g, ' ').trim()
    .split(' ').map((w) => (/\d/.test(w) || w.length <= 3 ? w.toUpperCase() : w[0] + w.slice(1).toLowerCase())).join(' ');
}
