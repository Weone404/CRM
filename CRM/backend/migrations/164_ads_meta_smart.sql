-- 164 Meta Ads: smart money split, tired-ad refresh and the lead grading helper (owner decisions, 11 Dec 2026).
--  * Good lead = Qualified or further (not lost, not invalid) OR a NIOS-route lead that reached Interested or further.
--    Until the account has 10 good leads in 28 days, reels are compared on cost per Meta lead instead (owner's choice).
--  * Money split (crm_private.ads_meta_allocate, daily 11:20 IST after the Lead Analyst): the total never changes. Meta splits a
--    campaign budget only between ad sets, and needs about Rs 94 a day per ad set, so the levers are: pause the weakest reel
--    (its ad set's money then goes to the reels left), or cap the losing ad set's daily spend (never under the floor) so the
--    winning ad set gets the rest. A reel is judged only after Rs 300 spent, 5 called leads and 3 days. At most one change per
--    3 days, a cap moves at most 20% at a time, never the last running reel. Changes run on their own (owner: "auto within
--    limits") and are logged with the reason; each can be undone (api_ads_meta_alloc_undo).
--  * Tired reel (crm_private.ads_meta_fatigue_tick, same morning): last 7 days vs the 7 before, cost per lead up 30% or more
--    and click rate down 20% or more, with enough data. A fresh reel in the same style is queued for Reel Studio (made, then
--    waits for the owner's approval like every reel). At most one per reel every 14 days.
--  * Lead grading helper: every Meta form lead gets a pre-grade from its answers (Likely qualified / NIOS route / Needs check /
--    Just exploring) with the Qualified form pre-filled; the counsellor confirms or changes it after the call.
--  * Teach Meta good leads: Qualified leads already go to Meta (Conversions API, migration 100; never NIOS-route, 126).
--    api_ads_meta_smart shows how many went in 28 days against the 20 needed before switching ads to Meta's quality-lead goal.
-- Undo: 164_ads_meta_smart_down.sql.

ALTER TABLE public.ads_meta_action DROP CONSTRAINT IF EXISTS ads_meta_action_source_check;
ALTER TABLE public.ads_meta_action ADD CONSTRAINT ads_meta_action_source_check CHECK (source IN ('user', 'rule', 'test', 'agent', 'allocator'));
ALTER TABLE public.ads_lead ADD COLUMN IF NOT EXISTS pregrade jsonb;

CREATE TABLE IF NOT EXISTS public.ads_meta_alloc_log (
  id bigserial PRIMARY KEY,
  day date NOT NULL DEFAULT (now() AT TIME ZONE 'Asia/Kolkata')::date,
  kind text NOT NULL CHECK (kind IN ('pause_ad', 'pause_adset', 'cap', 'uncap', 'hold', 'refresh', 'undo')),
  object_id text, object_name text,
  why text NOT NULL,
  data jsonb NOT NULL DEFAULT '{}',
  action_id bigint,
  created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS idx_ads_meta_alloc_log_day ON public.ads_meta_alloc_log (day DESC, id DESC);
ALTER TABLE public.ads_meta_alloc_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ads_meta_alloc_log FROM anon, authenticated;

INSERT INTO public.ads_config (key, value) VALUES
  ('meta_alloc_on', 'true'), ('meta_alloc_floor', '94'), ('meta_alloc_step', '0.2'), ('meta_alloc_good_min', '10'),
  ('meta_alloc_shift_x', '1.25'), ('meta_fatigue_on', 'true'), ('meta_teach_min', '20')
ON CONFLICT (key) DO NOTHING;

-- ---------------------------------------------------------------- the lead grading helper
-- Pre-grade from the latest enquiry's form answers. Never changes a stage itself.
CREATE OR REPLACE FUNCTION crm_private.ads_lead_pregrade_calc(p_lead uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE e record; qa jsonb; who text; c12 text; st text; fund text; g text; why jsonb := '[]'; pre jsonb := '{}';
BEGIN
  SELECT x.id, x.payload_extra, coalesce(x.touch->>'form_id', x.reported_first_touch->>'form_id',
         (SELECT r.form_id FROM public.ads_meta_lead_raw r WHERE r.lead_id = p_lead LIMIT 1)) AS form_id
    INTO e FROM public.ads_enquiry x WHERE x.ads_lead_id = p_lead AND x.payload_extra ? 'meta_answers'
   ORDER BY x.received_at DESC, x.id DESC LIMIT 1;
  IF e.id IS NULL THEN RETURN NULL; END IF;
  qa := crm_private.ads_meta_answer_text(e.form_id, e.payload_extra->'meta_answers');
  SELECT max(replace(a->>'a', '_', ' ')) FILTER (WHERE replace(a->>'q', '_', ' ') ~* 'who.*(fill|form)'),
         max(replace(a->>'a', '_', ' ')) FILTER (WHERE replace(a->>'q', '_', ' ') ~* '(class\s*12|12th)'),
         max(replace(a->>'a', '_', ' ')) FILTER (WHERE replace(a->>'q', '_', ' ') ~* '(start|join|begin)'),
         max(replace(a->>'a', '_', ' ')) FILTER (WHERE replace(a->>'q', '_', ' ') ~* '(fund|pay|finance|loan)')
    INTO who, c12, st, fund FROM jsonb_array_elements(coalesce(qa, '[]')) a;
  IF c12 IS NULL AND st IS NULL THEN RETURN NULL; END IF;
  IF c12 ~* 'other\s+subjects?' THEN
    g := 'nios_route'; why := why || to_jsonb('Class 12 without Physics & Maths: NIOS route'::text);
  ELSIF st ~* 'explor' THEN
    g := 'exploring'; why := why || to_jsonb('Just exploring'::text);
  ELSIF c12 ~* '(physics|graduate|currently)' AND (st ~* '(1\s*month|1\s*-\s*3)' OR c12 ~* 'currently') AND coalesce(fund, '') !~* 'still' THEN
    g := 'likely_qualified';
    why := why || to_jsonb(format('%s; start %s', c12, lower(coalesce(st, 'not given'))));
  ELSE
    g := 'needs_check';
    IF st ~* '3\s*-\s*6' THEN why := why || to_jsonb('Wants to start in 3-6 months'::text); END IF;
    IF fund ~* 'still' THEN why := why || to_jsonb('Funding not worked out yet'::text); END IF;
    IF c12 IS NULL THEN why := why || to_jsonb('Class 12 status not given'::text); END IF;
  END IF;
  IF fund IS NOT NULL AND g <> 'nios_route' THEN why := why || to_jsonb('Funding: ' || fund); END IF;
  IF who IS NOT NULL THEN why := why || to_jsonb('Form filled by: ' || who); END IF;
  pre := jsonb_strip_nulls(jsonb_build_object(
    'pcm', CASE WHEN c12 ~* 'physics' THEN 'Yes' WHEN c12 ~* 'other' THEN 'No' END,
    'age', CASE WHEN who ~* '18' THEN 'Yes' END,
    'course', CASE WHEN g = 'nios_route' THEN 'NIOS Physics & Maths, then CPL' ELSE 'CPL' END,
    'start', st,
    'note', nullif(concat_ws('; ', 'From the form: ' || c12, CASE WHEN fund IS NOT NULL THEN 'funding: ' || fund END,
                             CASE WHEN who IS NOT NULL THEN 'filled by: ' || who END), '')));
  RETURN jsonb_build_object('grade', g, 'why', why, 'prefill', pre, 'at', now());
END $$;

CREATE OR REPLACE FUNCTION crm_private.ads_lead_pregrade_set() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE p jsonb;
BEGIN
  IF NEW.ads_lead_id IS NULL OR NOT (NEW.payload_extra ? 'meta_answers') THEN RETURN NULL; END IF;
  BEGIN
    p := crm_private.ads_lead_pregrade_calc(NEW.ads_lead_id);
    IF p IS NOT NULL THEN UPDATE public.ads_lead SET pregrade = p WHERE id = NEW.ads_lead_id; END IF;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'ads_lead_pregrade_set: %', SQLERRM;   -- the enquiry is kept either way
  END;
  RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS trg_ads_lead_pregrade ON public.ads_enquiry;
CREATE TRIGGER trg_ads_lead_pregrade AFTER INSERT ON public.ads_enquiry FOR EACH ROW EXECUTE FUNCTION crm_private.ads_lead_pregrade_set();

UPDATE public.ads_lead l SET pregrade = crm_private.ads_lead_pregrade_calc(l.id)
 WHERE l.pregrade IS NULL AND EXISTS (SELECT 1 FROM public.ads_enquiry e WHERE e.ads_lead_id = l.id AND e.payload_extra ? 'meta_answers');

-- the lead card gets its pre-grade (wrapper over 089's api_ads_lead)
DO $$
BEGIN
  IF to_regprocedure('public.api_ads_lead_v163(uuid)') IS NULL THEN
    ALTER FUNCTION public.api_ads_lead(uuid) RENAME TO api_ads_lead_v163;
  END IF;
END $$;
CREATE OR REPLACE FUNCTION public.api_ads_lead(p_lead uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r jsonb := public.api_ads_lead_v163(p_lead);
BEGIN
  IF r IS NULL OR jsonb_typeof(r) <> 'object' THEN RETURN r; END IF;
  RETURN r || jsonb_build_object('pregrade', (SELECT l.pregrade FROM public.ads_lead l WHERE l.id = p_lead),
                                 'track', (SELECT l.track FROM public.ads_lead l WHERE l.id = p_lead));
END $$;

-- ---------------------------------------------------------------- shared numbers
-- Per running ad over 28 days: 153's facts plus NIOS-route good leads, and the measure used to compare reels.
CREATE OR REPLACE FUNCTION crm_private.ads_meta_smart_facts() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  WITH f AS (SELECT x FROM jsonb_array_elements(crm_private.ads_meta_ad_facts(28)) x),
  n AS (SELECT a.ad_id, count(*) nios_good
          FROM public.ads_meta_lead_archive a
          JOIN public.ads_lead l ON l.id = a.ads_lead_id AND l.deleted_at IS NULL
          JOIN public.ads_stage_def sd ON sd.pipeline = l.pipeline AND sd.stage = l.stage
         WHERE l.track = 'nios' AND sd.ord >= 30 AND sd.ord < 40 AND l.stage <> 'lost' AND l.invalid_reason IS NULL
           AND coalesce(a.created_time, a.created_at) >= now() - interval '28 days'
         GROUP BY a.ad_id),
  t AS (SELECT sum((x->>'good')::int) + coalesce((SELECT sum(nios_good) FROM n), 0) AS good_all FROM f),
  b AS (SELECT (t.good_all >= coalesce(nullif(crm_private.ads_cfg('meta_alloc_good_min'), '')::int, 10)) AS by_good, t.good_all FROM t)
  SELECT jsonb_build_object('by_good', b.by_good, 'good_all', b.good_all, 'ads', coalesce(jsonb_agg(
      f.x || jsonb_build_object('good_all', (f.x->>'good')::int + coalesce(n.nios_good, 0),
        'measure', CASE WHEN b.by_good THEN CASE WHEN (f.x->>'good')::int + coalesce(n.nios_good, 0) > 0
                                                 THEN round((f.x->>'spend')::numeric / ((f.x->>'good')::int + coalesce(n.nios_good, 0))) END
                        ELSE CASE WHEN (f.x->>'meta_leads')::int > 0 THEN round((f.x->>'spend')::numeric / (f.x->>'meta_leads')::int) END END,
        'judged', (f.x->>'spend')::numeric >= coalesce(nullif(crm_private.ads_cfg('meta_analyst_min_spend'), '')::numeric, 300)
                  AND (f.x->>'called')::int >= coalesce(nullif(crm_private.ads_cfg('meta_analyst_min_called'), '')::int, 5)
                  AND (f.x->>'spend_days')::int >= 3)
      ORDER BY (f.x->>'spend')::numeric DESC) FILTER (WHERE f.x IS NOT NULL), '[]'))
    FROM b LEFT JOIN f ON true LEFT JOIN n ON n.ad_id = f.x->>'ad_id'
   GROUP BY b.by_good, b.good_all
$$;

-- the campaign budget the allocator works inside (the last one the CRM set and Meta read back)
CREATE OR REPLACE FUNCTION crm_private.ads_meta_campaign_daily(p_campaign text) RETURNS numeric
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT (a.after->>'daily_budget')::numeric FROM public.ads_meta_action a
   WHERE a.object_id = p_campaign AND a.kind = 'campaign_budget' AND a.after ? 'daily_budget' AND a.after->>'daily_budget' IS NOT NULL
   ORDER BY a.id DESC LIMIT 1 $$;

-- an allocator change runs on its own: requested, approved by the system, sent by the next meta_actions run
CREATE OR REPLACE FUNCTION crm_private.ads_meta_alloc_act(p_level text, p_object text, p_kind text, p_params jsonb, p_why text,
  p_log_kind text, p_name text, p_data jsonb) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE aid bigint;
BEGIN
  aid := crm_private.ads_meta_action_add(p_level, p_object, p_kind, p_params, left('Money split: ' || p_why, 500), 'allocator', NULL, NULL, NULL);
  IF aid IS NULL THEN RETURN NULL; END IF;
  UPDATE public.ads_meta_action SET status = 'approved', auto = true, decided_at = now() WHERE id = aid;
  INSERT INTO public.ads_meta_alloc_log (kind, object_id, object_name, why, data, action_id) VALUES (p_log_kind, p_object, p_name, p_why, p_data, aid);
  RETURN aid;
END $$;

-- ---------------------------------------------------------------- the daily money split
CREATE OR REPLACE FUNCTION crm_private.ads_meta_allocate() RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE sf jsonb := crm_private.ads_meta_smart_facts(); ads jsonb; best jsonb; worst jsonb; cool int; worse numeric; shift numeric;
        floor_ numeric; step numeric; camp text; budget numeric; w jsonb; l jsonb; n_set int; n_in_set int; cap numeric; avg7 numeric;
        unit text; prev_cap numeric;
BEGIN
  IF coalesce(crm_private.ads_cfg('meta_alloc_on'), 'true') <> 'true' THEN RETURN 'switched off'; END IF;
  IF crm_private.ads_platform_paused('meta') THEN RETURN 'Meta emergency stop is on'; END IF;
  cool := coalesce(nullif(crm_private.ads_cfg('meta_analyst_cooldown_days'), '')::int, 3);
  worse := coalesce(nullif(crm_private.ads_cfg('meta_analyst_worse_x'), '')::numeric, 1.5);
  shift := coalesce(nullif(crm_private.ads_cfg('meta_alloc_shift_x'), '')::numeric, 1.25);
  floor_ := coalesce(nullif(crm_private.ads_cfg('meta_alloc_floor'), '')::numeric, 94);
  step := coalesce(nullif(crm_private.ads_cfg('meta_alloc_step'), '')::numeric, 0.2);
  unit := CASE WHEN (sf->>'by_good')::boolean THEN 'good lead' ELSE 'lead' END;
  IF EXISTS (SELECT 1 FROM public.ads_meta_alloc_log WHERE kind NOT IN ('hold', 'refresh') AND created_at > now() - make_interval(days => cool)) THEN
    RETURN format('waiting: the last change was less than %s days ago', cool);
  END IF;
  IF EXISTS (SELECT 1 FROM public.ads_meta_action WHERE status IN ('pending', 'approved', 'executing') AND kind IN ('campaign_budget', 'budget')) THEN
    RETURN 'waiting: a budget change is already in progress';
  END IF;
  SELECT jsonb_agg(x) INTO ads FROM jsonb_array_elements(sf->'ads') x WHERE x->>'status' = 'ACTIVE' AND (x->>'judged')::boolean AND x->>'measure' IS NOT NULL;
  -- 1. pause the weakest reel when it is clearly worse than the best
  IF jsonb_array_length(coalesce(ads, '[]')) >= 2 THEN
    SELECT x INTO best FROM jsonb_array_elements(ads) x ORDER BY (x->>'measure')::numeric ASC LIMIT 1;
    SELECT x INTO worst FROM jsonb_array_elements(ads) x ORDER BY (x->>'measure')::numeric DESC LIMIT 1;
    IF (worst->>'measure')::numeric >= worse * (best->>'measure')::numeric THEN
      SELECT count(*) INTO n_in_set FROM public.ads_meta_object o
       WHERE o.level = 'ad' AND upper(coalesce(o.status, '')) = 'ACTIVE' AND o.adset_ext = worst->>'adset_id';
      SELECT count(DISTINCT o.adset_ext) INTO n_set FROM public.ads_meta_object o
       WHERE o.level = 'ad' AND upper(coalesce(o.status, '')) = 'ACTIVE' AND o.campaign_ext = worst->>'campaign_id';
      IF n_in_set > 1 THEN
        PERFORM crm_private.ads_meta_alloc_act('ad', worst->>'ad_id', 'pause', '{}',
          format('"%s" costs ₹%s per %s against ₹%s for "%s" (%s× worse); its money goes to the reels left in its ad set',
                 worst->>'name', worst->>'measure', unit, best->>'measure', best->>'name', round((worst->>'measure')::numeric / (best->>'measure')::numeric, 1)),
          'pause_ad', worst->>'name', jsonb_build_object('worst', worst, 'best', best, 'unit', unit));
        RETURN 'paused the weakest reel';
      ELSIF n_set > 1 THEN
        PERFORM crm_private.ads_meta_alloc_act('adset', worst->>'adset_id', 'pause', '{}',
          format('"%s" (alone in its ad set) costs ₹%s per %s against ₹%s for "%s"; its ad set is paused so the campaign money goes to the better reels',
                 worst->>'name', worst->>'measure', unit, best->>'measure', best->>'name'),
          'pause_adset', worst->>'name', jsonb_build_object('worst', worst, 'best', best, 'unit', unit));
        RETURN 'paused the weakest ad set';
      END IF;
    END IF;
  END IF;
  -- 2. shift money between ad sets of one campaign budget with a spend cap on the losing ad set
  FOR camp IN SELECT DISTINCT x->>'campaign_id' FROM jsonb_array_elements(coalesce(ads, '[]')) x LOOP
    budget := crm_private.ads_meta_campaign_daily(camp);
    CONTINUE WHEN budget IS NULL;
    WITH s AS (SELECT x->>'adset_id' AS adset, sum((x->>'spend')::numeric) spend,
                      sum(CASE WHEN unit = 'good lead' THEN (x->>'good_all')::numeric ELSE (x->>'meta_leads')::numeric END) res
                 FROM jsonb_array_elements(ads) x WHERE x->>'campaign_id' = camp GROUP BY 1 HAVING sum(CASE WHEN unit = 'good lead' THEN (x->>'good_all')::numeric ELSE (x->>'meta_leads')::numeric END) > 0)
    SELECT (SELECT to_jsonb(s1) FROM s s1 ORDER BY s1.spend / s1.res ASC LIMIT 1), (SELECT to_jsonb(s2) FROM s s2 ORDER BY s2.spend / s2.res DESC LIMIT 1),
           (SELECT count(*) FROM s) INTO w, l, n_set;
    CONTINUE WHEN n_set < 2 OR w->>'adset' = l->>'adset';
    CONTINUE WHEN (l->>'spend')::numeric / (l->>'res')::numeric < shift * (w->>'spend')::numeric / (w->>'res')::numeric;
    -- a cap the allocator put on the winner earlier comes off first
    SELECT (g.data->>'cap')::numeric INTO prev_cap FROM public.ads_meta_alloc_log g
     WHERE g.object_id = w->>'adset' AND g.kind IN ('cap', 'uncap') ORDER BY g.id DESC LIMIT 1;
    IF prev_cap > 0 THEN
      PERFORM crm_private.ads_meta_alloc_act('campaign', camp, 'campaign_budget',
        jsonb_build_object('daily', budget, 'limits', jsonb_build_array(jsonb_build_object('adset_id', w->>'adset', 'max', 0))),
        format('the better ad set gets its ₹%s cap removed (₹%s vs ₹%s per %s)', prev_cap,
               round((w->>'spend')::numeric / (w->>'res')::numeric), round((l->>'spend')::numeric / (l->>'res')::numeric), unit),
        'uncap', (SELECT name FROM public.ads_meta_object WHERE level = 'adset' AND external_id = w->>'adset'),
        jsonb_build_object('adset', w->>'adset', 'cap', 0, 'prev_cap', prev_cap, 'campaign', camp, 'budget', budget));
      RETURN 'removed the cap on the better ad set';
    END IF;
    SELECT coalesce(sum(d.spend), 0) / 7 INTO avg7 FROM public.ads_meta_ad_day d
     WHERE d.adset_ext = l->>'adset' AND d.day >= (now() AT TIME ZONE 'Asia/Kolkata')::date - 7 AND d.day < (now() AT TIME ZONE 'Asia/Kolkata')::date;
    SELECT (g.data->>'cap')::numeric INTO prev_cap FROM public.ads_meta_alloc_log g
     WHERE g.object_id = l->>'adset' AND g.kind IN ('cap', 'uncap') ORDER BY g.id DESC LIMIT 1;
    cap := greatest(floor_, round(least(coalesce(nullif(prev_cap, 0), avg7), avg7) * (1 - step)));
    IF cap >= budget OR cap >= avg7 - 1 OR cap = prev_cap THEN
      INSERT INTO public.ads_meta_alloc_log (kind, object_id, object_name, why, data)
      VALUES ('hold', l->>'adset', (SELECT name FROM public.ads_meta_object WHERE level = 'adset' AND external_id = l->>'adset'),
              format('the weaker ad set already spends about ₹%s a day, at Meta''s floor of ₹%s; nothing more to shift without pausing a reel', round(avg7), floor_),
              jsonb_build_object('adset', l->>'adset', 'avg7', round(avg7)));
      RETURN 'holding: the weaker ad set is at the floor';
    END IF;
    PERFORM crm_private.ads_meta_alloc_act('campaign', camp, 'campaign_budget',
      jsonb_build_object('daily', budget, 'limits', jsonb_build_array(jsonb_build_object('adset_id', l->>'adset', 'max', cap))),
      format('the weaker ad set costs ₹%s per %s against ₹%s: it is capped at ₹%s a day (was about ₹%s), the rest of the ₹%s goes to the better one',
             round((l->>'spend')::numeric / (l->>'res')::numeric), unit, round((w->>'spend')::numeric / (w->>'res')::numeric), cap, round(avg7), budget),
      'cap', (SELECT name FROM public.ads_meta_object WHERE level = 'adset' AND external_id = l->>'adset'),
      jsonb_build_object('adset', l->>'adset', 'cap', cap, 'prev_cap', prev_cap, 'avg7', round(avg7), 'campaign', camp, 'budget', budget));
    RETURN 'capped the weaker ad set';
  END LOOP;
  RETURN 'no change: no reel is clearly better or worse yet';
END $$;

-- ---------------------------------------------------------------- tired reels
CREATE OR REPLACE FUNCTION crm_private.ads_meta_fatigue_tick() RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r record; sid bigint; k text; it public.content_item; made int := 0; today date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
BEGIN
  IF coalesce(crm_private.ads_cfg('meta_fatigue_on'), 'true') <> 'true' OR crm_private.ads_platform_paused('meta') THEN RETURN 0; END IF;
  FOR r IN
    WITH w AS (SELECT d.ad_ext,
                 sum(d.spend) FILTER (WHERE d.day >= today - 7) s1, sum(d.leads) FILTER (WHERE d.day >= today - 7) l1,
                 sum(d.link_clicks) FILTER (WHERE d.day >= today - 7) c1, sum(d.impressions) FILTER (WHERE d.day >= today - 7) i1,
                 sum(d.spend) FILTER (WHERE d.day < today - 7) s0, sum(d.leads) FILTER (WHERE d.day < today - 7) l0,
                 sum(d.link_clicks) FILTER (WHERE d.day < today - 7) c0, sum(d.impressions) FILTER (WHERE d.day < today - 7) i0
                 FROM public.ads_meta_ad_day d WHERE d.day >= today - 14 AND d.day < today GROUP BY d.ad_ext)
    SELECT w.*, o.name FROM w JOIN public.ads_meta_object o ON o.level = 'ad' AND o.external_id = w.ad_ext AND upper(coalesce(o.status, '')) = 'ACTIVE'
     WHERE coalesce(w.s0, 0) >= 200 AND coalesce(w.l0, 0) >= 3 AND coalesce(w.s1, 0) >= 200 AND coalesce(w.i0, 0) > 0 AND coalesce(w.i1, 0) > 0
       AND (w.l1 = 0 OR (w.s1 / w.l1) >= 1.3 * (w.s0 / w.l0))
       AND (w.c1::numeric / w.i1) <= 0.8 * (w.c0::numeric / w.i0)
  LOOP
    CONTINUE WHEN EXISTS (SELECT 1 FROM public.content_item c WHERE c.brief->>'refresh_of' = r.ad_ext AND c.created_at > now() - interval '14 days');
    -- the reel behind this ad: the strategy step that made it, then that creative's posted item or plan brief
    sid := NULL; k := NULL; it := NULL;
    SELECT st.id, split_part(e.key, ':', 3) INTO sid, k FROM public.ads_meta_strategy st, jsonb_each(coalesce(st.build->'steps', '{}')) e
     WHERE e.key LIKE 'ad:%' AND e.value->>'id' = r.ad_ext LIMIT 1;
    IF k IS NOT NULL THEN SELECT * INTO it FROM public.content_item c WHERE c.strategy_id = sid AND c.creative_key = k ORDER BY c.id DESC LIMIT 1; END IF;
    INSERT INTO public.content_item (kind, source, title, brief, slot, status)
    VALUES ('ad_video', 'strategy', left('Fresh take: ' || coalesce(it.title, r.name), 200),
      (coalesce(it.brief, '{}') - 'script' - 'outline' - 'primary_text') || jsonb_build_object(
        'refresh_of', r.ad_ext,
        'angle', 'A fresh version of a reel that is getting tired (cost per lead up and fewer clicks in the last 7 days). Keep its format, '
                 || 'promise and audience; write a new first line, new examples and new on-screen text. Original angle: ' || coalesce(it.brief->>'angle', r.name),
        'evidence', jsonb_build_array(jsonb_build_object('signal', 'tired reel', 'detail',
          format('last 7 days ₹%s for %s leads, the 7 before ₹%s for %s leads', round(r.s1), r.l1, round(r.s0), r.l0)))),
      now(), 'planned');
    INSERT INTO public.ads_meta_alloc_log (kind, object_id, object_name, why, data)
    VALUES ('refresh', r.ad_ext, r.name,
            format('"%s" is getting tired: ₹%s per lead in the last 7 days against ₹%s before, and fewer clicks. A fresh reel in the same style was sent to Reel Studio; it waits for your approval.',
                   r.name, CASE WHEN r.l1 > 0 THEN round(r.s1 / r.l1)::text ELSE 'no leads at ₹' || round(r.s1) END, round(r.s0 / r.l0)),
            jsonb_build_object('s1', r.s1, 'l1', r.l1, 's0', r.s0, 'l0', r.l0));
    made := made + 1;
  END LOOP;
  RETURN made;
END $$;

CREATE OR REPLACE FUNCTION crm_private.ads_meta_smart_tick() RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE a text; f int;
BEGIN
  BEGIN a := crm_private.ads_meta_allocate(); EXCEPTION WHEN OTHERS THEN a := 'error: ' || SQLERRM; END;
  BEGIN f := crm_private.ads_meta_fatigue_tick(); EXCEPTION WHEN OTHERS THEN f := -1; RAISE WARNING 'fatigue: %', SQLERRM; END;
  RETURN a || CASE WHEN f > 0 THEN format('; %s fresh reel(s) queued', f) ELSE '' END;
END $$;

-- ---------------------------------------------------------------- screen
CREATE OR REPLACE FUNCTION public.api_ads_meta_smart() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE sf jsonb;
BEGIN
  PERFORM crm_private.ads_require_view();
  sf := crm_private.ads_meta_smart_facts();
  RETURN jsonb_build_object(
    'by_good', sf->'by_good', 'good_all', sf->'good_all', 'good_min', coalesce(nullif(crm_private.ads_cfg('meta_alloc_good_min'), '')::int, 10),
    'on', coalesce(crm_private.ads_cfg('meta_alloc_on'), 'true') = 'true',
    'reels', (SELECT coalesce(jsonb_object_agg(x->>'ad_id', jsonb_build_object('measure', x->'measure', 'judged', x->'judged', 'good_all', x->'good_all',
                 'spend', x->'spend', 'called', x->'called')), '{}') FROM jsonb_array_elements(sf->'ads') x),
    'log', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'day', g.day, 'kind', g.kind, 'object_id', g.object_id, 'name', g.object_name,
                 'why', g.why, 'action_id', g.action_id, 'status', a.status, 'error', a.error,
                 'undone', EXISTS (SELECT 1 FROM public.ads_meta_alloc_log u WHERE u.kind = 'undo' AND (u.data->>'of')::bigint = g.id))
                 ORDER BY g.id DESC), '[]')
              FROM (SELECT * FROM public.ads_meta_alloc_log ORDER BY id DESC LIMIT 20) g LEFT JOIN public.ads_meta_action a ON a.id = g.action_id),
    'pregrade', (SELECT jsonb_build_object('likely', count(*) FILTER (WHERE l.pregrade->>'grade' = 'likely_qualified'),
                   'nios', count(*) FILTER (WHERE l.pregrade->>'grade' = 'nios_route'))
                   FROM public.ads_lead l JOIN public.ads_stage_def sd ON sd.pipeline = l.pipeline AND sd.stage = l.stage
                  WHERE l.deleted_at IS NULL AND l.pregrade IS NOT NULL AND sd.ord < 40 AND l.stage <> 'lost' AND l.invalid_reason IS NULL
                    AND l.created_at > now() - interval '28 days'),
    'teach', jsonb_build_object('sent_28d', (SELECT count(*) FROM public.ads_meta_capi_uploads u
                 WHERE u.source = 'instant_form' AND u.stage = 'qualified' AND u.status = 'sent' AND u.sent_at > now() - interval '28 days'),
                 'needed', coalesce(nullif(crm_private.ads_cfg('meta_teach_min'), '')::int, 20)));
END $$;

CREATE OR REPLACE FUNCTION public.api_ads_meta_alloc_undo(p_id bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE g public.ads_meta_alloc_log; a public.ads_meta_action; nid bigint;
BEGIN
  PERFORM crm_private.ads_require_view();
  IF NOT crm_private.ads_can_approve() THEN RAISE EXCEPTION 'Only approvers can undo changes' USING ERRCODE = 'PT403'; END IF;
  SELECT * INTO g FROM public.ads_meta_alloc_log WHERE id = p_id;
  IF g.id IS NULL OR g.action_id IS NULL THEN RAISE EXCEPTION 'Nothing to undo' USING ERRCODE = 'PT404'; END IF;
  IF EXISTS (SELECT 1 FROM public.ads_meta_alloc_log u WHERE u.kind = 'undo' AND (u.data->>'of')::bigint = g.id) THEN
    RAISE EXCEPTION 'Already undone' USING ERRCODE = 'PT409'; END IF;
  SELECT * INTO a FROM public.ads_meta_action WHERE id = g.action_id;
  IF a.status IN ('pending', 'approved') THEN
    UPDATE public.ads_meta_action SET status = 'cancelled', error = 'Undone by the owner before it ran', executed_at = now() WHERE id = a.id;
  ELSIF a.status = 'done' THEN
    IF a.kind = 'pause' THEN
      nid := crm_private.ads_meta_action_add(a.level, a.object_id, 'activate', '{}', 'Undo of the money split change', 'user', NULL, NULL, auth.uid());
    ELSIF a.kind = 'campaign_budget' THEN
      nid := crm_private.ads_meta_action_add('campaign', a.object_id, 'campaign_budget',
        jsonb_build_object('daily', a.params->'daily', 'limits', jsonb_build_array(jsonb_build_object('adset_id', g.data->>'adset', 'max', coalesce((g.data->>'prev_cap')::numeric, 0)))),
        'Undo of the money split change', 'user', NULL, NULL, auth.uid());
    END IF;
    IF nid IS NULL THEN RAISE EXCEPTION 'A change for this is already waiting' USING ERRCODE = 'PT409'; END IF;
    UPDATE public.ads_meta_action SET status = 'approved', approved_by = auth.uid(), decided_at = now() WHERE id = nid;
  ELSE
    RAISE EXCEPTION 'That change did not go through, so there is nothing to undo' USING ERRCODE = 'PT409';
  END IF;
  INSERT INTO public.ads_meta_alloc_log (kind, object_id, object_name, why, data, action_id)
  VALUES ('undo', g.object_id, g.object_name, 'Undone by the owner: ' || g.why, jsonb_build_object('of', g.id, 'adset', g.data->>'adset', 'cap', coalesce((g.data->>'prev_cap')::numeric, 0)), nid);
  -- the owner's undo also starts the cool-down, so the allocator does not redo it the next morning
  RETURN jsonb_build_object('ok', true, 'action_id', nid);
END $$;

REVOKE ALL ON FUNCTION crm_private.ads_lead_pregrade_calc(uuid), crm_private.ads_meta_smart_facts(), crm_private.ads_meta_campaign_daily(text),
  crm_private.ads_meta_alloc_act(text, text, text, jsonb, text, text, text, jsonb), crm_private.ads_meta_allocate(), crm_private.ads_meta_fatigue_tick(),
  crm_private.ads_meta_smart_tick() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.api_ads_meta_smart(), public.api_ads_meta_alloc_undo(bigint), public.api_ads_lead_v163(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.api_ads_meta_smart(), public.api_ads_meta_alloc_undo(bigint), public.api_ads_lead(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.api_ads_lead_v163(uuid) FROM authenticated;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.schedule('crm-ads-meta-smart', '50 5 * * *', 'SELECT crm_private.ads_meta_smart_tick()');   -- 11:20 India time
  END IF;
END $$;
