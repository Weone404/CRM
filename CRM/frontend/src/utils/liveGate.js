// When the CRM may talk to the server on its own (saves Supabase data: the free plan stopped at 5 GB).
//   "Live" = this tab is on screen AND someone used it in the last 5 minutes.
//   A hidden or idle tab makes no background requests. The moment someone comes back
//   (switches to the tab, touches, types, scrolls), every screen refreshes once, so nothing shown is stale.
const IDLE_MS = 5 * 60 * 1000;
let lastActive = Date.now();
let asleep = false;
const hasDom = typeof window !== 'undefined' && typeof document !== 'undefined';

export const isVisible = () => !hasDom || document.visibilityState === 'visible';
export const isLive = () => isVisible() && Date.now() - lastActive < IDLE_MS;

function wake() {
  if (!asleep) return;
  asleep = false;
  window.dispatchEvent(new Event('crm:wake'));
}

if (hasDom) {
  const touch = () => { lastActive = Date.now(); if (isVisible()) wake(); };
  ['pointerdown', 'keydown', 'wheel', 'touchstart', 'scroll'].forEach((ev) => window.addEventListener(ev, touch, { passive: true, capture: true }));
  let moved = 0;
  window.addEventListener('mousemove', () => { const n = Date.now(); if (n - moved > 15000) { moved = n; touch(); } }, { passive: true });
  window.addEventListener('focus', touch);
  document.addEventListener('visibilitychange', () => { if (isVisible()) touch(); else asleep = true; });
  window.addEventListener('online', () => { asleep = true; if (isVisible()) touch(); });
  setInterval(() => { if (!isLive()) asleep = true; }, 30000);   // local check only, no network
}

export function onWake(fn) {
  if (!hasDom) return () => {};
  window.addEventListener('crm:wake', fn);
  return () => window.removeEventListener('crm:wake', fn);
}

// Run fn every `ms` while the tab is live (or only visible, for a job someone is watching finish).
// On wake, run it at once if it has not run for a while. The caller does the first load itself.
export function livePoll(fn, ms, { whenVisible = false } = {}) {
  let last = Date.now();
  const ok = () => (whenVisible ? isVisible() : isLive());
  const run = () => { last = Date.now(); fn(); };
  const t = setInterval(() => { if (ok()) run(); }, ms);
  const off = onWake(() => { if (Date.now() - last >= Math.min(ms, 30000)) run(); });
  return () => { clearInterval(t); off(); };
}
