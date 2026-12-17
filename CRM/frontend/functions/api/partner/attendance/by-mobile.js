// Cloudflare Pages Function. DGCA prep reads attendance through the CRM's own address
// (CRM_API_URL + /api/partner/attendance/by-mobile). Vercel did this with a rewrite in vercel.json;
// Cloudflare redirects cannot forward to another site, so this forwards the request as it came
// (method, headers incl. the partner token, query, body) to the Supabase function and returns its answer.
const TARGET = 'https://syytqcadmtgowckdnbqh.supabase.co/functions/v1/crm-attendance/partner/attendance/by-mobile';

export async function onRequest({ request }) {
  const { search } = new URL(request.url);
  return fetch(new Request(TARGET + search, request));
}
