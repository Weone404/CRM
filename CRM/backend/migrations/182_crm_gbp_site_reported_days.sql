-- 182: the Business Profile tab ends its periods on the last day Google has actually reported (Google publishes a few days late
-- and the collector stores the not-yet-reported days as 0), so no false drop is shown. Applied live 18 Dec 2026.
DO $$
DECLARE def text;
BEGIN
  SELECT pg_get_functiondef('public.api_gbp_site(uuid)'::regprocedure) INTO def;
  def := replace(def, 'SELECT max(day) INTO d1 FROM public.gbp_metric_daily WHERE location_id = ANY (ids);',
                      'SELECT max(day) INTO d1 FROM public.gbp_metric_daily WHERE location_id = ANY (ids) AND value > 0;');
  IF position('AND value > 0;' IN def) = 0 THEN RAISE EXCEPTION 'patch target not found'; END IF;
  EXECUTE def;
END $$;
