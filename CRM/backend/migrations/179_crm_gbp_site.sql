-- 179 Google > Websites > <site> > Business Profile.
-- Each website gets its own Business Profile tab. It stays LOCKED (only the connect checklist shows) until every step is done:
-- OAuth client saved, a Google login signed in, Google's approval of the project (quota above 0), this website's profile
-- linked and tracked, and the first numbers collected.
-- Adds: the link between a website and its profile(s), one-click "Sign in with Google" (state rows for the crm-gbp-oauth
-- Edge Function), and api_gbp_site: numbers, drop alerts, post rhythm, search words the profile does not cover yet, and the
-- core details (name, category, address, phone) shown read-only. Nothing in the CRM can change those core details.
-- Additive only: no existing table, column or function is changed. Safe to run more than once.

-- ---------------------------------------------------------------- tables
CREATE TABLE IF NOT EXISTS public.gbp_site_link (
  site_id uuid NOT NULL REFERENCES public.web_site(id) ON DELETE CASCADE,
  location_id uuid NOT NULL REFERENCES public.gbp_location(id) ON DELETE CASCADE,
  created_by uuid, created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (site_id, location_id));
CREATE INDEX IF NOT EXISTS idx_gbp_site_link_loc ON public.gbp_site_link (location_id);
CREATE TABLE IF NOT EXISTS public.gbp_oauth_state (
  state text PRIMARY KEY CHECK (state ~ '^[0-9a-f]{64}$'),
  site_id uuid REFERENCES public.web_site(id) ON DELETE SET NULL,
  label text NOT NULL, origin text NOT NULL,
  created_by uuid, created_at timestamptz NOT NULL DEFAULT now(), used_at timestamptz, connection_id uuid);
ALTER TABLE public.gbp_site_link ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.gbp_oauth_state ENABLE ROW LEVEL SECURITY;

-- ---------------------------------------------------------------- helpers
CREATE OR REPLACE FUNCTION crm_private.gbp_host(p_url text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT NULLIF(regexp_replace(lower(split_part(regexp_replace(coalesce(p_url, ''), '^[a-zA-Z]+://', ''), '/', 1)), '^www\.', ''), '')
$$;

CREATE OR REPLACE FUNCTION crm_private.gbp_origin_ok(p_origin text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT coalesce(p_origin, '') IN ('https://crm.weoneaviation.in', 'https://crm-pi-self.vercel.app', 'http://localhost:5173')
      OR coalesce(p_origin, '') ~ '^https://crm-[a-z0-9-]+-weone404\.vercel\.app$'
$$;

-- ---------------------------------------------------------------- sign in with Google (crm-gbp-oauth Edge Function)
-- Step 1, as the signed-in Admin: a one-time state for Google's sign-in page. Valid 20 minutes, used once.
CREATE OR REPLACE FUNCTION public.api_gbp_oauth_start(p_site uuid DEFAULT NULL, p_label text DEFAULT NULL, p_origin text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE st text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''); lab text; nm text;
BEGIN
  IF NOT crm_private.is_admin() THEN RAISE EXCEPTION 'Only Admin can connect a Google login' USING ERRCODE = 'PT403'; END IF;
  IF NOT crm_private.gbp_origin_ok(p_origin) THEN RAISE EXCEPTION 'Open the CRM from its own address to connect Google' USING ERRCODE = 'PT422'; END IF;
  IF NOT (EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'ads_google_ads_client_id') AND EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'ads_google_ads_client_secret')) THEN
    RAISE EXCEPTION 'Save the Google OAuth client under Connections & keys first' USING ERRCODE = 'PT422'; END IF;
  IF p_site IS NOT NULL THEN SELECT name INTO nm FROM public.web_site WHERE id = p_site; END IF;
  lab := left(btrim(coalesce(NULLIF(btrim(p_label), ''), nm, 'Google login')), 60);
  IF length(lab) < 2 OR lab ~ '[<>]' THEN RAISE EXCEPTION 'Give this login a name of 2 to 60 characters' USING ERRCODE = 'PT422'; END IF;
  DELETE FROM public.gbp_oauth_state WHERE created_at < now() - interval '1 day';
  INSERT INTO public.gbp_oauth_state (state, site_id, label, origin, created_by) VALUES (st, CASE WHEN nm IS NOT NULL THEN p_site END, lab, p_origin, crm_private.current_employee_id());
  RETURN jsonb_build_object('state', st);
END $$;

-- Step 2, service role only: the OAuth client, to build Google's sign-in address and swap the code for a token.
CREATE OR REPLACE FUNCTION public.svc_gbp_oauth_client() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object(
    'client_id', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'ads_google_ads_client_id'),
    'client_secret', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'ads_google_ads_client_secret'))
$$;

-- Step 3, service role only: Google sent the person back. The state must be fresh and unused; it is used up here.
CREATE OR REPLACE FUNCTION public.svc_gbp_oauth_take(p_state text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r public.gbp_oauth_state;
BEGIN
  UPDATE public.gbp_oauth_state SET used_at = now()
   WHERE state = coalesce(p_state, '') AND used_at IS NULL AND created_at > now() - interval '20 minutes' RETURNING * INTO r;
  IF NOT FOUND THEN RETURN NULL; END IF;
  RETURN jsonb_build_object('site_id', r.site_id, 'label', r.label, 'origin', r.origin);
END $$;

-- Step 4, service role only: keep the refresh token in Vault. The same Google user signing in again replaces its token
-- (a login with the same email, else the same name); otherwise a new login is added.
CREATE OR REPLACE FUNCTION public.svc_gbp_oauth_save(p_state text, p_refresh_token text, p_email text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r public.gbp_oauth_state; tok text := btrim(coalesce(p_refresh_token, '')); em text := NULLIF(lower(btrim(coalesce(p_email, ''))), '');
        cid uuid; sid uuid; lab text; nm text;
BEGIN
  SELECT * INTO r FROM public.gbp_oauth_state WHERE state = coalesce(p_state, '') AND used_at IS NOT NULL AND connection_id IS NULL AND used_at > now() - interval '20 minutes';
  IF NOT FOUND THEN RAISE EXCEPTION 'This sign-in has expired. Start again from the CRM.'; END IF;
  IF tok !~ '^1//[A-Za-z0-9_-]+$' OR length(tok) NOT BETWEEN 33 AND 512 THEN RAISE EXCEPTION 'Google did not return a usable refresh token'; END IF;
  IF em IS NOT NULL AND em !~ '^[^@\s<>]+@[^@\s<>]+$' THEN em := NULL; END IF;
  SELECT id INTO cid FROM public.gbp_connection WHERE em IS NOT NULL AND lower(email) = em ORDER BY created_at LIMIT 1;
  IF cid IS NULL THEN SELECT id INTO cid FROM public.gbp_connection WHERE lower(label) = lower(r.label) LIMIT 1; END IF;
  IF cid IS NULL THEN
    IF (SELECT count(*) FROM public.gbp_connection) >= 20 THEN RAISE EXCEPTION 'At most 20 Google logins; remove one first'; END IF;
    lab := r.label;
    INSERT INTO public.gbp_connection (label, email, created_by) VALUES (lab, em, r.created_by) RETURNING id INTO cid;
  ELSE
    UPDATE public.gbp_connection SET status = 'new', error = NULL, email = coalesce(em, email) WHERE id = cid RETURNING label INTO lab;
  END IF;
  nm := crm_private.gbp_secret_name(cid);
  SELECT id INTO sid FROM vault.secrets WHERE name = nm;
  IF sid IS NULL THEN PERFORM vault.create_secret(tok, nm, 'CRM Google My Business: refresh token for "' || lab || '"'); ELSE PERFORM vault.update_secret(sid, tok); END IF;
  UPDATE public.gbp_oauth_state SET connection_id = cid WHERE state = r.state;
  IF to_regclass('public.audit_log') IS NOT NULL THEN
    EXECUTE 'INSERT INTO public.audit_log (actor, action, entity, payload) VALUES ($1, ''gbp_connection_signed_in'', ''google_business'', $2)'
      USING r.created_by, jsonb_build_object('id', cid, 'label', lab, 'site', r.site_id);
  END IF;
  RETURN jsonb_build_object('connection_id', cid, 'site_id', r.site_id, 'origin', r.origin);
END $$;

-- ---------------------------------------------------------------- link a website to its profile
-- Linking also starts collecting the profile (tracked). Unlinking keeps what was collected and leaves tracking alone.
CREATE OR REPLACE FUNCTION public.api_gbp_site_link(p_site uuid, p_location uuid, p_on boolean DEFAULT true) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT crm_private.gbp_can_run() THEN RAISE EXCEPTION 'Only Admin or approvers can link a Business Profile' USING ERRCODE = 'PT403'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.web_site WHERE id = p_site) THEN RAISE EXCEPTION 'That website no longer exists' USING ERRCODE = 'PT404'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.gbp_location WHERE id = p_location) THEN RAISE EXCEPTION 'That Business Profile no longer exists' USING ERRCODE = 'PT404'; END IF;
  IF coalesce(p_on, true) THEN
    INSERT INTO public.gbp_site_link (site_id, location_id, created_by) VALUES (p_site, p_location, crm_private.current_employee_id()) ON CONFLICT DO NOTHING;
    UPDATE public.gbp_location SET tracked = true WHERE id = p_location AND NOT tracked;
  ELSE
    DELETE FROM public.gbp_site_link WHERE site_id = p_site AND location_id = p_location;
  END IF;
  IF to_regclass('public.audit_log') IS NOT NULL THEN
    EXECUTE 'INSERT INTO public.audit_log (actor, action, entity, payload) VALUES ($1, $2, ''google_business'', $3)'
      USING crm_private.current_employee_id(), CASE WHEN coalesce(p_on, true) THEN 'gbp_site_linked' ELSE 'gbp_site_unlinked' END,
            jsonb_build_object('site', p_site, 'location', p_location);
  END IF;
  RETURN jsonb_build_object('linked', coalesce(p_on, true));
END $$;

-- ---------------------------------------------------------------- the website's Business Profile tab
CREATE OR REPLACE FUNCTION public.api_gbp_site(p_site uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.web_site; acc jsonb; ids uuid[]; linked int; d1 date; d0 date; p1 date; p0 date; w1 date; w0 date; b1 date; b0 date; km date;
        has_client boolean; n_conn int; n_ok int; waiting boolean; errs jsonb; steps jsonb; unlocked boolean; corpus text;
BEGIN
  acc := public.api_gbp_access();
  IF NOT coalesce((acc->>'can_view')::boolean, false) THEN RETURN jsonb_build_object('access', acc, 'denied', true); END IF;
  SELECT * INTO s FROM public.web_site WHERE id = p_site;
  IF NOT FOUND THEN SELECT * INTO s FROM public.web_site ORDER BY is_primary DESC, sort LIMIT 1; END IF;
  IF s.id IS NULL THEN RAISE EXCEPTION 'No website yet' USING ERRCODE = 'PT404'; END IF;

  SELECT coalesce(array_agg(l.id), '{}'), count(*) INTO ids, linked
    FROM public.gbp_site_link k JOIN public.gbp_location l ON l.id = k.location_id WHERE k.site_id = s.id AND l.tracked;
  has_client := EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'ads_google_ads_client_id') AND EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'ads_google_ads_client_secret');
  SELECT count(*), count(*) FILTER (WHERE status = 'connected'), bool_or(status = 'waiting_google'),
         jsonb_agg(jsonb_build_object('label', label, 'status', status, 'error', error)) FILTER (WHERE status IN ('needs_signin', 'api_off', 'no_access', 'error'))
    INTO n_conn, n_ok, waiting, errs FROM public.gbp_connection;
  SELECT max(day) INTO d1 FROM public.gbp_metric_daily WHERE location_id = ANY (ids) AND value > 0;

  steps := jsonb_build_array(
    jsonb_build_object('key', 'client', 'done', has_client),
    jsonb_build_object('key', 'signin', 'done', n_conn > 0),
    jsonb_build_object('key', 'approval', 'done', n_ok > 0, 'wait', n_ok = 0 AND coalesce(waiting, false), 'errors', coalesce(errs, '[]')),
    jsonb_build_object('key', 'link', 'done', linked > 0),
    jsonb_build_object('key', 'data', 'done', d1 IS NOT NULL));
  unlocked := has_client AND n_conn > 0 AND n_ok > 0 AND linked > 0 AND d1 IS NOT NULL;

  IF NOT unlocked THEN
    RETURN jsonb_build_object('access', acc, 'site', jsonb_build_object('id', s.id, 'name', s.name, 'url', s.url), 'unlocked', false, 'steps', steps,
      'linked', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'title', coalesce(l.title, l.name), 'address', l.address, 'tracked', l.tracked) ORDER BY l.title), '[]')
                   FROM public.gbp_site_link k JOIN public.gbp_location l ON l.id = k.location_id WHERE k.site_id = s.id),
      'choices', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'title', coalesce(l.title, l.name), 'address', l.address, 'website', l.website,
                     'match', crm_private.gbp_host(l.website) IS NOT NULL AND crm_private.gbp_host(l.website) = crm_private.gbp_host(s.url))
                   ORDER BY (crm_private.gbp_host(l.website) = crm_private.gbp_host(s.url)) DESC NULLS LAST, l.title), '[]')
                    FROM public.gbp_location l WHERE NOT EXISTS (SELECT 1 FROM public.gbp_site_link k WHERE k.site_id = s.id AND k.location_id = l.id)));
  END IF;

  d0 := d1 - 27; p1 := d0 - 1; p0 := p1 - 27;          -- 28 days and the 28 before
  w1 := d1; w0 := d1 - 6; b1 := w0 - 1; b0 := b1 - 27;   -- last 7 days against the 4 weeks before
  SELECT max(month) INTO km FROM public.gbp_keyword_monthly WHERE location_id = ANY (ids);
  SELECT lower(string_agg(coalesce(l.title, '') || ' ' || coalesce(l.category, '') || ' ' || coalesce(l.address, '') || ' ' || coalesce(l.details->>'description', '') || ' ' ||
           coalesce((SELECT string_agg(x, ' ') FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(l.details->'more_categories') = 'array' THEN l.details->'more_categories' ELSE '[]' END) x), '') || ' ' ||
           coalesce((SELECT string_agg(p.summary, ' ') FROM public.gbp_post p WHERE p.location_id = l.id AND p.created_at > now() - interval '180 days'), ''), ' '))
    INTO corpus FROM public.gbp_location l WHERE l.id = ANY (ids);

  RETURN jsonb_build_object('access', acc, 'site', jsonb_build_object('id', s.id, 'name', s.name, 'url', s.url), 'unlocked', true, 'steps', steps,
    'period', jsonb_build_object('from', d0, 'to', d1, 'prev_from', p0, 'prev_to', p1),
    'totals', crm_private.gbp_totals(ids, d0, d1),
    'prev', crm_private.gbp_totals(ids, p0, p1),
    'week', jsonb_build_object('from', w0, 'to', w1, 'cur', crm_private.gbp_totals(ids, w0, w1), 'base', crm_private.gbp_totals(ids, b0, b1)),
    'profiles', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'title', coalesce(l.title, l.name), 'category', l.category, 'address', l.address, 'phone', l.phone,
        'website', l.website, 'maps_uri', l.maps_uri, 'verified', l.verified, 'rating', l.rating, 'reviews_total', l.reviews_total,
        'open_status', l.details->>'open_status', 'google_updated', (l.details->>'google_updated')::boolean, 'can_post', (l.details->>'can_post')::boolean,
        'health', crm_private.gbp_health(l.id),
        'posts_28', (SELECT count(*) FROM public.gbp_post p WHERE p.location_id = l.id AND p.state = 'LIVE' AND p.created_at > now() - interval '28 days'),
        'last_post', (SELECT max(p.created_at) FROM public.gbp_post p WHERE p.location_id = l.id AND p.state = 'LIVE'),
        'queued', (SELECT count(*) FROM public.gbp_post_out o WHERE o.location_id = l.id AND o.status IN ('queued', 'sending'))) ORDER BY l.title), '[]')
      FROM public.gbp_location l WHERE l.id = ANY (ids)),
    'keywords_month', km,
    'gaps', (SELECT coalesce(jsonb_agg(to_jsonb(g) ORDER BY g.v DESC NULLS LAST, g.below DESC NULLS LAST, g.k), '[]') FROM (
        SELECT q.k, q.v, q.below FROM (
          SELECT c.keyword k, sum(c.impressions) v, max(c.below) FILTER (WHERE c.impressions IS NULL) below
            FROM public.gbp_keyword_monthly c WHERE c.location_id = ANY (ids) AND c.month = km GROUP BY c.keyword) q
         WHERE EXISTS (SELECT 1 FROM regexp_split_to_table(lower(q.k), '[^[:alnum:]]+') w
                        WHERE length(w) >= 3 AND w NOT IN ('near', 'the', 'and', 'for', 'best', 'top', 'with', 'from', 'nearby', 'shop', 'store', 'centre', 'center')
                          AND position(w IN coalesce(corpus, '')) = 0)
         ORDER BY q.v DESC NULLS LAST, q.below DESC NULLS LAST LIMIT 10) g),
    'recent_posts', (SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z.created_at DESC), '[]') FROM (
        SELECT p.location_id, p.state, left(p.summary, 300) summary, p.cta_type, p.search_url, p.created_at FROM public.gbp_post p
         WHERE p.location_id = ANY (ids) ORDER BY p.created_at DESC LIMIT 5) z),
    'reviews', jsonb_build_object(
      'new_28', (SELECT count(*) FROM public.gbp_review r WHERE r.location_id = ANY (ids) AND r.created_at::date BETWEEN d0 AND d1),
      'new_prev', (SELECT count(*) FROM public.gbp_review r WHERE r.location_id = ANY (ids) AND r.created_at::date BETWEEN p0 AND p1),
      'unreplied', (SELECT count(*) FROM public.gbp_review r WHERE r.location_id = ANY (ids) AND r.reply IS NULL),
      'low_28', (SELECT count(*) FROM public.gbp_review r WHERE r.location_id = ANY (ids) AND r.stars <= 3 AND r.created_at::date BETWEEN d0 AND d1)));
END $$;

-- ---------------------------------------------------------------- privileges
REVOKE ALL ON TABLE public.gbp_site_link, public.gbp_oauth_state FROM anon, authenticated;
REVOKE ALL ON FUNCTION crm_private.gbp_host(text), crm_private.gbp_origin_ok(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.api_gbp_oauth_start(uuid, text, text), public.api_gbp_site_link(uuid, uuid, boolean), public.api_gbp_site(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.api_gbp_oauth_start(uuid, text, text), public.api_gbp_site_link(uuid, uuid, boolean), public.api_gbp_site(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.svc_gbp_oauth_client(), public.svc_gbp_oauth_take(text), public.svc_gbp_oauth_save(text, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.svc_gbp_oauth_client(), public.svc_gbp_oauth_take(text), public.svc_gbp_oauth_save(text, text, text) TO service_role;
