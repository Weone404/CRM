-- 174: Website > Pages & content. Per-page review sign-off (English and Hindi), the page list a website publishes
-- (content-index.json, saved by the crm-website "content" job), declines, content gaps, all-pages index status and the
-- daily enquiry-form check. Websites read their sign-offs through pub_web_reviews (anon), which returns only
-- path, language, reviewer and date.

ALTER TABLE public.web_site ADD COLUMN IF NOT EXISTS form_check_url text;

CREATE TABLE IF NOT EXISTS public.web_reviewer (
  site_id uuid NOT NULL REFERENCES public.web_site(id) ON DELETE CASCADE,
  slug text NOT NULL CHECK (slug ~ '^[a-z0-9-]{2,60}$'),
  name text NOT NULL,
  sort int NOT NULL DEFAULT 0,
  PRIMARY KEY (site_id, slug)
);

CREATE TABLE IF NOT EXISTS public.web_review (
  site_id uuid NOT NULL REFERENCES public.web_site(id) ON DELETE CASCADE,
  path text NOT NULL CHECK (path ~ '^/[A-Za-z0-9/_-]*$' AND length(path) <= 300),
  lang text NOT NULL CHECK (lang IN ('en', 'hi')),
  reviewer_slug text NOT NULL,
  reviewed_by uuid,
  reviewed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (site_id, path, lang),
  FOREIGN KEY (site_id, reviewer_slug) REFERENCES public.web_reviewer(site_id, slug) ON DELETE CASCADE
);

ALTER TABLE public.web_reviewer ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.web_review ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.web_reviewer, public.web_review FROM anon, authenticated;

-- ------------------------------------------------------------------ public read for the websites
CREATE OR REPLACE FUNCTION public.pub_web_reviews(p_host text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('path', r.path, 'lang', r.lang, 'reviewer', r.reviewer_slug, 'at', r.reviewed_at) ORDER BY r.path, r.lang), '[]')
  FROM public.web_review r JOIN public.web_site s ON s.id = r.site_id
  WHERE regexp_replace(lower(split_part(regexp_replace(coalesce(s.url, ''), '^https?://', ''), '/', 1)), '^www\.', '')
      = regexp_replace(lower(coalesce(p_host, '')), '^www\.', '')
$$;
REVOKE ALL ON FUNCTION public.pub_web_reviews(text) FROM public;
GRANT EXECUTE ON FUNCTION public.pub_web_reviews(text) TO anon, authenticated;

-- ------------------------------------------------------------------ CRM: mark / unmark reviewed
CREATE OR REPLACE FUNCTION public.api_web_review_mark(p_site uuid, p_path text, p_lang text, p_reviewer text, p_on boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_site uuid := crm_private.web_site_id(p_site);
BEGIN
  IF NOT crm_private.web_can_run() THEN RAISE EXCEPTION 'Only Admin or approvers can mark pages reviewed' USING ERRCODE = 'PT403'; END IF;
  IF p_lang NOT IN ('en', 'hi') THEN RAISE EXCEPTION 'Language must be en or hi' USING ERRCODE = 'PT422'; END IF;
  IF coalesce(p_on, true) THEN
    IF NOT EXISTS (SELECT 1 FROM public.web_reviewer w WHERE w.site_id = v_site AND w.slug = p_reviewer) THEN
      RAISE EXCEPTION 'Choose who reviewed the page' USING ERRCODE = 'PT422'; END IF;
    INSERT INTO public.web_review (site_id, path, lang, reviewer_slug, reviewed_by, reviewed_at)
    VALUES (v_site, p_path, p_lang, p_reviewer, auth.uid(), now())
    ON CONFLICT (site_id, path, lang) DO UPDATE SET reviewer_slug = EXCLUDED.reviewer_slug, reviewed_by = EXCLUDED.reviewed_by, reviewed_at = now();
  ELSE
    DELETE FROM public.web_review r WHERE r.site_id = v_site AND r.path = p_path AND r.lang = p_lang;
  END IF;
  RETURN jsonb_build_object('ok', true);
END $$;
REVOKE ALL ON FUNCTION public.api_web_review_mark(uuid, text, text, text, boolean) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.api_web_review_mark(uuid, text, text, text, boolean) TO authenticated;

-- ------------------------------------------------------------------ CRM: form check address
CREATE OR REPLACE FUNCTION public.api_web_form_check_save(p_site uuid, p_url text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT crm_private.web_can_run() THEN RAISE EXCEPTION 'Only Admin or approvers can change this' USING ERRCODE = 'PT403'; END IF;
  IF nullif(trim(p_url), '') IS NOT NULL AND p_url !~ '^https://[^ ]+$' THEN RAISE EXCEPTION 'Use a full https:// address' USING ERRCODE = 'PT422'; END IF;
  UPDATE public.web_site SET form_check_url = nullif(trim(p_url), ''), updated_at = now() WHERE id = crm_private.web_site_id(p_site);
END $$;
REVOKE ALL ON FUNCTION public.api_web_form_check_save(uuid, text) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.api_web_form_check_save(uuid, text) TO authenticated;

-- ------------------------------------------------------------------ CRM: everything the Pages & content tab shows
CREATE OR REPLACE FUNCTION public.api_web_content(p_site uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_site uuid := crm_private.web_site_id(p_site); v_base text; v_out jsonb;
BEGIN
  IF NOT crm_private.web_can_view() THEN RAISE EXCEPTION 'You do not have access to the Website section' USING ERRCODE = 'PT403'; END IF;
  SELECT regexp_replace(coalesce(s.url, ''), '/+$', '') INTO v_base FROM public.web_site s WHERE s.id = v_site;
  WITH ci AS (SELECT c.data, c.at FROM public.web_check c WHERE c.site_id = v_site AND c.key = 'content_index'),
  items AS (SELECT x FROM ci, jsonb_array_elements(coalesce(ci.data->'pages', '[]')) x),
  gp AS (SELECT regexp_replace(regexp_replace(r.k1, '^https?://[^/]+', ''), '(.)/$', '\1') path, r.win, r.m
         FROM public.web_row r WHERE r.site_id = v_site AND r.src = 'gsc' AND r.kind = 'page' AND r.k1 ~* ('^https?://(www\.)?' || regexp_replace(regexp_replace(v_base, '^https?://(www\.)?', ''), '\.', '\.', 'g'))),
  g AS (SELECT path, sum((m->>'clicks')::numeric) FILTER (WHERE win = 'cur') cl, sum((m->>'impressions')::numeric) FILTER (WHERE win = 'cur') im,
               min((m->>'position')::numeric) FILTER (WHERE win = 'cur') po,
               sum((m->>'clicks')::numeric) FILTER (WHERE win = 'prev') pcl, sum((m->>'impressions')::numeric) FILTER (WHERE win = 'prev') pim
        FROM gp GROUP BY path),
  ins AS (SELECT regexp_replace(regexp_replace(substr(c.key, 9), '^https?://[^/]+', ''), '(.)/$', '\1') path, c.data, c.at FROM public.web_check c WHERE c.site_id = v_site AND c.key LIKE 'inspect:%'),
  pages AS (
    SELECT jsonb_build_object(
      'path', i.x->>'path', 'title', i.x->>'title', 'area', i.x->>'area', 'type', i.x->>'type', 'updated', i.x->>'updated',
      'advocate', i.x->>'advocate', 'hi_path', i.x->>'hi_path',
      'en_review', (SELECT jsonb_build_object('by', r.reviewer_slug, 'at', r.reviewed_at) FROM public.web_review r WHERE r.site_id = v_site AND r.path = i.x->>'path' AND r.lang = 'en'),
      'hi_review', (SELECT jsonb_build_object('by', r.reviewer_slug, 'at', r.reviewed_at) FROM public.web_review r WHERE r.site_id = v_site AND r.path = i.x->>'path' AND r.lang = 'hi'),
      'clicks', g.cl, 'impressions', g.im, 'position', g.po, 'prev_clicks', g.pcl, 'prev_impressions', g.pim,
      'index', (SELECT jsonb_build_object('verdict', s.data->>'verdict', 'coverage', s.data->>'coverage', 'last_crawl', s.data->>'last_crawl', 'link', s.data->>'link', 'at', s.at) FROM ins s WHERE s.path = i.x->>'path' LIMIT 1)
    ) j FROM items i LEFT JOIN g ON g.path = i.x->>'path')
  SELECT jsonb_build_object(
    'index_at', (SELECT at FROM ci),
    'reviewers', coalesce((SELECT jsonb_agg(jsonb_build_object('slug', w.slug, 'name', w.name) ORDER BY w.sort, w.name) FROM public.web_reviewer w WHERE w.site_id = v_site), '[]'),
    'pages', coalesce((SELECT jsonb_agg(j ORDER BY j->>'type', j->>'area', j->>'path') FROM pages), '[]'),
    -- pages losing Google traffic: clicks down 30%+ (from 5+) or impressions down 40%+ (from 100+), 28 days vs the 28 before
    'declines', coalesce((SELECT jsonb_agg(jsonb_build_object('path', path, 'clicks', coalesce(cl, 0), 'prev_clicks', pcl, 'impressions', coalesce(im, 0), 'prev_impressions', pim) ORDER BY coalesce(pim, 0) DESC)
      FROM g WHERE (pcl >= 5 AND coalesce(cl, 0) <= pcl * 0.7) OR (pim >= 100 AND coalesce(im, 0) <= pim * 0.6)), '[]'),
    -- searches the site is shown for but has no page that really answers: position 20+ with 20+ impressions, or questions past position 10
    'gaps', coalesce((SELECT jsonb_agg(jsonb_build_object('query', q.query, 'impressions', q.impressions, 'position', round(q.pos, 1), 'question', q.question) ORDER BY q.impressions DESC)
      FROM (SELECT * FROM crm_private.web_queries(v_site) q WHERE NOT q.brand AND ((q.pos > 20 AND q.impressions >= 20) OR (q.question AND q.pos > 10 AND q.impressions >= 10)) ORDER BY q.impressions DESC LIMIT 60) q), '[]'),
    'index_summary', (SELECT jsonb_build_object('checked', count(*), 'indexed', count(*) FILTER (WHERE data->>'verdict' = 'PASS'),
        'problems', coalesce(jsonb_agg(jsonb_build_object('path', path, 'coverage', data->>'coverage', 'verdict', data->>'verdict', 'link', data->>'link') ORDER BY path) FILTER (WHERE data->>'verdict' IS DISTINCT FROM 'PASS'), '[]'),
        'oldest', min(at)) FROM ins),
    'form', (SELECT jsonb_build_object('url', s.form_check_url, 'result', (SELECT c.data || jsonb_build_object('at', c.at) FROM public.web_check c WHERE c.site_id = v_site AND c.key = 'form_check')) FROM public.web_site s WHERE s.id = v_site)
  ) INTO v_out;
  RETURN v_out;
END $$;
REVOKE ALL ON FUNCTION public.api_web_content(uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.api_web_content(uuid) TO authenticated;

-- ------------------------------------------------------------------ edge: which pages to inspect next (all pages, oldest check first)
CREATE OR REPLACE FUNCTION public.svc_web_inspect_queue(p_site uuid, p_limit int DEFAULT 120)
RETURNS text[] LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT coalesce(array_agg(u ORDER BY last_at NULLS FIRST, u), '{}') FROM (
    SELECT p.url u, (SELECT c.at FROM public.web_check c WHERE c.site_id = p.site_id AND c.key = 'inspect:' || p.url) last_at
    FROM public.web_page p WHERE p.site_id = crm_private.web_site_id(p_site) AND coalesce(p.status, 0) = 200 AND NOT coalesce(p.noindex, false)
    ORDER BY 2 NULLS FIRST, 1 LIMIT greatest(1, least(coalesce(p_limit, 120), 500))) z
$$;
CREATE OR REPLACE FUNCTION public.svc_web_inspect_keep(p_site uuid)
RETURNS text[] LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT coalesce(array_agg('inspect:' || p.url), '{}') FROM public.web_page p WHERE p.site_id = crm_private.web_site_id(p_site)
$$;
CREATE OR REPLACE FUNCTION public.svc_web_form_url(p_site uuid)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT s.form_check_url FROM public.web_site s WHERE s.id = crm_private.web_site_id(p_site)
$$;
REVOKE ALL ON FUNCTION public.svc_web_inspect_queue(uuid, int), public.svc_web_inspect_keep(uuid), public.svc_web_form_url(uuid) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.svc_web_inspect_queue(uuid, int), public.svc_web_inspect_keep(uuid), public.svc_web_form_url(uuid) TO service_role;

-- ------------------------------------------------------------------ Legal Group: its advocates as reviewers, and its form check
INSERT INTO public.web_reviewer (site_id, slug, name, sort)
SELECT s.id, v.slug, v.name, v.sort FROM public.web_site s
CROSS JOIN (VALUES ('rajbir-singh-rana', 'Senior Adv. Rajbir Singh Rana', 1), ('ravinder-tomar', 'Sr. Adv. Ravinder Tomar', 2), ('nitin-rana', 'Adv. Nitin Rana', 3),
  ('rakesh-kumar', 'Adv. Rakesh Kumar', 4), ('nikhil-tomar', 'Adv. Nikhil Tomar', 5), ('meenu-kumari', 'Adv. Meenu Kumari', 6)) v(slug, name, sort)
WHERE s.url ILIKE '%legalgroup.in%'
ON CONFLICT DO NOTHING;
UPDATE public.web_site SET form_check_url = 'https://www.legalgroup.in/api/enquiry?health=1' WHERE url ILIKE '%legalgroup.in%' AND form_check_url IS NULL;

-- Nightly at 23:30 UTC (5:00 AM IST), after the site scan: page list, all-pages index check, enquiry-form check.
SELECT cron.schedule('crm-web-pages', '30 23 * * *', $$SELECT net.http_post(url := 'https://syytqcadmtgowckdnbqh.supabase.co/functions/v1/crm-website-pages',
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-token', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'crm_cron_token')), body := jsonb_build_object('jobs', jsonb_build_array('content', 'index', 'form'), 'site', s.id), timeout_milliseconds := 150000)
      FROM public.web_site s WHERE s.url IS NOT NULL$$);
