import { useEffect, useMemo, useRef, useState } from 'react';
import Icon from '../icons';
import { TONE, mapPos } from './kit';

// Fleet > the live map. A tilted 3D map of India drawn on one canvas (no map library, no tiles, no key):
//   * India as a field of light dots with a glowing border (official outline incl. J&K and Ladakh, datameet "india-composite")
//   * aircraft in the air float at their altitude on a thin stem above their shadow, with a pulse and their recent trail
//   * aircraft on the ground are grouped per airport into one marker with a count (tap it to list them)
//   * drag to move, scroll / pinch to zoom, right-drag or two fingers to turn and tilt; buttons for 2D / 3D and "fit India"
// Fast on phones: the frame is drawn only when something changes; the pulse runs at ~30 fps and only while aircraft are
// flying, the page is visible and the map is on screen. "Reduce motion" turns the pulse and the opening glide off.

const LON0 = 80.5, LAT0 = 22.5, KX = Math.cos(LAT0 * Math.PI / 180);
const D = 70;                                    // camera distance (world units ≈ degrees): perspective strength
const ALT_SCALE = 3.2 / 45000;                   // 45,000 ft ≈ 3.2 world units above the map
const HUBS = [['Delhi', 77.1, 28.56], ['Mumbai', 72.87, 19.09], ['Bengaluru', 77.71, 13.2], ['Chennai', 80.17, 12.99], ['Kolkata', 88.45, 22.65],
  ['Hyderabad', 78.43, 17.24], ['Ahmedabad', 72.63, 23.08], ['Dehradun', 78.18, 30.19], ['Goa', 73.83, 15.38], ['Jaipur', 75.81, 26.82], ['Guwahati', 91.59, 26.11]];
const reduced = () => typeof window !== 'undefined' && window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
const W = (lon, lat) => [(lon - LON0) * KX, lat - LAT0];

let geoPromise = null;
const loadGeo = () => (geoPromise ||= import('./india.json').then((m) => {
  const g = m.default || m;
  return { dots: new Float32Array(g.dots.flatMap(([lo, la]) => W(lo, la))), rings: g.rings.map((r) => r.map(([lo, la]) => W(lo, la))) };
}));

export default function FleetMap({ aircraft, now, selectedId, onSelect, onPlace, focus, ring, showBases = true, className = '' }) {
  const wrap = useRef(null), cv = useRef(null), tip = useRef(null);
  const cam = useRef({ x: 0, y: -3.2, zoom: 0.9, yaw: -0.12, pitch: 0.82 });
  const anim = useRef(null);
  const st = useRef({ geo: null, w: 0, h: 0, dpr: 1, hits: [], dirty: true, visible: true, raf: 0, last: 0, t0: performance.now() });
  const [ready, setReady] = useState(false);
  const [is3d, setIs3d] = useState(true);

  // what to draw (recomputed only when the data changes)
  const items = useMemo(() => {
    const air = [], groups = new Map();
    for (const a of aircraft) {
      const p = mapPos(a, now);
      if (!p) continue;
      if (p.kind === 'air' || p.kind === 'lost') { air.push({ a, p }); continue; }
      if (p.kind === 'base' && !showBases) continue;
      const key = p.place || `${p.lat.toFixed(2)},${p.lon.toFixed(2)}`;
      const g = groups.get(key) || { key, lat: p.lat, lon: p.lon, list: [], kinds: new Set() };
      g.list.push(a); g.kinds.add(p.kind); groups.set(key, g);
    }
    return { air, groups: [...groups.values()] };
  }, [aircraft, now, showBases]);
  const itemsRef = useRef(items); itemsRef.current = items;
  const selRef = useRef(selectedId); selRef.current = selectedId;
  const ringRef = useRef(ring); ringRef.current = ring;
  useEffect(() => { st.current.dirty = true; kick(); }, [items, selectedId, ring?.lat, ring?.lon, ring?.km]); // eslint-disable-line react-hooks/exhaustive-deps

  // ------------------------------------------------------------------ projection
  // trig is computed once per frame (setFrame), so projecting ~4,700 points stays well under a millisecond
  const setFrame = () => {
    const c = cam.current, s = st.current;
    s.tr = { cx: c.x, cy0: c.y, cy: Math.cos(c.yaw), sy: Math.sin(c.yaw), cp: Math.cos(c.pitch), sp: Math.sin(c.pitch), k0: baseScale() * c.zoom, hw: s.w / 2, hy: s.h * 0.5 };
  };
  const project = (x, y, z = 0) => {
    const t = st.current.tr;
    const dx = x - t.cx, dy = y - t.cy0;
    const x1 = dx * t.cy - dy * t.sy, y1 = dx * t.sy + dy * t.cy;
    const depth = D + y1 * t.sp - z * t.cp;
    if (depth < 4) return null;
    const k = (D / depth) * t.k0;
    return [t.hw + x1 * k, t.hy - (y1 * t.cp + z * t.sp) * k, depth, k];
  };
  const baseScale = () => Math.min(st.current.w / (st.current.w < 600 ? 32 : 27), st.current.h / 25);

  // ------------------------------------------------------------------ drawing
  const draw = (t) => {
    const s = st.current, ctx = cv.current?.getContext('2d');
    if (!ctx || !s.geo) return;
    const { w, h, dpr } = s;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);
    setFrame();
    const c = cam.current, zoomK = baseScale() * c.zoom;

    // land: dot field, fading with distance (atmospheric depth)
    const d = s.geo.dots, r = Math.max(0.9, Math.min(2.4, zoomK * 0.07));
    for (let i = 0; i < d.length; i += 2) {
      const p = project(d[i], d[i + 1]);
      if (!p || p[0] < -4 || p[1] < -4 || p[0] > w + 4 || p[1] > h + 4) continue;
      const fog = Math.max(0.16, Math.min(0.62, 1.15 - p[2] / (D * 1.35)));
      ctx.fillStyle = `rgba(148,197,255,${fog})`;
      ctx.fillRect(p[0] - r / 2, p[1] - r / 2, r, r);
    }
    // border: soft glow + crisp line
    for (const [lw, col] of [[5, 'rgba(100,180,255,0.10)'], [1.1, 'rgba(160,215,255,0.75)']]) {
      ctx.lineWidth = lw; ctx.strokeStyle = col; ctx.lineJoin = 'round';
      ctx.beginPath();
      for (const ring of s.geo.rings) {
        let first = true;
        for (const [x, y] of ring) { const p = project(x, y); if (!p) { first = true; continue; } if (first) { ctx.moveTo(p[0], p[1]); first = false; } else ctx.lineTo(p[0], p[1]); }
      }
      ctx.stroke();
    }
    // city names
    ctx.font = '600 10.5px -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", sans-serif';
    ctx.textAlign = 'left'; ctx.textBaseline = 'middle';
    const busy = itemsRef.current.groups.map((g) => project(...W(g.lon, g.lat))).filter(Boolean);
    for (const [name, lo, la] of HUBS) {
      const p = project(...W(lo, la));
      if (!p) continue;
      if (busy.some((b) => Math.abs(b[0] - p[0]) < 26 && Math.abs(b[1] - p[1]) < 26)) continue;   // the airport marker already says where
      ctx.fillStyle = 'rgba(255,255,255,0.28)'; ctx.fillRect(p[0] - 1, p[1] - 1, 2, 2);
      ctx.fillStyle = 'rgba(220,235,255,0.42)'; ctx.fillText(name.toUpperCase(), p[0] + 6, p[1]);
    }

    // "near a place" radius: a dashed gold circle on the ground
    const rg = ringRef.current;
    if (rg) {
      const R = 6371, d = rg.km / R, la1 = rg.lat * Math.PI / 180, lo1 = rg.lon * Math.PI / 180;
      ctx.beginPath(); let first = true;
      for (let i = 0; i <= 72; i++) {
        const b = (i / 72) * 2 * Math.PI;
        const la2 = Math.asin(Math.sin(la1) * Math.cos(d) + Math.cos(la1) * Math.sin(d) * Math.cos(b));
        const lo2 = lo1 + Math.atan2(Math.sin(b) * Math.sin(d) * Math.cos(la1), Math.cos(d) - Math.sin(la1) * Math.sin(la2));
        const p = project(...W(lo2 * 180 / Math.PI, la2 * 180 / Math.PI));
        if (!p) { first = true; continue; }
        if (first) { ctx.moveTo(p[0], p[1]); first = false; } else ctx.lineTo(p[0], p[1]);
      }
      ctx.fillStyle = 'rgba(233,196,106,0.06)'; ctx.fill();
      ctx.setLineDash([6, 5]); ctx.lineWidth = 1.5; ctx.strokeStyle = 'rgba(233,196,106,0.85)'; ctx.stroke(); ctx.setLineDash([]);
      const c0 = project(...W(rg.lon, rg.lat));
      if (c0) { ctx.beginPath(); ctx.arc(c0[0], c0[1], 4, 0, Math.PI * 2); ctx.fillStyle = TONE.desk; ctx.fill(); }
    }

    const hits = [];
    const sel = selRef.current;
    const pulse = reduced() ? 0 : ((t - s.t0) / 1600) % 1;

    // airports with aircraft on the ground (one marker per airport, with a count)
    const groups = itemsRef.current.groups.map((g) => ({ g, p: project(...W(g.lon, g.lat)) })).filter((x) => x.p).sort((a, b) => b.p[2] - a.p[2]);
    for (const { g, p } of groups) {
      const n = g.list.length, onlyBase = g.kinds.size === 1 && g.kinds.has('base'), desk = g.kinds.has('desk');
      const col = desk ? TONE.desk : onlyBase ? 'rgba(174,174,178,0.9)' : TONE.ground;
      const rad = Math.min(15, 4.2 + Math.sqrt(n) * 1.7) * Math.min(1.25, Math.max(0.8, p[3] / 22));
      const hasSel = sel && g.list.some((a) => a.id === sel);
      // flat ellipse "pad" under the marker sells the 3D tilt
      ctx.save(); ctx.translate(p[0], p[1]); ctx.scale(1, Math.max(0.35, Math.cos(c.pitch)));
      ctx.beginPath(); ctx.arc(0, 0, rad * 1.9, 0, Math.PI * 2); ctx.fillStyle = onlyBase ? 'rgba(174,174,178,0.08)' : 'rgba(100,210,255,0.12)'; ctx.fill();
      ctx.restore();
      ctx.beginPath(); ctx.arc(p[0], p[1], rad, 0, Math.PI * 2);
      ctx.fillStyle = onlyBase ? 'rgba(28,32,44,0.92)' : 'rgba(10,28,44,0.95)'; ctx.fill();
      ctx.lineWidth = hasSel ? 2.4 : 1.4; ctx.strokeStyle = hasSel ? TONE.desk : col; ctx.stroke();
      if (n > 1) {
        ctx.fillStyle = onlyBase ? 'rgba(235,235,245,0.75)' : '#E8F6FF';
        ctx.font = `700 ${rad > 9 ? 10.5 : 9}px -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif`; ctx.textAlign = 'center';
        ctx.fillText(String(n), p[0], p[1] + 0.5); ctx.textAlign = 'left';
      } else { ctx.beginPath(); ctx.arc(p[0], p[1], 2, 0, Math.PI * 2); ctx.fillStyle = col; ctx.fill(); }
      hits.push({ x: p[0], y: p[1], r: rad + 6, group: g });
    }

    // aircraft in the air / out of coverage: shadow, stem, glowing point, heading, trail
    const air = itemsRef.current.air.map((it) => {
      const [x, y] = W(it.p.lon, it.p.lat), z = it.p.kind === 'air' ? Math.max(0.15, (it.p.alt || 0) * ALT_SCALE) : 0;
      return { ...it, top: project(x, y, z), foot: project(x, y, 0), x, y };
    }).filter((it) => it.top && it.foot).sort((a, b) => b.top[2] - a.top[2]);
    for (const it of air) {
      const { a, top, foot } = it, lost = it.p.kind === 'lost', col = lost ? TONE.lost : TONE.air, isSel = a.id === sel;
      if (!lost && Array.isArray(a.trail) && a.trail.length > 1) {
        ctx.beginPath(); let first = true;
        for (const [lo, la, al] of a.trail) { const q = project(...W(lo, la), Math.max(0.15, (al || 0) * ALT_SCALE)); if (!q) continue; if (first) { ctx.moveTo(q[0], q[1]); first = false; } else ctx.lineTo(q[0], q[1]); }
        ctx.lineTo(top[0], top[1]);
        ctx.strokeStyle = isSel ? 'rgba(233,196,106,0.8)' : 'rgba(48,209,88,0.38)'; ctx.lineWidth = isSel ? 2 : 1.4; ctx.stroke();
      }
      if (!lost) {
        ctx.save(); ctx.translate(foot[0], foot[1]); ctx.scale(1, Math.max(0.35, Math.cos(c.pitch)));
        ctx.beginPath(); ctx.arc(0, 0, 3.5, 0, Math.PI * 2); ctx.fillStyle = 'rgba(0,0,0,0.35)'; ctx.fill(); ctx.restore();
        const gr = ctx.createLinearGradient(foot[0], foot[1], top[0], top[1]);
        gr.addColorStop(0, 'rgba(48,209,88,0)'); gr.addColorStop(1, 'rgba(48,209,88,0.65)');
        ctx.beginPath(); ctx.moveTo(foot[0], foot[1]); ctx.lineTo(top[0], top[1]); ctx.strokeStyle = gr; ctx.lineWidth = 1.2; ctx.stroke();
      }
      if (pulse && !lost) {
        ctx.beginPath(); ctx.arc(top[0], top[1], 5 + pulse * 16, 0, Math.PI * 2);
        ctx.strokeStyle = `rgba(48,209,88,${0.45 * (1 - pulse)})`; ctx.lineWidth = 1.5; ctx.stroke();
      }
      const halo = ctx.createRadialGradient(top[0], top[1], 0, top[0], top[1], 12);
      halo.addColorStop(0, lost ? 'rgba(255,179,64,0.5)' : 'rgba(48,209,88,0.55)'); halo.addColorStop(1, 'rgba(0,0,0,0)');
      ctx.fillStyle = halo; ctx.beginPath(); ctx.arc(top[0], top[1], 12, 0, Math.PI * 2); ctx.fill();
      // heading arrow (screen-space, follows the map's yaw)
      if (!lost && a.trk != null) {
        const ang = (a.trk * Math.PI / 180) - c.yaw;
        ctx.save(); ctx.translate(top[0], top[1]); ctx.rotate(ang);
        ctx.beginPath(); ctx.moveTo(0, -7); ctx.lineTo(4.6, 5); ctx.lineTo(0, 2.6); ctx.lineTo(-4.6, 5); ctx.closePath();
        ctx.fillStyle = isSel ? TONE.desk : '#E9FFEF'; ctx.fill(); ctx.restore();
      } else {
        ctx.beginPath(); ctx.arc(top[0], top[1], 3.6, 0, Math.PI * 2); ctx.fillStyle = col; ctx.fill();
        if (lost) { ctx.setLineDash([2, 2]); ctx.beginPath(); ctx.arc(top[0], top[1], 7, 0, Math.PI * 2); ctx.strokeStyle = col; ctx.lineWidth = 1; ctx.stroke(); ctx.setLineDash([]); }
      }
      if (isSel || c.zoom > 2.2) {
        const label = a.reg;
        ctx.font = '700 11px ui-monospace, SFMono-Regular, Menlo, monospace';
        const tw = ctx.measureText(label).width;
        ctx.fillStyle = 'rgba(8,14,24,0.82)'; roundRect(ctx, top[0] + 9, top[1] - 19, tw + 10, 17, 6); ctx.fill();
        ctx.fillStyle = isSel ? TONE.desk : '#DFFFE8'; ctx.fillText(label, top[0] + 14, top[1] - 10);
      }
      hits.push({ x: top[0], y: top[1], r: 14, a });
    }
    s.hits = hits;
    s.dirty = false;
  };

  // ------------------------------------------------------------------ loop: draw on demand; pulse only when needed
  const needsPulse = () => !reduced() && itemsRef.current.air.some((x) => x.p.kind === 'air');
  const kick = () => {
    const s = st.current;
    if (s.raf || !s.visible) return;
    s.raf = requestAnimationFrame(tick);
  };
  const tick = (t) => {
    const s = st.current; s.raf = 0;
    let more = false;
    if (anim.current) {
      const a = anim.current, k = Math.min(1, (t - a.t0) / a.ms), e = 1 - Math.pow(1 - k, 3);
      for (const key of Object.keys(a.to)) cam.current[key] = a.from[key] + (a.to[key] - a.from[key]) * e;
      if (k >= 1) anim.current = null; else more = true;
      s.dirty = true;
    }
    const pulsing = needsPulse() && document.visibilityState === 'visible';
    if (s.dirty || (pulsing && t - s.last > 33)) { draw(t); s.last = t; }
    if ((more || pulsing) && s.visible) s.raf = requestAnimationFrame(tick);
  };
  const glide = (to, ms = 900) => {
    if (reduced()) { Object.assign(cam.current, to); st.current.dirty = true; kick(); return; }
    anim.current = { from: { ...cam.current }, to, t0: performance.now(), ms }; kick();
  };

  // ------------------------------------------------------------------ setup: size, data, visibility
  useEffect(() => {
    let live = true;
    const s = st.current;
    const resize = () => {
      const el = wrap.current; if (!el || !cv.current) return;
      const r = el.getBoundingClientRect();
      s.w = Math.max(200, r.width); s.h = Math.max(200, r.height); s.dpr = Math.min(2, window.devicePixelRatio || 1);
      cv.current.width = Math.round(s.w * s.dpr); cv.current.height = Math.round(s.h * s.dpr);
      s.dirty = true; kick();
    };
    const ro = new ResizeObserver(resize); ro.observe(wrap.current); resize();
    const io = new IntersectionObserver(([e]) => { s.visible = e.isIntersecting; if (s.visible) { s.dirty = true; kick(); } }); io.observe(wrap.current);
    const vis = () => { if (document.visibilityState === 'visible') { s.dirty = true; kick(); } };
    document.addEventListener('visibilitychange', vis);
    loadGeo().then((g) => {
      if (!live) return;
      s.geo = g; setReady(true);
      if (!reduced()) { cam.current = { x: 0, y: -3.2, zoom: 0.75, yaw: 0, pitch: 0.05 }; glide({ zoom: 0.9, yaw: -0.12, pitch: 0.82 }, 1500); }
      else { s.dirty = true; kick(); }
    });
    return () => { live = false; ro.disconnect(); io.disconnect(); document.removeEventListener('visibilitychange', vis); cancelAnimationFrame(s.raf); s.raf = 0; };
  }, []); // eslint-disable-line react-hooks/exhaustive-deps

  // fly to a place (an aircraft picked in the list, or a pickup city)
  useEffect(() => {
    if (!focus || focus.lat == null) return;
    const [x, y] = W(focus.lon, focus.lat);
    glide({ x, y: y - 0.4, zoom: Math.max(cam.current.zoom, focus.zoom || 2.4) }, 900);
  }, [focus?.key]); // eslint-disable-line react-hooks/exhaustive-deps

  // ------------------------------------------------------------------ gestures
  useEffect(() => {
    const el = cv.current, s = st.current, pts = new Map();
    let drag = null, moved = false;
    const pos = (e) => { const r = el.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };
    const panBy = (dx, dy) => {
      const c = cam.current, k = baseScale() * c.zoom, cp = Math.max(0.35, Math.cos(c.pitch));
      const wx = -dx / k, wy = dy / (k * cp);
      const cy = Math.cos(-c.yaw), sy = Math.sin(-c.yaw);
      c.x += wx * cy - wy * sy; c.y += wx * sy + wy * cy;
      c.x = Math.max(-18, Math.min(18, c.x)); c.y = Math.max(-20, Math.min(18, c.y));
    };
    const zoomTo = (z) => { cam.current.zoom = Math.max(0.6, Math.min(9, z)); };
    const down = (e) => {
      el.setPointerCapture?.(e.pointerId); pts.set(e.pointerId, pos(e)); moved = false; anim.current = null;
      drag = { rotate: e.button === 2 || e.shiftKey || e.ctrlKey, start: pos(e) };
      if (pts.size === 2) { const [a, b] = [...pts.values()]; drag.pinch = { d: Math.hypot(a[0] - b[0], a[1] - b[1]), ang: Math.atan2(b[1] - a[1], b[0] - a[0]), my: (a[1] + b[1]) / 2, zoom: cam.current.zoom, yaw: cam.current.yaw, pitch: cam.current.pitch }; }
    };
    const move = (e) => {
      const p = pos(e);
      if (!pts.has(e.pointerId)) { hover(p); return; }
      const prev = pts.get(e.pointerId); pts.set(e.pointerId, p);
      if (Math.hypot(p[0] - drag.start[0], p[1] - drag.start[1]) > 4) moved = true;
      if (pts.size === 2 && drag.pinch) {
        const [a, b] = [...pts.values()], q = drag.pinch;
        zoomTo(q.zoom * Math.hypot(a[0] - b[0], a[1] - b[1]) / Math.max(20, q.d));
        cam.current.yaw = q.yaw + (Math.atan2(b[1] - a[1], b[0] - a[0]) - q.ang);
        cam.current.pitch = Math.max(0, Math.min(1.12, q.pitch - ((a[1] + b[1]) / 2 - q.my) / 220));
      } else if (drag.rotate) {
        cam.current.yaw += (p[0] - prev[0]) / 220;
        cam.current.pitch = Math.max(0, Math.min(1.12, cam.current.pitch - (p[1] - prev[1]) / 220));
      } else panBy(p[0] - prev[0], p[1] - prev[1]);
      s.dirty = true; kick();
    };
    const up = (e) => {
      const p = pos(e); pts.delete(e.pointerId);
      if (!moved && pts.size === 0) click(p);
      if (pts.size === 0) drag = null;
    };
    const wheel = (e) => { e.preventDefault(); anim.current = null; zoomTo(cam.current.zoom * Math.exp(-e.deltaY * 0.0016)); s.dirty = true; kick(); };
    const ctxm = (e) => e.preventDefault();
    const hit = (p) => {
      let best = null, bd = Infinity;
      for (const h of s.hits) { const d = Math.hypot(h.x - p[0], h.y - p[1]); if (d < h.r && d < bd) { best = h; bd = d; } }
      return best;
    };
    const click = (p) => {
      const h = hit(p);
      if (h?.a) onSelectRef.current?.(h.a.id);
      else if (h?.group) { if (h.group.list.length === 1) onSelectRef.current?.(h.group.list[0].id); else onPlaceRef.current?.(h.group); }
    };
    const hover = (p) => {
      const h = hit(p), t = tip.current; if (!t) return;
      el.style.cursor = h ? 'pointer' : 'grab';
      if (!h) { t.style.opacity = '0'; return; }
      t.textContent = h.a ? `${h.a.reg} · ${h.a.model}` : h.group.list.length === 1 ? `${h.group.list[0].reg} · ${h.group.list[0].model}`
        : `${h.group.key} · ${h.group.list.length} aircraft`;
      t.style.transform = `translate(${Math.round(p[0] + 14)}px, ${Math.round(p[1] - 30)}px)`; t.style.opacity = '1';
    };
    const leave = () => { if (tip.current) tip.current.style.opacity = '0'; };
    el.addEventListener('pointerdown', down); el.addEventListener('pointermove', move); el.addEventListener('pointerup', up);
    el.addEventListener('pointercancel', up); el.addEventListener('pointerleave', leave); el.addEventListener('wheel', wheel, { passive: false });
    el.addEventListener('contextmenu', ctxm);
    return () => {
      el.removeEventListener('pointerdown', down); el.removeEventListener('pointermove', move); el.removeEventListener('pointerup', up);
      el.removeEventListener('pointercancel', up); el.removeEventListener('pointerleave', leave); el.removeEventListener('wheel', wheel); el.removeEventListener('contextmenu', ctxm);
    };
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  const onSelectRef = useRef(onSelect); onSelectRef.current = onSelect;
  const onPlaceRef = useRef(onPlace); onPlaceRef.current = onPlace;

  const zoomBtn = (f) => glide({ zoom: Math.max(0.6, Math.min(9, cam.current.zoom * f)) }, 300);
  const toggle3d = () => { const next = !is3d; setIs3d(next); glide({ pitch: next ? 0.82 : 0, yaw: next ? -0.12 : 0 }, 700); };
  const fit = () => glide({ x: 0, y: -3.2, zoom: 0.9, yaw: is3d ? -0.12 : 0, pitch: is3d ? 0.82 : 0 }, 800);

  return (
    <div ref={wrap} className={`fl-map ${className}`}>
      <canvas ref={cv} className="fl-map-canvas" style={{ touchAction: 'none' }} aria-label="Map of India with aircraft positions" role="img" />
      <div ref={tip} className="fl-map-tip" aria-hidden="true" />
      {!ready && <div className="fl-map-loading"><span className="fl-shimmer" />Drawing India…</div>}
      <div className="fl-map-ctrls">
        <button type="button" onClick={() => zoomBtn(1.5)} aria-label="Zoom in"><Icon name="plus" size={16} /></button>
        <button type="button" onClick={() => zoomBtn(1 / 1.5)} aria-label="Zoom out"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round"><path d="M5 12h14" /></svg></button>
        <button type="button" onClick={toggle3d} aria-label={is3d ? 'Flat view' : '3D view'} className="fl-map-3d">{is3d ? '2D' : '3D'}</button>
        <button type="button" onClick={fit} aria-label="Show all of India"><Icon name="map" size={16} /></button>
      </div>
      <div className="fl-map-legend" aria-hidden="true">
        <span><i style={{ background: TONE.air }} />Flying</span><span><i style={{ background: TONE.ground }} />Parked</span>
        <span><i style={{ background: TONE.lost }} />Last seen flying</span><span><i style={{ background: '#AEAEB2' }} />Base</span>
        <span><i style={{ background: TONE.desk }} />Confirmed</span>
      </div>
    </div>
  );
}

function roundRect(ctx, x, y, w, h, r) {
  ctx.beginPath(); ctx.moveTo(x + r, y); ctx.arcTo(x + w, y, x + w, y + h, r); ctx.arcTo(x + w, y + h, x, y + h, r);
  ctx.arcTo(x, y + h, x, y, r); ctx.arcTo(x, y, x + w, y, r); ctx.closePath();
}
