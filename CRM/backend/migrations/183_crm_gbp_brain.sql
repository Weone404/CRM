-- 183 Business Profile brain: an orchestrator and a team of agents for the Business Profiles linked to the CRM's websites.
-- EVERYTHING SHIPS PAUSED: the master switch and every agent are OFF until an Admin turns them on in
-- Google > Websites > <site> > Business Profile > Agents. While off, the daily job does nothing at all.
-- The agents only read and propose. Nothing here edits the Business Profile on Google: name, category, address and phone stay
-- with the owner, Google's suggested edits are reviewed by the owner (Google's third-party policy), and posts are drafts only
-- (the profile's existing posting is not touched). The one action that reaches people is the review request on WhatsApp, and
-- only after an Admin approves it, once per student, with no reward, to every student alike.
-- Additive only. Safe to run more than once.

-- ---------------------------------------------------------------- tables
CREATE TABLE IF NOT EXISTS public.gbp_agent (
  key text PRIMARY KEY CHECK (key ~ '^[a-z_]{3,30}$'), name text NOT NULL, role text NOT NULL, sort int NOT NULL DEFAULT 0,
  enabled boolean NOT NULL DEFAULT false, every text NOT NULL DEFAULT 'daily' CHECK (every IN ('daily', 'weekly', 'monthly')),
  config jsonb NOT NULL DEFAULT '{}', last_run_at timestamptz, last_status text, last_summary text, runs int NOT NULL DEFAULT 0,
  updated_at timestamptz NOT NULL DEFAULT now(), updated_by uuid);
CREATE TABLE IF NOT EXISTS public.gbp_finding (
  id bigserial PRIMARY KEY, agent text NOT NULL, location_id uuid REFERENCES public.gbp_location(id) ON DELETE CASCADE,
  severity text NOT NULL DEFAULT 'info' CHECK (severity IN ('info', 'watch', 'act', 'good')),
  title text NOT NULL, detail text, data jsonb, day date NOT NULL DEFAULT current_date, created_at timestamptz NOT NULL DEFAULT now());
CREATE UNIQUE INDEX IF NOT EXISTS uq_gbp_finding_day ON public.gbp_finding (agent, coalesce(location_id, '00000000-0000-0000-0000-000000000000'::uuid), title, day);
CREATE TABLE IF NOT EXISTS public.gbp_action (
  id bigserial PRIMARY KEY, agent text NOT NULL, location_id uuid REFERENCES public.gbp_location(id) ON DELETE CASCADE,
  kind text NOT NULL, title text NOT NULL, detail text, payload jsonb NOT NULL DEFAULT '{}', score int NOT NULL DEFAULT 50,
  tier text NOT NULL DEFAULT 'approve' CHECK (tier IN ('approve', 'owner', 'info')),
  status text NOT NULL DEFAULT 'proposed' CHECK (status IN ('proposed', 'done', 'dismissed', 'blocked', 'expired')),
  policy jsonb, dedupe text, created_at timestamptz NOT NULL DEFAULT now(),
  decided_at timestamptz, decided_by uuid, result text);
CREATE UNIQUE INDEX IF NOT EXISTS uq_gbp_action_open ON public.gbp_action (dedupe) WHERE status IN ('proposed', 'blocked');
CREATE TABLE IF NOT EXISTS public.gbp_fact (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), location_id uuid REFERENCES public.gbp_location(id) ON DELETE CASCADE,
  key text, label text NOT NULL CHECK (length(btrim(label)) BETWEEN 2 AND 80), value text, sort int NOT NULL DEFAULT 100,
  updated_at timestamptz NOT NULL DEFAULT now(), updated_by uuid);
CREATE TABLE IF NOT EXISTS public.gbp_competitor (
  place_id text PRIMARY KEY, name text, address text, primary_type text, website text, maps_uri text,
  rating numeric(3,2), reviews int, query text, pinned boolean NOT NULL DEFAULT false, hidden boolean NOT NULL DEFAULT false,
  first_seen date NOT NULL DEFAULT current_date, last_seen date NOT NULL DEFAULT current_date);
CREATE TABLE IF NOT EXISTS public.gbp_competitor_snap (
  place_id text NOT NULL REFERENCES public.gbp_competitor(place_id) ON DELETE CASCADE, day date NOT NULL,
  rating numeric(3,2), reviews int, PRIMARY KEY (place_id, day));
CREATE TABLE IF NOT EXISTS public.gbp_research_page (
  url text PRIMARY KEY CHECK (url ~ '^https://'), title text NOT NULL, hash text, size int,
  checked_at timestamptz, changed_at timestamptz, status text);
CREATE TABLE IF NOT EXISTS public.gbp_scorecard (
  week date NOT NULL, location_id uuid NOT NULL REFERENCES public.gbp_location(id) ON DELETE CASCADE,
  cur jsonb, prev jsonb, reviews jsonb, summary text, created_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (week, location_id));
CREATE TABLE IF NOT EXISTS public.gbp_review_ask (
  student_id uuid PRIMARY KEY REFERENCES public.student(id) ON DELETE CASCADE, location_id uuid, action_id bigint,
  channel text, asked_at timestamptz NOT NULL DEFAULT now());
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['gbp_agent','gbp_finding','gbp_action','gbp_fact','gbp_competitor','gbp_competitor_snap','gbp_research_page','gbp_scorecard','gbp_review_ask'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON TABLE public.%I FROM anon, authenticated', t);
  END LOOP;
END $$;

-- ---------------------------------------------------------------- the team (all OFF)
INSERT INTO public.gbp_agent (key, name, role, sort, every, config) VALUES
  ('master', 'Orchestrator', 'Runs the team every morning after Google''s nightly numbers arrive, ranks every proposal by expected growth, keeps the weekly scorecard.', 0, 'daily', '{}'),
  ('analyst', 'Analyst', 'Watches views, calls, website clicks and direction requests; flags real drops and rises against the 4 weeks before, with the likely cause.', 1, 'daily', '{"drop_pct": 30, "min_weekly": 3}'),
  ('demand', 'Search demand', 'Compares the words people searched with the profile''s name, categories, description and posts; finds what the profile does not cover.', 2, 'weekly', '{"max_gaps": 8}'),
  ('content', 'Content', 'Writes post drafts for the uncovered searches. Drafts only: it never publishes and does not touch the posting that already runs.', 3, 'weekly', '{"drafts_per_week": 2}'),
  ('reputation', 'Reputation', 'Keeps reviews coming: proposes one WhatsApp review request per student, no reward, to every student alike. Sends only after Admin approval.', 4, 'weekly', '{"days_after_admission": 30, "template": "weone_review_request"}'),
  ('guardian', 'Profile guardian', 'Checks the profile against your Business facts and best practice; flags Google''s suggested edits and core-detail differences for you. Never edits.', 5, 'daily', '{}'),
  ('competitor', 'Competitor', 'Tracks nearby rivals'' ratings and review counts every week (Google Places API, inside its free monthly allowance) and flags who is gaining on you.', 6, 'weekly', '{"queries": ["aviation academy in Dwarka Delhi", "DGCA ground classes in Delhi"], "max_results": 10}'),
  ('website', 'Website link', 'Keeps the website and the profile pointing at each other: website link, the same name and phone, and a measurable link (UTM) for profile clicks.', 7, 'weekly', '{}'),
  ('policy', 'Policy check', 'Checks every proposal against Google''s rules (posts, reviews, fake engagement) before it is shown; blocks what breaks them.', 8, 'daily', '{}'),
  ('research', 'Researcher', 'Reads Google''s official Business Profile policies and API pages every week and flags any change.', 9, 'weekly', '{}')
ON CONFLICT (key) DO NOTHING;

INSERT INTO public.gbp_research_page (url, title) VALUES
  ('https://support.google.com/business/answer/7091', 'How Google ranks local results'),
  ('https://developers.google.com/my-business/content/policies', 'Business Profile API policies'),
  ('https://support.google.com/business/answer/7353941', 'Business Profile third-party policies'),
  ('https://support.google.com/contributionpolicy/answer/7400114', 'Prohibited and restricted content (reviews, fake engagement)'),
  ('https://support.google.com/business/answer/7213077', 'Photos, videos and posts content policy'),
  ('https://support.google.com/business/answer/3038177', 'Guidelines for representing your business on Google'),
  ('https://developers.google.com/my-business/content/limits', 'Business Profile API usage limits'),
  ('https://developers.google.com/my-business/content/sunset-dates', 'Business Profile API deprecations and sunset dates')
ON CONFLICT (url) DO NOTHING;

INSERT INTO public.gbp_fact (key, label, value, sort)
SELECT k, l, NULL, s FROM (VALUES ('answered_phone', 'Phone that is actually answered', 1), ('google_edit_reviewed', 'Google''s pending edit reviewed (yes / no)', 2),
                                  ('review_link_ok', 'Students may be asked for a Google review (yes / no)', 3)) v(k, l, s)
WHERE NOT EXISTS (SELECT 1 FROM public.gbp_fact f WHERE f.key = v.k);

-- ---------------------------------------------------------------- helpers
CREATE OR REPLACE FUNCTION crm_private.gbp_on(p_key text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT coalesce((SELECT enabled FROM public.gbp_agent WHERE key = 'master'), false)
     AND coalesce((SELECT enabled FROM public.gbp_agent WHERE key = p_key), false)
$$;
-- Which linked, tracked profiles the team works on.
CREATE OR REPLACE FUNCTION crm_private.gbp_team_locations() RETURNS SETOF uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT DISTINCT l.id FROM public.gbp_site_link k JOIN public.gbp_location l ON l.id = k.location_id WHERE l.tracked
$$;
-- The last day Google has actually reported (later days are stored as 0 until Google publishes them).
CREATE OR REPLACE FUNCTION crm_private.gbp_reported_day(p_loc uuid) RETURNS date
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT max(day) FROM public.gbp_metric_daily WHERE location_id = p_loc AND value > 0
$$;
CREATE OR REPLACE FUNCTION crm_private.gbp_find(p_agent text, p_loc uuid, p_sev text, p_title text, p_detail text, p_data jsonb DEFAULT NULL) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  INSERT INTO public.gbp_finding (agent, location_id, severity, title, detail, data) VALUES (p_agent, p_loc, p_sev, left(p_title, 200), left(p_detail, 2000), p_data)
  ON CONFLICT DO NOTHING
$$;

-- Google's rules a proposal must pass (Policy check agent). Returns {ok, notes[]}.
CREATE OR REPLACE FUNCTION crm_private.gbp_policy(p_kind text, p_text text) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = '' AS $$
DECLARE t text := lower(coalesce(p_text, '')); notes text[] := '{}'; ok boolean := true;
BEGIN
  IF p_kind = 'post_draft' THEN
    IF length(p_text) > 1500 THEN ok := false; notes := array_append(notes, 'Longer than 1,500 characters (Google''s limit for a post).'::text); END IF;
    IF t ~ '(\+?91[\s-]?)?[6-9][0-9]{4}[\s-]?[0-9]{5}' THEN ok := false; notes := array_append(notes, 'Has a phone number in the text; use the Call button instead.'::text); END IF;
    IF t ~ 'https?://' THEN ok := false; notes := array_append(notes, 'Has a link in the text; use the post button instead.'::text); END IF;
    IF t ~ '(guarantee|100\s?%|assured job|job guarantee|best in (india|delhi)|number\s?1|no\.?\s?1)' THEN ok := false; notes := array_append(notes, 'Makes a claim that must be proven (guarantee, best, number 1).'::text); END IF;
  ELSIF p_kind = 'review_ask' THEN
    IF t ~ '(discount|cashback|gift|reward|free|voucher|offer|coupon|5[\s-]?star|five[\s-]?star)' THEN ok := false;
      notes := array_append(notes, 'Review requests may not offer anything or ask for a particular rating (Google fake-engagement policy).'::text); END IF;
  END IF;
  RETURN jsonb_build_object('ok', ok, 'notes', to_jsonb(notes));
END $$;

CREATE OR REPLACE FUNCTION crm_private.gbp_propose(p_agent text, p_loc uuid, p_kind text, p_title text, p_detail text, p_payload jsonb, p_score int, p_tier text, p_dedupe text, p_text_for_policy text DEFAULT NULL) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE pol jsonb; nid bigint;
BEGIN
  pol := CASE WHEN p_text_for_policy IS NOT NULL THEN crm_private.gbp_policy(p_kind, p_text_for_policy) END;
  INSERT INTO public.gbp_action (agent, location_id, kind, title, detail, payload, score, tier, status, policy, dedupe)
  VALUES (p_agent, p_loc, p_kind, left(p_title, 200), left(p_detail, 3000), coalesce(p_payload, '{}'), least(100, greatest(0, p_score)), p_tier,
          CASE WHEN pol IS NOT NULL AND NOT (pol->>'ok')::boolean THEN 'blocked' ELSE 'proposed' END, pol, p_dedupe)
  ON CONFLICT (dedupe) WHERE status IN ('proposed', 'blocked') DO UPDATE SET score = EXCLUDED.score, detail = EXCLUDED.detail, payload = EXCLUDED.payload
  RETURNING id INTO nid;
  RETURN nid;
END $$;

-- ---------------------------------------------------------------- agents (SQL)
-- Analyst: the last 7 reported days against the weekly average of the 4 weeks before.
CREATE OR REPLACE FUNCTION crm_private.gbp_agent_analyst() RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE loc uuid; d1 date; cur jsonb; base jsonb; m text; lab text; c numeric; a numeric; pct int; cfg jsonb; n int := 0;
        cause jsonb := '{"views":"Fewer people saw the profile. Check Google''s pending edits, categories and the search words; seasonality also moves this.","calls":"People see you but call less. Check the phone number on the profile is the one answered, the opening hours and the open status.","website":"Fewer taps on Website. Check the link opens fast on a phone and the landing page loads.","directions":"Fewer people asked for the way. Check the map pin, address and hours."}';
BEGIN
  SELECT config INTO cfg FROM public.gbp_agent WHERE key = 'analyst';
  FOR loc IN SELECT * FROM crm_private.gbp_team_locations() LOOP
    d1 := crm_private.gbp_reported_day(loc);
    CONTINUE WHEN d1 IS NULL;
    cur := crm_private.gbp_totals(ARRAY[loc], d1 - 6, d1); base := crm_private.gbp_totals(ARRAY[loc], d1 - 34, d1 - 7);
    FOREACH m IN ARRAY ARRAY['views', 'calls', 'website', 'directions'] LOOP
      lab := CASE m WHEN 'views' THEN 'Profile views' WHEN 'calls' THEN 'Calls' WHEN 'website' THEN 'Website clicks' ELSE 'Direction requests' END;
      c := coalesce((cur->>m)::numeric, 0); a := coalesce((base->>m)::numeric, 0) / 4;
      CONTINUE WHEN a < coalesce((cfg->>'min_weekly')::numeric, 3);
      pct := round(100 * (c - a) / a);
      IF pct <= -coalesce((cfg->>'drop_pct')::int, 30) THEN
        PERFORM crm_private.gbp_find('analyst', loc, 'act', format('%s down %s%% this week', lab, abs(pct)),
          format('%s in the 7 days to %s vs about %s a week before. %s', c, to_char(d1, 'DD Mon'), round(a), cause->>m), jsonb_build_object('metric', m, 'cur', c, 'avg', round(a, 1)));
        PERFORM crm_private.gbp_propose('analyst', loc, 'investigate', format('Find out why %s fell %s%%', lower(lab), abs(pct)), cause->>m,
          jsonb_build_object('metric', m, 'cur', c, 'avg', round(a, 1), 'to', d1), 60 + least(30, abs(pct) / 3), 'owner', 'analyst:' || loc || ':' || m);
        n := n + 1;
      ELSIF pct >= 30 THEN
        PERFORM crm_private.gbp_find('analyst', loc, 'good', format('%s up %s%% this week', lab, pct), format('%s vs about %s a week before.', c, round(a)), jsonb_build_object('metric', m));
      END IF;
    END LOOP;
  END LOOP;
  RETURN CASE WHEN n = 0 THEN 'No real drop this week' ELSE n || ' drop(s) flagged' END;
END $$;

-- Search demand: searched words the profile does not cover (name, categories, address, description, recent posts).
CREATE OR REPLACE FUNCTION crm_private.gbp_agent_demand() RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE loc uuid; km date; corpus text; g record; n int := 0; mx int;
BEGIN
  SELECT coalesce((config->>'max_gaps')::int, 8) INTO mx FROM public.gbp_agent WHERE key = 'demand';
  FOR loc IN SELECT * FROM crm_private.gbp_team_locations() LOOP
    SELECT max(month) INTO km FROM public.gbp_keyword_monthly WHERE location_id = loc;
    CONTINUE WHEN km IS NULL;
    SELECT lower(coalesce(l.title, '') || ' ' || coalesce(l.category, '') || ' ' || coalesce(l.address, '') || ' ' || coalesce(l.details->>'description', '') || ' ' ||
             coalesce((SELECT string_agg(x, ' ') FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(l.details->'more_categories') = 'array' THEN l.details->'more_categories' ELSE '[]' END) x), '') || ' ' ||
             coalesce((SELECT string_agg(p.summary, ' ') FROM public.gbp_post p WHERE p.location_id = l.id AND p.created_at > now() - interval '180 days'), ''))
      INTO corpus FROM public.gbp_location l WHERE l.id = loc;
    FOR g IN SELECT q.k, q.v, q.below FROM (
        SELECT c.keyword k, c.impressions v, c.below FROM public.gbp_keyword_monthly c WHERE c.location_id = loc AND c.month = km) q
       WHERE EXISTS (SELECT 1 FROM regexp_split_to_table(lower(q.k), '[^[:alnum:]]+') w
                      WHERE length(w) >= 3 AND w NOT IN ('near', 'the', 'and', 'for', 'best', 'top', 'with', 'from', 'nearby', 'centre', 'center', 'institute', 'academy')
                        AND position(w IN corpus) = 0)
         AND q.k !~* '(airborne|indira|skyline|rajiv gandhi)'      -- other businesses' names are not demand for this profile
       ORDER BY q.v DESC NULLS LAST, q.below DESC NULLS LAST LIMIT mx LOOP
      PERFORM crm_private.gbp_find('demand', loc, 'watch', 'Not covered: ' || g.k,
        format('%s searches in %s showed the profile for "%s", but the profile never says it.', coalesce(g.v::text, 'Fewer than ' || g.below), to_char(km, 'Mon YYYY'), g.k),
        jsonb_build_object('keyword', g.k, 'impressions', g.v, 'below', g.below, 'month', km));
      n := n + 1;
    END LOOP;
  END LOOP;
  RETURN n || ' uncovered search(es)';
END $$;

-- Profile guardian: Google's pending edits, core details against Business facts, completeness.
CREATE OR REPLACE FUNCTION crm_private.gbp_agent_guardian() RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE l public.gbp_location; h jsonb; c jsonb; ans text; rev text; n int := 0;
BEGIN
  SELECT value INTO ans FROM public.gbp_fact WHERE key = 'answered_phone' ORDER BY updated_at DESC LIMIT 1;
  SELECT lower(btrim(value)) INTO rev FROM public.gbp_fact WHERE key = 'google_edit_reviewed' ORDER BY updated_at DESC LIMIT 1;
  FOR l IN SELECT * FROM public.gbp_location WHERE id IN (SELECT * FROM crm_private.gbp_team_locations()) LOOP
    IF (l.details->>'google_updated')::boolean IS TRUE AND coalesce(rev, '') NOT IN ('yes', 'y', 'done') THEN
      PERFORM crm_private.gbp_propose('guardian', l.id, 'google_edit', 'Review Google''s suggested edit on the profile',
        'Google changed something on the profile. Open Business Profile on Google and accept or reject it. Google''s third-party policy does not allow tools to discard these automatically. Then set "Google''s pending edit reviewed" to yes in Business facts.',
        jsonb_build_object('maps_uri', l.maps_uri), 95, 'owner', 'guardian:google_edit:' || l.id);
      n := n + 1;
    END IF;
    IF nullif(regexp_replace(coalesce(ans, ''), '\D', '', 'g'), '') IS NOT NULL
       AND right(regexp_replace(coalesce(ans, ''), '\D', '', 'g'), 10) <> right(regexp_replace(coalesce(l.phone, ''), '\D', '', 'g'), 10) THEN
      PERFORM crm_private.gbp_propose('guardian', l.id, 'phone_mismatch', 'The profile''s phone is not the number that is answered',
        format('Profile shows %s; Business facts say %s is the number that is answered. Calls are a key action on the profile. Changing the phone is a core detail: decide it yourself in Business Profile (it can trigger a Google re-check).', l.phone, ans),
        jsonb_build_object('profile_phone', l.phone, 'answered', ans), 90, 'owner', 'guardian:phone:' || l.id);
      n := n + 1;
    END IF;
    h := crm_private.gbp_health(l.id);
    FOR c IN SELECT * FROM jsonb_array_elements(coalesce(h->'checks', '[]')) LOOP
      CONTINUE WHEN (c->>'ok')::boolean OR c->>'key' = 'google_updated';
      PERFORM crm_private.gbp_propose('guardian', l.id, 'profile_gap', c->>'title', c->>'detail', jsonb_build_object('check', c->>'key'),
        CASE c->>'level' WHEN 'basic' THEN 75 ELSE 45 END, 'owner', 'guardian:check:' || l.id || ':' || (c->>'key'));
      n := n + 1;
    END LOOP;
  END LOOP;
  RETURN CASE WHEN n = 0 THEN 'Profile in order' ELSE n || ' item(s) for you' END;
END $$;

-- Website link: the profile's website link points at the linked website and can be measured.
CREATE OR REPLACE FUNCTION crm_private.gbp_agent_website() RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r record; n int := 0;
BEGIN
  FOR r IN SELECT l.id, l.website, w.url, w.name FROM public.gbp_site_link k JOIN public.gbp_location l ON l.id = k.location_id JOIN public.web_site w ON w.id = k.site_id WHERE l.tracked LOOP
    IF crm_private.gbp_host(r.website) IS DISTINCT FROM crm_private.gbp_host(r.url) THEN
      PERFORM crm_private.gbp_propose('website', r.id, 'website_link', 'The profile links to a different website',
        format('Profile link: %s. Linked website: %s.', coalesce(r.website, 'none'), r.url), jsonb_build_object('website', r.website, 'site', r.url), 70, 'owner', 'website:host:' || r.id);
      n := n + 1;
    ELSIF coalesce(r.website, '') !~* 'utm_source=' THEN
      PERFORM crm_private.gbp_propose('website', r.id, 'website_utm', 'Make profile clicks measurable in GA4',
        format('Change the profile''s website link to %s so GA4 shows visits and enquiries that came from the Business Profile. Same site, same page; only the tag is added.',
               regexp_replace(r.url, '/?$', '/') || '?utm_source=google&utm_medium=organic&utm_campaign=gbp'),
        jsonb_build_object('suggested', regexp_replace(r.url, '/?$', '/') || '?utm_source=google&utm_medium=organic&utm_campaign=gbp'), 55, 'owner', 'website:utm:' || r.id);
      n := n + 1;
    END IF;
  END LOOP;
  RETURN CASE WHEN n = 0 THEN 'Website and profile point at each other' ELSE n || ' item(s)' END;
END $$;

-- Reputation: review pace, and one request per student (after admission + N days), never twice.
CREATE OR REPLACE FUNCTION crm_private.gbp_agent_reputation() RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE loc uuid; cfg jsonb; d int; r30 int; r90 int; ids uuid[]; place text; link text; msg text;
BEGIN
  SELECT config INTO cfg FROM public.gbp_agent WHERE key = 'reputation';
  d := coalesce((cfg->>'days_after_admission')::int, 30);
  SELECT id, place_id INTO loc, place FROM public.gbp_location WHERE id IN (SELECT * FROM crm_private.gbp_team_locations()) ORDER BY reviews_total DESC NULLS LAST LIMIT 1;
  IF loc IS NULL THEN RETURN 'No linked profile'; END IF;
  SELECT count(*) FILTER (WHERE created_at > now() - interval '30 days'), count(*) FILTER (WHERE created_at > now() - interval '90 days') INTO r30, r90
    FROM public.gbp_review WHERE location_id = loc;
  PERFORM crm_private.gbp_find('reputation', loc, CASE WHEN r30 = 0 THEN 'act' ELSE 'info' END, format('%s new review(s) in 30 days, %s in 90', r30, r90),
    'Google counts review number and rating in local ranking.', jsonb_build_object('r30', r30, 'r90', r90));
  IF lower(coalesce((SELECT value FROM public.gbp_fact WHERE key = 'review_link_ok' ORDER BY updated_at DESC LIMIT 1), '')) NOT IN ('yes', 'y') THEN
    RETURN format('%s reviews in 30 days; asking students is off in Business facts', r30);
  END IF;
  SELECT array_agg(s.id ORDER BY s.admission_date) INTO ids FROM public.student s
   WHERE s.admission_date IS NOT NULL AND s.admission_date <= current_date - d AND coalesce(s.mobile_normalized, s.mobile) IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM public.gbp_review_ask a WHERE a.student_id = s.id);
  IF coalesce(array_length(ids, 1), 0) = 0 THEN RETURN format('%s reviews in 30 days; no student due for a request', r30); END IF;
  link := 'https://search.google.com/local/writereview?placeid=' || place;
  msg := 'Hi {name}, thank you for training with We One Aviation. If you have a minute, please share your honest experience on Google: ' || link;
  PERFORM crm_private.gbp_propose('reputation', loc, 'review_ask', format('Ask %s student(s) for a Google review', array_length(ids, 1)),
    format('One WhatsApp message to each student admitted at least %s days ago who has not been asked yet. Same message for everyone, no reward, no rating asked for. Students who have an approved WhatsApp chat get the template "%s"; the rest are listed with a one-tap WhatsApp link.', d, cfg->>'template'),
    jsonb_build_object('students', to_jsonb(ids), 'link', link, 'message', msg, 'template', cfg->>'template'),
    70 + CASE WHEN r30 = 0 THEN 20 ELSE 0 END, 'approve', 'reputation:ask:' || loc, msg);
  RETURN format('%s reviews in 30 days; %s student(s) due', r30, array_length(ids, 1));
END $$;

-- Competitor: compare stored rivals (filled by the crm-gbp-agents Edge Function) with this profile.
CREATE OR REPLACE FUNCTION crm_private.gbp_agent_competitor_compare() RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE me record; c record; n int := 0; mine30 int;
BEGIN
  SELECT l.id, l.rating, l.reviews_total INTO me FROM public.gbp_location l WHERE l.id IN (SELECT * FROM crm_private.gbp_team_locations()) ORDER BY reviews_total DESC NULLS LAST LIMIT 1;
  IF me.id IS NULL THEN RETURN 'No linked profile'; END IF;
  SELECT count(*) INTO mine30 FROM public.gbp_review WHERE location_id = me.id AND created_at > now() - interval '30 days';
  FOR c IN SELECT x.*, (x.reviews - coalesce((SELECT s.reviews FROM public.gbp_competitor_snap s WHERE s.place_id = x.place_id AND s.day <= current_date - 28 ORDER BY s.day DESC LIMIT 1), x.reviews)) gained
             FROM public.gbp_competitor x WHERE NOT x.hidden AND x.last_seen > current_date - 14 LOOP
    IF c.gained > mine30 AND c.gained >= 3 THEN
      PERFORM crm_private.gbp_find('competitor', me.id, 'watch', c.name || ' is gaining reviews faster',
        format('%s gained %s reviews in about 4 weeks; you gained %s. They have %s at %s stars; you have %s at %s.', c.name, c.gained, mine30, c.reviews, c.rating, me.reviews_total, me.rating),
        jsonb_build_object('place_id', c.place_id, 'gained', c.gained, 'mine', mine30));
      n := n + 1;
    END IF;
  END LOOP;
  RETURN CASE WHEN n = 0 THEN 'No rival gaining faster than you' ELSE n || ' rival(s) gaining faster' END;
END $$;

-- Weekly scorecard: last 7 reported days vs the 7 before, and 28 vs 28.
CREATE OR REPLACE FUNCTION crm_private.gbp_scorecard_make() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE loc uuid; d1 date; wk date := date_trunc('week', current_date)::date;
BEGIN
  FOR loc IN SELECT * FROM crm_private.gbp_team_locations() LOOP
    d1 := crm_private.gbp_reported_day(loc);
    CONTINUE WHEN d1 IS NULL;
    INSERT INTO public.gbp_scorecard (week, location_id, cur, prev, reviews, summary)
    VALUES (wk, loc,
      jsonb_build_object('w', crm_private.gbp_totals(ARRAY[loc], d1 - 6, d1), 'm', crm_private.gbp_totals(ARRAY[loc], d1 - 27, d1), 'to', d1),
      jsonb_build_object('w', crm_private.gbp_totals(ARRAY[loc], d1 - 13, d1 - 7), 'm', crm_private.gbp_totals(ARRAY[loc], d1 - 55, d1 - 28)),
      jsonb_build_object('total', (SELECT reviews_total FROM public.gbp_location WHERE id = loc), 'rating', (SELECT rating FROM public.gbp_location WHERE id = loc),
                         'new_28', (SELECT count(*) FROM public.gbp_review WHERE location_id = loc AND created_at > now() - interval '28 days')),
      NULL)
    ON CONFLICT (week, location_id) DO UPDATE SET cur = EXCLUDED.cur, prev = EXCLUDED.prev, reviews = EXCLUDED.reviews, created_at = now();
  END LOOP;
END $$;

-- ---------------------------------------------------------------- the orchestrator
-- Daily. Does nothing while the master switch is off. Runs each switched-on agent when it is due, asks the Edge Function for the
-- agents that need the internet (competitor, research, content), expires stale proposals, and keeps the scorecard.
CREATE OR REPLACE FUNCTION crm_private.gbp_due(p_key text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT crm_private.gbp_on(p_key) AND (a.last_run_at IS NULL OR a.last_run_at < now() - CASE a.every WHEN 'daily' THEN interval '20 hours' WHEN 'weekly' THEN interval '6 days 20 hours' ELSE interval '29 days' END)
    FROM public.gbp_agent a WHERE a.key = p_key
$$;
CREATE OR REPLACE FUNCTION crm_private.gbp_mark(p_key text, p_status text, p_summary text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  UPDATE public.gbp_agent SET last_run_at = now(), last_status = p_status, last_summary = left(p_summary, 300), runs = runs + 1 WHERE key = p_key
$$;
CREATE OR REPLACE FUNCTION crm_private.gbp_orchestrate(p_force boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE out jsonb := '{}'; k text; s text; edge text[] := '{}'; tok text;
BEGIN
  IF NOT coalesce((SELECT enabled FROM public.gbp_agent WHERE key = 'master'), false) THEN RETURN jsonb_build_object('paused', true); END IF;
  IF NOT EXISTS (SELECT 1 FROM crm_private.gbp_team_locations()) THEN
    PERFORM crm_private.gbp_mark('master', 'idle', 'No linked Business Profile'); RETURN jsonb_build_object('idle', true); END IF;
  FOREACH k IN ARRAY ARRAY['analyst', 'demand', 'guardian', 'website', 'reputation'] LOOP
    IF (p_force AND crm_private.gbp_on(k)) OR crm_private.gbp_due(k) THEN
      BEGIN
        EXECUTE format('SELECT crm_private.gbp_agent_%s()', k) INTO s;
        PERFORM crm_private.gbp_mark(k, 'ok', s); out := out || jsonb_build_object(k, s);
      EXCEPTION WHEN OTHERS THEN
        PERFORM crm_private.gbp_mark(k, 'error', SQLERRM); out := out || jsonb_build_object(k, 'error: ' || SQLERRM);
      END;
    END IF;
  END LOOP;
  IF crm_private.gbp_on('competitor') THEN
    BEGIN s := crm_private.gbp_agent_competitor_compare(); out := out || jsonb_build_object('competitor_compare', s);
    EXCEPTION WHEN OTHERS THEN out := out || jsonb_build_object('competitor_compare', 'error: ' || SQLERRM); END;
  END IF;
  IF crm_private.gbp_on('policy') THEN
    UPDATE public.gbp_action a SET policy = crm_private.gbp_policy(a.kind, coalesce(a.payload->>'text', a.payload->>'message')),
           status = CASE WHEN (crm_private.gbp_policy(a.kind, coalesce(a.payload->>'text', a.payload->>'message'))->>'ok')::boolean THEN 'proposed' ELSE 'blocked' END
     WHERE a.status IN ('proposed', 'blocked') AND a.kind IN ('post_draft', 'review_ask');
    PERFORM crm_private.gbp_mark('policy', 'ok', 'Every open proposal checked');
  END IF;
  FOREACH k IN ARRAY ARRAY['competitor', 'research', 'content'] LOOP
    IF (p_force AND crm_private.gbp_on(k)) OR crm_private.gbp_due(k) THEN edge := edge || k; END IF;
  END LOOP;
  IF array_length(edge, 1) > 0 AND EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_net') THEN
    SELECT decrypted_secret INTO tok FROM vault.decrypted_secrets WHERE name = 'crm_cron_token';
    PERFORM net.http_post(url := 'https://syytqcadmtgowckdnbqh.supabase.co/functions/v1/crm-gbp-agents',
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-token', tok),
      body := jsonb_build_object('jobs', to_jsonb(edge)), timeout_milliseconds := 120000);
    out := out || jsonb_build_object('internet_agents', to_jsonb(edge));
  END IF;
  UPDATE public.gbp_action SET status = 'expired' WHERE status = 'proposed' AND tier <> 'owner' AND created_at < now() - interval '30 days';
  IF extract(isodow FROM current_date) = 1 OR NOT EXISTS (SELECT 1 FROM public.gbp_scorecard) THEN PERFORM crm_private.gbp_scorecard_make(); END IF;
  PERFORM crm_private.gbp_mark('master', 'ok', format('%s agent(s) ran; %s open proposal(s)', (SELECT count(*) FROM jsonb_object_keys(out)),
    (SELECT count(*) FROM public.gbp_action WHERE status = 'proposed')));
  RETURN out;
END $$;

-- ---------------------------------------------------------------- service API (crm-gbp-agents Edge Function)
CREATE OR REPLACE FUNCTION public.svc_gbp_agents_work() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object(
    'on', (SELECT jsonb_object_agg(key, crm_private.gbp_on(key)) FROM public.gbp_agent),
    'config', (SELECT jsonb_object_agg(key, config) FROM public.gbp_agent),
    'places_key', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'gbp_places_key'),
    'groq_key', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'wa_groq_key'),
    'pages', (SELECT coalesce(jsonb_agg(jsonb_build_object('url', url, 'title', title, 'hash', hash)), '[]') FROM public.gbp_research_page),
    'profile', (SELECT jsonb_build_object('id', l.id, 'title', l.title, 'category', l.category, 'address', l.address, 'website', l.website,
                  'description', l.details->>'description') FROM public.gbp_location l WHERE l.id IN (SELECT * FROM crm_private.gbp_team_locations())
                 ORDER BY l.reviews_total DESC NULLS LAST LIMIT 1),
    'gaps', (SELECT coalesce(jsonb_agg(jsonb_build_object('keyword', f.data->>'keyword', 'impressions', f.data->'impressions', 'location_id', f.location_id) ORDER BY f.id DESC), '[]')
               FROM (SELECT DISTINCT ON (f.data->>'keyword') f.* FROM public.gbp_finding f WHERE f.agent = 'demand' AND f.day > current_date - 35
                      AND NOT EXISTS (SELECT 1 FROM public.gbp_action a WHERE a.kind = 'post_draft' AND a.payload->>'keyword' = f.data->>'keyword' AND a.created_at > now() - interval '60 days')
                     ORDER BY f.data->>'keyword', f.id DESC) f))
$$;
CREATE OR REPLACE FUNCTION public.svc_gbp_competitors_save(p_query text, p_rows jsonb) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r jsonb; n int := 0; mine text[];
BEGIN
  SELECT coalesce(array_agg(place_id), '{}') INTO mine FROM public.gbp_location WHERE place_id IS NOT NULL;
  FOR r IN SELECT * FROM jsonb_array_elements(coalesce(p_rows, '[]')) LOOP
    CONTINUE WHEN coalesce(r->>'id', '') = '' OR (r->>'id') = ANY (mine);
    INSERT INTO public.gbp_competitor (place_id, name, address, primary_type, website, maps_uri, rating, reviews, query)
    VALUES (r->>'id', left(r->>'name', 200), left(r->>'address', 300), left(r->>'type', 80), left(r->>'website', 300), left(r->>'maps', 300),
            NULLIF(r->>'rating', '')::numeric, NULLIF(r->>'reviews', '')::int, left(p_query, 200))
    ON CONFLICT (place_id) DO UPDATE SET name = EXCLUDED.name, address = EXCLUDED.address, primary_type = EXCLUDED.primary_type, website = EXCLUDED.website,
      maps_uri = EXCLUDED.maps_uri, rating = EXCLUDED.rating, reviews = EXCLUDED.reviews, last_seen = current_date;
    INSERT INTO public.gbp_competitor_snap (place_id, day, rating, reviews) VALUES (r->>'id', current_date, NULLIF(r->>'rating', '')::numeric, NULLIF(r->>'reviews', '')::int)
    ON CONFLICT (place_id, day) DO UPDATE SET rating = EXCLUDED.rating, reviews = EXCLUDED.reviews;
    n := n + 1;
  END LOOP;
  RETURN n;
END $$;
CREATE OR REPLACE FUNCTION public.svc_gbp_research_save(p_url text, p_hash text, p_size int, p_status text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE old text; t text; changed boolean := false;
BEGIN
  SELECT hash, title INTO old, t FROM public.gbp_research_page WHERE url = p_url;
  IF NOT FOUND THEN RETURN false; END IF;
  changed := old IS NOT NULL AND p_hash IS NOT NULL AND old <> p_hash;
  UPDATE public.gbp_research_page SET hash = coalesce(p_hash, hash), size = coalesce(p_size, size), checked_at = now(), status = left(p_status, 100),
         changed_at = CASE WHEN changed THEN now() ELSE changed_at END WHERE url = p_url;
  IF changed THEN
    PERFORM crm_private.gbp_find('research', NULL, 'watch', 'Google changed: ' || t, 'The page changed since the last weekly check: ' || p_url, jsonb_build_object('url', p_url));
    PERFORM crm_private.gbp_propose('research', NULL, 'read_change', 'Google updated "' || t || '"', 'Read what changed and confirm the agents'' rules still match: ' || p_url,
      jsonb_build_object('url', p_url), 40, 'owner', 'research:' || p_url || ':' || p_hash);
  END IF;
  RETURN changed;
END $$;
CREATE OR REPLACE FUNCTION public.svc_gbp_post_draft(p_location uuid, p_keyword text, p_text text, p_cta text, p_model text) RETURNS bigint
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  SELECT crm_private.gbp_propose('content', p_location, 'post_draft', 'Post draft for "' || left(p_keyword, 80) || '"',
    'A draft only. Copy it into your usual posting when you like it; nothing is published from here.',
    jsonb_build_object('keyword', p_keyword, 'text', p_text, 'cta', p_cta, 'model', p_model), 50, 'approve', 'content:' || p_location || ':' || lower(p_keyword), p_text)
$$;
CREATE OR REPLACE FUNCTION public.svc_gbp_agent_mark(p_key text, p_status text, p_summary text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$ SELECT crm_private.gbp_mark(p_key, p_status, p_summary) $$;

-- ---------------------------------------------------------------- browser API
CREATE OR REPLACE FUNCTION public.api_gbp_brain(p_site uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE acc jsonb := public.api_gbp_access(); locs uuid[];
BEGIN
  IF NOT coalesce((acc->>'can_view')::boolean, false) THEN RETURN jsonb_build_object('access', acc, 'denied', true); END IF;
  SELECT coalesce(array_agg(k.location_id), '{}') INTO locs FROM public.gbp_site_link k WHERE p_site IS NULL OR k.site_id = p_site;
  RETURN jsonb_build_object('access', acc,
    'agents', (SELECT jsonb_agg(jsonb_build_object('key', key, 'name', name, 'role', role, 'enabled', enabled, 'every', every, 'config', config,
                 'last_run_at', last_run_at, 'last_status', last_status, 'last_summary', last_summary, 'runs', runs) ORDER BY sort) FROM public.gbp_agent),
    'actions', (SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY (a.status IN ('proposed', 'blocked')) DESC, a.score DESC, a.created_at DESC), '[]') FROM (
        SELECT id, agent, kind, title, detail, payload, score, tier, status, policy, created_at, decided_at, result FROM public.gbp_action
         WHERE (location_id IS NULL OR location_id = ANY (locs)) AND (status IN ('proposed', 'blocked') OR decided_at > now() - interval '30 days')
         ORDER BY created_at DESC LIMIT 200) a),
    'findings', (SELECT coalesce(jsonb_agg(to_jsonb(f) ORDER BY f.id DESC), '[]') FROM (
        SELECT id, agent, severity, title, detail, day FROM public.gbp_finding WHERE (location_id IS NULL OR location_id = ANY (locs)) ORDER BY id DESC LIMIT 60) f),
    'competitors', (SELECT coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.pinned DESC, c.reviews DESC NULLS LAST), '[]') FROM (
        SELECT x.place_id, x.name, x.address, x.primary_type, x.website, x.maps_uri, x.rating, x.reviews, x.pinned, x.hidden, x.last_seen,
               x.reviews - (SELECT s.reviews FROM public.gbp_competitor_snap s WHERE s.place_id = x.place_id AND s.day <= current_date - 28 ORDER BY s.day DESC LIMIT 1) AS gained_28
          FROM public.gbp_competitor x) c),
    'me', (SELECT jsonb_build_object('title', l.title, 'rating', l.rating, 'reviews', l.reviews_total, 'gained_28', (SELECT count(*) FROM public.gbp_review r WHERE r.location_id = l.id AND r.created_at > now() - interval '28 days'))
             FROM public.gbp_location l WHERE l.id = ANY (locs) ORDER BY l.reviews_total DESC NULLS LAST LIMIT 1),
    'facts', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', id, 'key', key, 'label', label, 'value', value) ORDER BY sort, label), '[]') FROM public.gbp_fact),
    'research', (SELECT coalesce(jsonb_agg(jsonb_build_object('url', url, 'title', title, 'checked_at', checked_at, 'changed_at', changed_at, 'status', status) ORDER BY title), '[]') FROM public.gbp_research_page),
    'scorecard', (SELECT to_jsonb(s) FROM public.gbp_scorecard s WHERE s.location_id = ANY (locs) ORDER BY week DESC LIMIT 1),
    'setup', jsonb_build_object(
      'places_key', EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'gbp_places_key'),
      'groq_key', EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'wa_groq_key'),
      'review_template', (SELECT meta_status FROM public.wa_template WHERE name = (SELECT config->>'template' FROM public.gbp_agent WHERE key = 'reputation') LIMIT 1),
      'linked', coalesce(array_length(locs, 1), 0)));
END $$;

CREATE OR REPLACE FUNCTION public.api_gbp_agent_set(p_key text, p_enabled boolean DEFAULT NULL, p_config jsonb DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT crm_private.is_admin() THEN RAISE EXCEPTION 'Only Admin can switch the agents' USING ERRCODE = 'PT403'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.gbp_agent WHERE key = p_key) THEN RAISE EXCEPTION 'Unknown agent' USING ERRCODE = 'PT404'; END IF;
  IF p_config IS NOT NULL AND (jsonb_typeof(p_config) <> 'object' OR length(p_config::text) > 4000) THEN RAISE EXCEPTION 'Settings must be a small object' USING ERRCODE = 'PT422'; END IF;
  UPDATE public.gbp_agent SET enabled = coalesce(p_enabled, enabled), config = CASE WHEN p_config IS NULL THEN config ELSE config || p_config END,
         updated_at = now(), updated_by = crm_private.current_employee_id() WHERE key = p_key;
  IF to_regclass('public.audit_log') IS NOT NULL THEN
    EXECUTE 'INSERT INTO public.audit_log (actor, action, entity, payload) VALUES ($1, ''gbp_agent_set'', ''google_business'', $2)'
      USING crm_private.current_employee_id(), jsonb_build_object('key', p_key, 'enabled', p_enabled, 'config', p_config);
  END IF;
  RETURN (SELECT to_jsonb(a) FROM public.gbp_agent a WHERE key = p_key);
END $$;

CREATE OR REPLACE FUNCTION public.api_gbp_brain_run() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT crm_private.is_admin() THEN RAISE EXCEPTION 'Only Admin can run the agents' USING ERRCODE = 'PT403'; END IF;
  IF NOT coalesce((SELECT enabled FROM public.gbp_agent WHERE key = 'master'), false) THEN RAISE EXCEPTION 'The Orchestrator is paused. Turn it on first.' USING ERRCODE = 'PT422'; END IF;
  RETURN crm_private.gbp_orchestrate(true);
END $$;

-- Approve or dismiss a proposal. A review request is executed here: WhatsApp template to students who have a chat, a list of
-- one-tap links for the rest; every asked student is recorded so nobody is asked twice.
CREATE OR REPLACE FUNCTION public.api_gbp_action_decide(p_id bigint, p_decision text, p_note text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE a public.gbp_action; me uuid := crm_private.current_employee_id(); s record; queued int := 0; manual jsonb := '[]'; tpl text; nm text; msg text;
BEGIN
  IF NOT crm_private.gbp_can_run() THEN RAISE EXCEPTION 'Only Admin or approvers can decide' USING ERRCODE = 'PT403'; END IF;
  SELECT * INTO a FROM public.gbp_action WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Not found' USING ERRCODE = 'PT404'; END IF;
  IF a.status NOT IN ('proposed', 'blocked') THEN RAISE EXCEPTION 'Already decided' USING ERRCODE = 'PT422'; END IF;
  IF p_decision = 'dismiss' THEN
    UPDATE public.gbp_action SET status = 'dismissed', decided_at = now(), decided_by = me, result = left(p_note, 300) WHERE id = p_id;
    RETURN jsonb_build_object('status', 'dismissed');
  END IF;
  IF p_decision <> 'done' THEN RAISE EXCEPTION 'Decision must be done or dismiss' USING ERRCODE = 'PT422'; END IF;
  IF a.status = 'blocked' THEN RAISE EXCEPTION 'Blocked by the policy check: fix it or dismiss it' USING ERRCODE = 'PT422'; END IF;
  IF a.kind = 'review_ask' THEN
    IF NOT coalesce((SELECT enabled FROM public.gbp_agent WHERE key = 'master'), false) OR NOT coalesce((SELECT enabled FROM public.gbp_agent WHERE key = 'reputation'), false) THEN
      RAISE EXCEPTION 'Turn on the Orchestrator and the Reputation agent first' USING ERRCODE = 'PT422'; END IF;
    tpl := a.payload->>'template';
    FOR s IN SELECT st.id, st.first_name, right(regexp_replace(coalesce(st.mobile_normalized, st.mobile), '\D', '', 'g'), 10) AS p10,
                    (SELECT cv.id FROM public.wa_contact ct JOIN public.wa_conversation cv ON cv.contact_id = ct.id
                      WHERE ct.phone10 = right(regexp_replace(coalesce(st.mobile_normalized, st.mobile), '\D', '', 'g'), 10) AND NOT coalesce(ct.opted_out, false)
                      ORDER BY cv.last_message_at DESC NULLS LAST LIMIT 1) AS conv
               FROM public.student st WHERE st.id IN (SELECT (jsonb_array_elements_text(a.payload->'students'))::uuid)
                AND NOT EXISTS (SELECT 1 FROM public.gbp_review_ask x WHERE x.student_id = st.id) LOOP
      nm := coalesce(nullif(btrim(s.first_name), ''), 'there');
      msg := replace(a.payload->>'message', '{name}', nm);
      IF s.conv IS NOT NULL AND EXISTS (SELECT 1 FROM public.wa_template WHERE name = tpl AND meta_status = 'approved') THEN
        INSERT INTO public.wa_queue (kind, conversation_id, idempotency_key, item, created_by)
        VALUES ('manual', s.conv, 'gbp_review:' || s.id, jsonb_build_object('type', 'template', 'name', tpl, 'force', true), coalesce(me::text, 'staff'))
        ON CONFLICT DO NOTHING;
        INSERT INTO public.gbp_review_ask (student_id, location_id, action_id, channel) VALUES (s.id, a.location_id, a.id, 'whatsapp_template') ON CONFLICT DO NOTHING;
        queued := queued + 1;
      ELSIF s.p10 ~ '^[6-9][0-9]{9}$' THEN
        manual := manual || jsonb_build_object('student_id', s.id, 'name', nm, 'link', 'https://wa.me/91' || s.p10 || '?text=' || replace(replace(replace(replace(replace(replace(msg, ' ', '%20'), ':', '%3A'), '/', '%2F'), '?', '%3F'), '=', '%3D'), '&', '%26'));
        INSERT INTO public.gbp_review_ask (student_id, location_id, action_id, channel) VALUES (s.id, a.location_id, a.id, 'manual_link') ON CONFLICT DO NOTHING;
      END IF;
    END LOOP;
    UPDATE public.gbp_action SET status = 'done', decided_at = now(), decided_by = me,
           result = format('%s sent on WhatsApp, %s to send by tap', queued, jsonb_array_length(manual)), payload = payload || jsonb_build_object('manual', manual) WHERE id = p_id;
    RETURN jsonb_build_object('status', 'done', 'queued', queued, 'manual', manual);
  END IF;
  UPDATE public.gbp_action SET status = 'done', decided_at = now(), decided_by = me, result = left(coalesce(p_note, 'Done'), 300) WHERE id = p_id;
  RETURN jsonb_build_object('status', 'done');
END $$;

CREATE OR REPLACE FUNCTION public.api_gbp_fact_save(p_id uuid, p_label text, p_value text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE nid uuid;
BEGIN
  IF NOT crm_private.gbp_can_run() THEN RAISE EXCEPTION 'Only Admin or approvers can change Business facts' USING ERRCODE = 'PT403'; END IF;
  IF length(btrim(coalesce(p_label, ''))) NOT BETWEEN 2 AND 80 OR p_label ~ '[<>]' THEN RAISE EXCEPTION 'Name it in 2 to 80 characters' USING ERRCODE = 'PT422'; END IF;
  IF length(coalesce(p_value, '')) > 500 OR coalesce(p_value, '') ~ '[<>]' THEN RAISE EXCEPTION 'Keep the value under 500 characters, without < or >' USING ERRCODE = 'PT422'; END IF;
  IF p_id IS NULL THEN
    IF (SELECT count(*) FROM public.gbp_fact) >= 60 THEN RAISE EXCEPTION 'At most 60 facts' USING ERRCODE = 'PT422'; END IF;
    INSERT INTO public.gbp_fact (label, value, updated_by) VALUES (btrim(p_label), nullif(btrim(p_value), ''), crm_private.current_employee_id()) RETURNING id INTO nid;
  ELSE
    UPDATE public.gbp_fact SET label = btrim(p_label), value = nullif(btrim(p_value), ''), updated_at = now(), updated_by = crm_private.current_employee_id() WHERE id = p_id RETURNING id INTO nid;
  END IF;
  RETURN jsonb_build_object('id', nid);
END $$;
CREATE OR REPLACE FUNCTION public.api_gbp_fact_remove(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT crm_private.gbp_can_run() THEN RAISE EXCEPTION 'Only Admin or approvers can change Business facts' USING ERRCODE = 'PT403'; END IF;
  IF EXISTS (SELECT 1 FROM public.gbp_fact WHERE id = p_id AND key IS NOT NULL) THEN RAISE EXCEPTION 'The agents read this fact; clear its value instead' USING ERRCODE = 'PT422'; END IF;
  DELETE FROM public.gbp_fact WHERE id = p_id;
  RETURN jsonb_build_object('removed', true);
END $$;
CREATE OR REPLACE FUNCTION public.api_gbp_competitor_set(p_place text, p_pinned boolean DEFAULT NULL, p_hidden boolean DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT crm_private.gbp_can_run() THEN RAISE EXCEPTION 'Only Admin or approvers' USING ERRCODE = 'PT403'; END IF;
  UPDATE public.gbp_competitor SET pinned = coalesce(p_pinned, pinned), hidden = coalesce(p_hidden, hidden) WHERE place_id = p_place;
  RETURN jsonb_build_object('ok', true);
END $$;
-- Save the Google Places API key (Vault). Admin only; never returned.
CREATE OR REPLACE FUNCTION public.api_gbp_places_key_save(p_key text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k text := btrim(coalesce(p_key, '')); sid uuid;
BEGIN
  IF NOT crm_private.is_admin() THEN RAISE EXCEPTION 'Only Admin can save keys' USING ERRCODE = 'PT403'; END IF;
  IF k !~ '^AIza[0-9A-Za-z_-]{35}$' THEN RAISE EXCEPTION 'That is not a Google API key (it starts with AIza and has 39 characters)' USING ERRCODE = 'PT422'; END IF;
  SELECT id INTO sid FROM vault.secrets WHERE name = 'gbp_places_key';
  IF sid IS NULL THEN PERFORM vault.create_secret(k, 'gbp_places_key', 'CRM Business Profile: Google Places API key (competitors)'); ELSE PERFORM vault.update_secret(sid, k); END IF;
  RETURN jsonb_build_object('saved', true);
END $$;

-- ---------------------------------------------------------------- Home card
CREATE OR REPLACE FUNCTION public.api_gbp_home() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE acc jsonb := public.api_gbp_access(); loc uuid; d1 date;
BEGIN
  IF NOT coalesce((acc->>'can_view')::boolean, false) THEN RETURN NULL; END IF;
  SELECT l.id INTO loc FROM public.gbp_location l WHERE l.id IN (SELECT * FROM crm_private.gbp_team_locations()) ORDER BY l.reviews_total DESC NULLS LAST LIMIT 1;
  IF loc IS NULL THEN RETURN NULL; END IF;
  d1 := crm_private.gbp_reported_day(loc);
  RETURN jsonb_build_object('on', coalesce((SELECT enabled FROM public.gbp_agent WHERE key = 'master'), false),
    'site', (SELECT k.site_id FROM public.gbp_site_link k WHERE k.location_id = loc LIMIT 1),
    'title', (SELECT title FROM public.gbp_location WHERE id = loc), 'to', d1,
    'cur', CASE WHEN d1 IS NOT NULL THEN crm_private.gbp_totals(ARRAY[loc], d1 - 27, d1) END,
    'prev', CASE WHEN d1 IS NOT NULL THEN crm_private.gbp_totals(ARRAY[loc], d1 - 55, d1 - 28) END,
    'open', (SELECT count(*) FROM public.gbp_action WHERE status = 'proposed' AND (location_id IS NULL OR location_id = loc)),
    'owner', (SELECT count(*) FROM public.gbp_action WHERE status = 'proposed' AND tier = 'owner' AND (location_id IS NULL OR location_id = loc)));
END $$;

-- ---------------------------------------------------------------- privileges and schedule
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['crm_private.gbp_on(text)', 'crm_private.gbp_team_locations()', 'crm_private.gbp_reported_day(uuid)',
    'crm_private.gbp_find(text,uuid,text,text,text,jsonb)', 'crm_private.gbp_policy(text,text)', 'crm_private.gbp_propose(text,uuid,text,text,text,jsonb,int,text,text,text)',
    'crm_private.gbp_agent_analyst()', 'crm_private.gbp_agent_demand()', 'crm_private.gbp_agent_guardian()', 'crm_private.gbp_agent_website()',
    'crm_private.gbp_agent_reputation()', 'crm_private.gbp_agent_competitor_compare()', 'crm_private.gbp_scorecard_make()', 'crm_private.gbp_due(text)',
    'crm_private.gbp_mark(text,text,text)', 'crm_private.gbp_orchestrate(boolean)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
  FOREACH f IN ARRAY ARRAY['public.svc_gbp_agents_work()', 'public.svc_gbp_competitors_save(text,jsonb)', 'public.svc_gbp_research_save(text,text,int,text)',
    'public.svc_gbp_post_draft(uuid,text,text,text,text)', 'public.svc_gbp_agent_mark(text,text,text)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
  END LOOP;
  FOREACH f IN ARRAY ARRAY['public.api_gbp_brain(uuid)', 'public.api_gbp_agent_set(text,boolean,jsonb)', 'public.api_gbp_brain_run()',
    'public.api_gbp_action_decide(bigint,text,text)', 'public.api_gbp_fact_save(uuid,text,text)', 'public.api_gbp_fact_remove(uuid)',
    'public.api_gbp_competitor_set(text,boolean,boolean)', 'public.api_gbp_places_key_save(text)', 'public.api_gbp_home()'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
END $$;

-- Every morning at 06:35 AM IST (after the 05:05 AM IST collection). While the Orchestrator is off this returns at once.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'crm-gbp-brain';
    PERFORM cron.schedule('crm-gbp-brain', '5 1 * * *', 'SELECT crm_private.gbp_orchestrate(false)');
  END IF;
END $$;
