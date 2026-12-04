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
