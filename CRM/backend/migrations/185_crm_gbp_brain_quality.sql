-- 185 (applied live 18 Dec 2026, includes 184 and 186): run after 183.
-- 184/185: the last COMPLETE day Google reported (a day with under half the usual views is still being filled in by Google, up to
-- 3 days back), used by the website tab, the older Google My Business page and the agents.
-- 185: Search demand only counts real demand (at least min_impressions searches, no questions, no long sentences).
-- 186: the team data includes the profile's place id (for the review link).
CREATE OR REPLACE FUNCTION crm_private.gbp_reported_day(p_loc uuid) RETURNS date
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE d date; avg14 numeric; v numeric; i int := 0;
BEGIN
  SELECT max(day) INTO d FROM public.gbp_metric_daily WHERE location_id = p_loc AND value > 0;
  IF d IS NULL THEN RETURN NULL; END IF;
  SELECT avg(t) INTO avg14 FROM (SELECT day, sum(value) t FROM public.gbp_metric_daily WHERE location_id = p_loc AND metric LIKE 'BUSINESS\_IMPRESSIONS\_%'
                                   AND day BETWEEN d - 17 AND d - 4 GROUP BY day) x;
  WHILE i < 3 AND coalesce(avg14, 0) >= 10 LOOP
    SELECT coalesce(sum(value), 0) INTO v FROM public.gbp_metric_daily WHERE location_id = p_loc AND day = d AND metric LIKE 'BUSINESS\_IMPRESSIONS\_%';
    EXIT WHEN v >= avg14 * 0.5;
    d := d - 1; i := i + 1;
  END LOOP;
  RETURN d;
END $$;
REVOKE ALL ON FUNCTION crm_private.gbp_reported_day(uuid) FROM PUBLIC, anon, authenticated;

UPDATE public.gbp_agent SET config = config || '{"min_impressions": 10}' WHERE key = 'demand' AND NOT config ? 'min_impressions';

CREATE OR REPLACE FUNCTION crm_private.gbp_agent_demand() RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE loc uuid; km date; corpus text; g record; n int := 0; mx int; mi int;
BEGIN
  SELECT coalesce((config->>'max_gaps')::int, 8), coalesce((config->>'min_impressions')::int, 10) INTO mx, mi FROM public.gbp_agent WHERE key = 'demand';
  FOR loc IN SELECT * FROM crm_private.gbp_team_locations() LOOP
    SELECT max(month) INTO km FROM public.gbp_keyword_monthly WHERE location_id = loc;
    CONTINUE WHEN km IS NULL;
    SELECT lower(coalesce(l.title, '') || ' ' || coalesce(l.category, '') || ' ' || coalesce(l.address, '') || ' ' || coalesce(l.details->>'description', '') || ' ' ||
             coalesce((SELECT string_agg(x, ' ') FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(l.details->'more_categories') = 'array' THEN l.details->'more_categories' ELSE '[]' END) x), '') || ' ' ||
             coalesce((SELECT string_agg(p.summary, ' ') FROM public.gbp_post p WHERE p.location_id = l.id AND p.created_at > now() - interval '180 days'), ''))
      INTO corpus FROM public.gbp_location l WHERE l.id = loc;
    FOR g IN SELECT q.k, q.v FROM (
        SELECT c.keyword k, c.impressions v FROM public.gbp_keyword_monthly c WHERE c.location_id = loc AND c.month = km AND c.impressions >= mi) q
       WHERE q.k !~ '[?]' AND array_length(regexp_split_to_array(btrim(q.k), '\s+'), 1) <= 6
         AND EXISTS (SELECT 1 FROM regexp_split_to_table(lower(q.k), '[^[:alnum:]]+') w
                      WHERE length(w) >= 3 AND w NOT IN ('near', 'the', 'and', 'for', 'best', 'top', 'with', 'from', 'nearby', 'centre', 'center', 'institute', 'academy')
                        AND position(w IN corpus) = 0)
         AND q.k !~* '(airborne|indira|skyline|rajiv gandhi)'
       ORDER BY q.v DESC LIMIT mx LOOP
      PERFORM crm_private.gbp_find('demand', loc, 'watch', 'Not covered: ' || g.k,
        format('%s searches in %s showed the profile for "%s", but the profile never says it.', g.v, to_char(km, 'Mon YYYY'), g.k),
        jsonb_build_object('keyword', g.k, 'impressions', g.v, 'month', km));
      n := n + 1;
    END LOOP;
  END LOOP;
  RETURN CASE WHEN n = 0 THEN 'Every search with real volume is covered' ELSE n || ' uncovered search(es)' END;
END $$;
REVOKE ALL ON FUNCTION crm_private.gbp_agent_demand() FROM PUBLIC, anon, authenticated;

DO $$
DECLARE def text;
BEGIN
  SELECT pg_get_functiondef('public.api_gbp_site(uuid)'::regprocedure) INTO def;
  IF position('gbp_reported_day(x)' IN def) = 0 THEN
    def := regexp_replace(def, 'SELECT max\(day\) INTO d1 FROM public\.gbp_metric_daily WHERE location_id = ANY \(ids\)( AND value > 0)?;', 'SELECT max(crm_private.gbp_reported_day(x)) INTO d1 FROM unnest(ids) x;');
    EXECUTE def;
  END IF;
  SELECT pg_get_functiondef('public.api_gbp_overview(uuid,int)'::regprocedure) INTO def;
  IF position('gbp_reported_day(x)' IN def) = 0 THEN
    def := regexp_replace(def, 'SELECT max\(day\) INTO last_day FROM public\.gbp_metric_daily WHERE location_id = ANY \(ids\)( AND value > 0)?;', 'SELECT max(crm_private.gbp_reported_day(x)) INTO last_day FROM unnest(ids) x;');
    EXECUTE def;
  END IF;
  SELECT pg_get_functiondef('public.api_gbp_brain(uuid)'::regprocedure) INTO def;
  IF position('''place_id'', l.place_id' IN def) = 0 THEN
    def := replace(def, '''me'', (SELECT jsonb_build_object(''title'', l.title, ''rating''', '''me'', (SELECT jsonb_build_object(''title'', l.title, ''place_id'', l.place_id, ''rating''');
    EXECUTE def;
  END IF;
END $$;
