// Tenders > Aviation auctions: words and helpers (migration 165, aviation-auctions Edge Function).
import { inr, dateLabel } from './kit';

export const ASSETS = [
  { id: 'aircraft', label: 'Aircraft' }, { id: 'helicopter', label: 'Helicopter' }, { id: 'engine', label: 'Engine' },
  { id: 'apu', label: 'APU' }, { id: 'landing_gear', label: 'Landing gear' }, { id: 'avionics', label: 'Avionics' },
  { id: 'parts', label: 'Parts & components' }, { id: 'ground_equipment', label: 'Ground equipment' }, { id: 'other', label: 'Other' },
];
export const ASSET = Object.fromEntries(ASSETS.map((a) => [a.id, a.label]));
export const REGIONS = ['India', 'USA', 'UK & Europe', 'Middle East & Asia', 'Other'];
export const SOURCES = { gsa: 'GSA Auctions (US Govt)', ibbi: 'IBBI (India)', hgp: 'Heritage Global', web: 'Daily web search', news: 'News leads' };
export const SELLER_TYPES = {
  government: 'Government', court_liquidator: 'Court / liquidator', bank: 'Bank', customs: 'Customs', auction_house: 'Auction house', airline: 'Airline',
};
export const AV_SORTS = [{ value: 'closing', label: 'Closing soonest' }, { value: 'newest', label: 'Newest first' }, { value: 'price', label: 'Reserve: high to low' }];

export const flag = (cc) => (/^[A-Z]{2}$/i.test(cc || '') ? String.fromCodePoint(...[...cc.toUpperCase()].map((c) => 127397 + c.charCodeAt(0))) : '🌐');

export function priceLabel(a) {
  if (a.reserve_price) {
    if (!a.currency || a.currency === 'INR') return `Reserve ${inr(a.reserve_price)}`;
    try { return `Reserve ${new Intl.NumberFormat('en', { style: 'currency', currency: a.currency, maximumFractionDigits: 0 }).format(a.reserve_price)}`; }
    catch { return `Reserve ${a.currency} ${Number(a.reserve_price).toLocaleString('en')}`; }
  }
  return a.price_text || 'Price in notice';
}

export function avDays(a) {
  if (a.days_left === null || a.days_left === undefined) return { text: 'Date in notice', cls: '' };
  const d = Number(a.days_left);
  if (d < 0) return { text: 'Closed', cls: '' };
  return { text: d === 0 ? 'Closes today' : d === 1 ? '1 day left' : `${d} days left`, cls: d < 3 ? 'is-red' : d < 10 ? 'is-amber' : '' };
}

export const isLead = (a) => !a.verified && /^Unverified lead/.test(a.verify_note || '');

// The sender's signature, remembered in this browser only (no company is assumed).
const SIG_KEY = 'av_signature';
export const loadSignature = (fallback) => { try { return localStorage.getItem(SIG_KEY) || fallback || ''; } catch { return fallback || ''; } };
export const saveSignature = (v) => { try { localStorage.setItem(SIG_KEY, v); } catch { /* private mode */ } };

// A polite first inquiry in the person's own name. They review and edit it; nothing is sent from the CRM.
export function draftFor(a, signature) {
  const ref = [a.platform, a.extra?.sale_no && `Sale ${a.extra.sale_no}${a.extra.lot_no ? ` / Lot ${a.extra.lot_no}` : ''}`].filter(Boolean).join(', ');
  const title = a.title.split('\n')[0];
  const body = [
    `Dear ${a.contact_name ? a.contact_name.replace(/\s*\(.*\)$/, '') : 'Sir / Madam'},`,
    '',
    `I am writing about your notice for the sale of "${title.slice(0, 160)}"${ref ? ` (${ref})` : ''}${a.closes_on ? `, closing on ${dateLabel(a.closes_on)}` : ''}.`,
    '',
    'I am interested in participating and would be grateful for:',
    '1. The complete auction / sale notice with terms and conditions, and the registration process for bidders (including foreign bidders, if applicable).',
    '2. The asset details: serial numbers, technical records / logbooks, maintenance status and current condition.',
    '3. Inspection arrangements: available dates, location and the contact person.',
    '4. The earnest money / bid deposit amount, payment method and deadlines.',
    '',
    'Thank you. I look forward to your reply.',
    '',
    'Kind regards,',
    signature || '[Your name, company, phone]',
  ].join('\n');
  return { subject: `Inquiry: ${title.slice(0, 90)}`, body, to: a.contact_email || '' };
}

export const gmailLink = ({ to, subject, body }) =>
  `https://mail.google.com/mail/?view=cm&fs=1&to=${encodeURIComponent(to || '')}&su=${encodeURIComponent(subject)}&body=${encodeURIComponent(body)}`;
