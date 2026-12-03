-- 153 Meta Ads > Daily Lead Analyst: an agent that learns every day from what Meta's leads turned into when the team called them.
--  * Every morning (11:00 IST, cron crm-ads-meta-analyst) one meta_analyst step is queued on the agents queue (ads-agents). Its context:
--    per ad over 7 and 28 days, Meta's numbers (spend, leads) next to the CRM's call results (good = Qualified or further and not
--    lost; wasted = invalid, not interested, unreachable; uncalled leads are kept apart and never count against an ad), cost per good
--    lead, speed to first call, the active lessons, its own last 10 reviews and the last 14 days of changes.
--  * It answers with a verdict, pros and cons with evidence, lessons to add or retire, at most one automatic change and proposals.
--    On Mondays it also reviews the system (where time and money are lost) and proposes fixes.
--  * Automatic change (owner's choice, 3 Dec 2026: "Auto within Rs 100/day"): only pausing a losing ad, or switching back on an ad
--    this agent paused itself. No budget is ever changed, so the daily total stays what the owner set. The CRM checks every
--    automatic change itself (crm_private.ads_meta_analyst_auto_check): the switch is on, no emergency stop, at most one a day, a
--    cool-down per ad, enough evidence (spend and called leads), never the last running ad of its campaign, and the ad must really
--    be worse on cost per good lead than the others. A change that fails a check becomes a normal request the owner approves.
--    Every automatic change can be undone from the review (api_ads_meta_review_undo).
--  * Ads the owner paused are never switched on automatically: the agent can only ask.
-- Undo: 153_ads_meta_analyst_down.sql.

-- ---------------------------------------------------------------- roles, sources, settings
ALTER TABLE public.ads_agent_runs DROP CONSTRAINT IF EXISTS ads_agent_runs_role_check;
ALTER TABLE public.ads_agent_runs ADD CONSTRAINT ads_agent_runs_role_check
  CHECK (role IN ('researcher', 'builder', 'reviewer', 'allocator', 'learner', 'supervisor', 'team_lead', 'tracking',
                  'meta_researcher', 'meta_strategist', 'meta_reviewer', 'meta_content_analyst', 'meta_content_planner', 'meta_analyst'));
ALTER TABLE public.ads_meta_lesson DROP CONSTRAINT IF EXISTS ads_meta_lesson_source_check;
ALTER TABLE public.ads_meta_lesson ADD CONSTRAINT ads_meta_lesson_source_check CHECK (source IN ('test', 'owner', 'strategist', 'analyst'));
ALTER TABLE public.ads_meta_action DROP CONSTRAINT IF EXISTS ads_meta_action_source_check;
ALTER TABLE public.ads_meta_action ADD CONSTRAINT ads_meta_action_source_check CHECK (source IN ('user', 'rule', 'test', 'agent'));
ALTER TABLE public.ads_meta_action ADD COLUMN IF NOT EXISTS review_id bigint;
ALTER TABLE public.ads_meta_action ADD COLUMN IF NOT EXISTS auto boolean NOT NULL DEFAULT false;

INSERT INTO public.ads_config (key, value) VALUES
  ('meta_analyst_on', 'true'), ('meta_analyst_auto', 'true'), ('meta_analyst_min_spend', '300'),
  ('meta_analyst_min_called', '5'), ('meta_analyst_cooldown_days', '3'), ('meta_analyst_worse_x', '1.5')
ON CONFLICT (key) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.ads_meta_review (
  id bigserial PRIMARY KEY,
  day date NOT NULL,
  status text NOT NULL DEFAULT 'queued' CHECK (status IN ('queued', 'running', 'ready', 'failed')),
  weekly boolean NOT NULL DEFAULT false,
  run_id bigint REFERENCES public.ads_agent_runs(id) ON DELETE SET NULL,
  facts jsonb,                                   -- the numbers the agent was given (per ad, 7 and 28 days)
  verdict text, pros jsonb NOT NULL DEFAULT '[]', cons jsonb NOT NULL DEFAULT '[]',
  proposals jsonb NOT NULL DEFAULT '[]', system jsonb NOT NULL DEFAULT '[]',
  lessons_added int NOT NULL DEFAULT 0, lessons_retired int NOT NULL DEFAULT 0,
  auto jsonb,                                    -- the automatic change: {action_id, kind, ad_id, ad_name, reason} or {refused: why, request_id}
  error text,
  created_at timestamptz NOT NULL DEFAULT now(), finished_at timestamptz);
CREATE UNIQUE INDEX IF NOT EXISTS ux_ads_meta_review_day ON public.ads_meta_review (day);
ALTER TABLE public.ads_meta_review ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ads_meta_review FROM anon, authenticated;

-- ---------------------------------------------------------------- facts per ad
CREATE OR REPLACE FUNCTION crm_private.ads_meta_ad_facts(p_days int) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  WITH since AS (SELECT ((now() AT TIME ZONE 'Asia/Kolkata')::date - p_days + 1) AS d),
  m AS (SELECT d.ad_ext, sum(d.spend) spend, sum(d.impressions) impressions, sum(d.clicks) clicks, sum(d.leads) meta_leads,
               min(d.day) FILTER (WHERE d.spend > 0) first_day, count(DISTINCT d.day) FILTER (WHERE d.spend > 0) spend_days,
               max(d.adset_ext) adset_ext, max(d.campaign_ext) campaign_ext
          FROM public.ads_meta_ad_day d, since WHERE d.day >= since.d GROUP BY d.ad_ext),
  l AS (SELECT a.ad_id AS ad_ext, count(*) crm_leads,
               count(*) FILTER (WHERE sd.ord >= 40 AND x.stage <> 'lost' AND x.invalid_reason IS NULL) good,
               count(*) FILTER (WHERE x.stage = 'interested' AND x.invalid_reason IS NULL) interested,
               count(*) FILTER (WHERE x.invalid_reason IS NOT NULL) invalid,
               count(*) FILTER (WHERE x.stage = 'lost' AND x.invalid_reason IS NULL) not_interested,
               count(*) FILTER (WHERE x.unreachable_at IS NOT NULL AND x.stage <> 'lost' AND x.invalid_reason IS NULL) unreachable,
               count(*) FILTER (WHERE x.first_response_at IS NULL AND x.stage = 'lead_created' AND x.unreachable_at IS NULL AND x.invalid_reason IS NULL) uncalled,
               (SELECT jsonb_object_agg(r, c) FROM (SELECT x2.lost_reason r, count(*) c FROM public.ads_meta_lead_archive a2
                   JOIN public.ads_lead x2 ON x2.id = a2.ads_lead_id, since s2
                  WHERE a2.ad_id = a.ad_id AND x2.lost_reason IS NOT NULL AND coalesce(a2.created_time, a2.created_at) >= s2.d GROUP BY 1) z) lost_reasons
          FROM public.ads_meta_lead_archive a
          JOIN public.ads_lead x ON x.id = a.ads_lead_id AND x.deleted_at IS NULL
          JOIN public.ads_stage_def sd ON sd.pipeline = x.pipeline AND sd.stage = x.stage, since
         WHERE a.ad_id IS NOT NULL AND coalesce(a.created_time, a.created_at) >= since.d
         GROUP BY a.ad_id),
  ids AS (SELECT ad_ext FROM m UNION SELECT ad_ext FROM l
          UNION SELECT o.external_id FROM public.ads_meta_object o WHERE o.level = 'ad' AND upper(coalesce(o.status, '')) = 'ACTIVE')
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'ad_id', ids.ad_ext, 'name', coalesce(o.name, ids.ad_ext), 'status', upper(coalesce(o.status, 'UNKNOWN')),
      'campaign_id', coalesce(o.campaign_ext, m.campaign_ext), 'adset_id', coalesce(o.adset_ext, m.adset_ext),
      'campaign', (SELECT c.name FROM public.ads_meta_object c WHERE c.level = 'campaign' AND c.external_id = coalesce(o.campaign_ext, m.campaign_ext)),
      'spend', coalesce(m.spend, 0), 'impressions', coalesce(m.impressions, 0), 'clicks', coalesce(m.clicks, 0),
      'meta_leads', coalesce(m.meta_leads, 0), 'crm_leads', coalesce(l.crm_leads, 0),
      'called', coalesce(l.crm_leads, 0) - coalesce(l.uncalled, 0), 'uncalled', coalesce(l.uncalled, 0),
      'good', coalesce(l.good, 0), 'interested', coalesce(l.interested, 0), 'invalid', coalesce(l.invalid, 0),
      'not_interested', coalesce(l.not_interested, 0), 'unreachable', coalesce(l.unreachable, 0),
      'lost_reasons', coalesce(l.lost_reasons, '{}'),
      'cost_per_lead', CASE WHEN coalesce(m.meta_leads, 0) > 0 THEN round(m.spend / m.meta_leads) END,
      'cost_per_good_lead', CASE WHEN coalesce(l.good, 0) > 0 THEN round(coalesce(m.spend, 0) / l.good) END,
      'wasted_pct', CASE WHEN coalesce(l.crm_leads, 0) - coalesce(l.uncalled, 0) > 0
                         THEN round(100.0 * (l.invalid + l.not_interested + l.unreachable) / (l.crm_leads - l.uncalled)) END,
      'first_spend_day', m.first_day, 'spend_days', coalesce(m.spend_days, 0))
    ORDER BY coalesce(m.spend, 0) DESC), '[]')
    FROM ids LEFT JOIN m ON m.ad_ext = ids.ad_ext LEFT JOIN l ON l.ad_ext = ids.ad_ext
    LEFT JOIN public.ads_meta_object o ON o.level = 'ad' AND o.external_id = ids.ad_ext
$$;

-- how fast Meta leads are first called (hours), and how many still wait
CREATE OR REPLACE FUNCTION crm_private.ads_meta_call_speed(p_days int DEFAULT 28) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object(
    'median_hours_to_first_call', (SELECT round((percentile_cont(0.5) WITHIN GROUP (ORDER BY extract(epoch FROM x.first_response_at - x.created_at) / 3600))::numeric, 1)
        FROM public.ads_lead x JOIN public.ads_meta_lead_archive a ON a.ads_lead_id = x.id
       WHERE x.first_response_at IS NOT NULL AND x.created_at > now() - make_interval(days => p_days)),
    'waiting_over_24h', (SELECT count(*) FROM public.ads_lead x JOIN public.ads_meta_lead_archive a ON a.ads_lead_id = x.id
       WHERE x.deleted_at IS NULL AND x.first_response_at IS NULL AND x.stage = 'lead_created' AND x.unreachable_at IS NULL
         AND x.invalid_reason IS NULL AND x.created_at < now() - interval '24 hours' AND x.created_at > now() - make_interval(days => p_days)))
$$;

-- ---------------------------------------------------------------- the agent's context
CREATE OR REPLACE FUNCTION crm_private.ads_meta_analyst_ctx(p_run public.ads_agent_runs) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE lq jsonb; rv public.ads_meta_review;
BEGIN
  SELECT * INTO rv FROM public.ads_meta_review WHERE id = (p_run.input->>'review_id')::bigint;
  IF to_regprocedure('crm_private.lead_quality_summary(integer)') IS NOT NULL THEN
    EXECUTE 'SELECT crm_private.lead_quality_summary(28)' INTO lq;
  END IF;
  RETURN jsonb_build_object(
    'today', (now() AT TIME ZONE 'Asia/Kolkata')::date, 'weekly_system_review', coalesce(rv.weekly, false),
    'good_lead', 'Qualified Lead or further (application, admission / booking) and not lost. Wasted = invalid (never enquired, wrong number), not interested, unreachable after every retry. Uncalled leads are not judged yet.',
    'ads_7_days', crm_private.ads_meta_ad_facts(7), 'ads_28_days', crm_private.ads_meta_ad_facts(28),
    'call_speed', crm_private.ads_meta_call_speed(28),
    'budgets', (SELECT coalesce(jsonb_agg(jsonb_build_object('level', o.level, 'id', o.external_id, 'name', o.name, 'status', o.status,
                    'daily_budget', o.info->'daily_budget') ORDER BY o.level, o.name), '[]')
                  FROM public.ads_meta_object o WHERE o.level IN ('campaign', 'adset') AND upper(coalesce(o.status, '')) = 'ACTIVE'),
    'auto_rules', jsonb_build_object('on', crm_private.ads_cfg('meta_analyst_auto') = 'true',
        'allowed', 'pause one losing ad, or switch back on an ad you paused yourself; at most one change a day; budgets are never changed',
        'min_spend_28d', crm_private.ads_cfg('meta_analyst_min_spend')::numeric, 'min_called_leads_28d', crm_private.ads_cfg('meta_analyst_min_called')::int,
        'cooldown_days', crm_private.ads_cfg('meta_analyst_cooldown_days')::int,
        'worse_by', crm_private.ads_cfg('meta_analyst_worse_x')::numeric, 'never_pause_last_running_ad', true),
    'lessons', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'lesson', x.lesson, 'evidence', x.evidence, 'source', x.source,
                    'since', x.created_at::date) ORDER BY x.id), '[]') FROM public.ads_meta_lesson x WHERE x.active),
    'past_reviews', (SELECT coalesce(jsonb_agg(jsonb_build_object('day', r.day, 'verdict', r.verdict, 'pros', r.pros, 'cons', r.cons,
                    'auto', r.auto, 'proposals', r.proposals) ORDER BY r.day DESC), '[]')
                  FROM (SELECT * FROM public.ads_meta_review WHERE status = 'ready' AND id <> coalesce(rv.id, 0) ORDER BY day DESC LIMIT 10) r),
    'recent_changes', (SELECT coalesce(jsonb_agg(jsonb_build_object('when', a.created_at::date, 'kind', a.kind, 'level', a.level, 'object', a.object_name,
                    'object_id', a.object_id, 'source', a.source, 'auto', a.auto, 'status', a.status, 'reason', a.reason) ORDER BY a.id DESC), '[]')
                  FROM public.ads_meta_action a WHERE a.created_at > now() - interval '14 days'),
    'lead_quality_28_days', coalesce(lq, '{}'));
END $$;

-- ---------------------------------------------------------------- the CRM's own checks on an automatic change
CREATE OR REPLACE FUNCTION crm_private.ads_meta_analyst_auto_check(p_kind text, p_ad text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE o public.ads_meta_object; f jsonb; facts jsonb := crm_private.ads_meta_ad_facts(28); n_other int; o_spend numeric; o_good numeric;
        cool int := coalesce(nullif(crm_private.ads_cfg('meta_analyst_cooldown_days'), '')::int, 3);
        worse numeric := coalesce(nullif(crm_private.ads_cfg('meta_analyst_worse_x'), '')::numeric, 1.5);
BEGIN
  IF coalesce(crm_private.ads_cfg('meta_analyst_auto'), 'false') <> 'true' THEN RETURN 'automatic changes are switched off'; END IF;
  IF crm_private.ads_platform_paused('meta') THEN RETURN 'the Meta emergency stop is on'; END IF;
  IF p_kind NOT IN ('pause', 'activate') THEN RETURN 'only pausing or switching an ad back on can be automatic'; END IF;
  SELECT * INTO o FROM public.ads_meta_object WHERE level = 'ad' AND external_id = p_ad;
  IF o.external_id IS NULL THEN RETURN 'unknown ad'; END IF;
  IF EXISTS (SELECT 1 FROM public.ads_meta_action WHERE source = 'agent' AND auto
               AND (created_at AT TIME ZONE 'Asia/Kolkata')::date = (now() AT TIME ZONE 'Asia/Kolkata')::date) THEN
    RETURN 'one automatic change a day, and today''s is done';
  END IF;
  IF EXISTS (SELECT 1 FROM public.ads_meta_action WHERE object_id = p_ad AND status IN ('pending', 'approved', 'executing')) THEN
    RETURN 'a change for this ad is already waiting';
  END IF;
  IF EXISTS (SELECT 1 FROM public.ads_meta_action WHERE object_id = p_ad AND source = 'agent' AND created_at > now() - make_interval(days => cool)) THEN
    RETURN format('this ad was changed by the agent in the last %s days', cool);
  END IF;
  IF p_kind = 'activate' THEN
    IF upper(coalesce(o.status, '')) <> 'PAUSED' THEN RETURN 'the ad is not paused'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.ads_meta_object c WHERE c.level = 'campaign' AND c.external_id = o.campaign_ext AND upper(coalesce(c.status, '')) = 'ACTIVE') THEN
      RETURN 'its campaign is not running';
    END IF;
    -- only an ad the agent paused itself, and nobody touched it since
    IF NOT EXISTS (SELECT 1 FROM public.ads_meta_action a WHERE a.object_id = p_ad AND a.kind = 'pause' AND a.status = 'done' AND a.source = 'agent'
                     AND NOT EXISTS (SELECT 1 FROM public.ads_meta_action b WHERE b.object_id = p_ad AND b.id > a.id AND b.status = 'done')) THEN
      RETURN 'the owner paused this ad: only the owner can switch it back on';
    END IF;
    RETURN NULL;
  END IF;
  -- pause
  IF upper(coalesce(o.status, '')) <> 'ACTIVE' THEN RETURN 'the ad is not running'; END IF;
  SELECT x INTO f FROM jsonb_array_elements(facts) x WHERE x->>'ad_id' = p_ad;
  IF f IS NULL OR (f->>'spend')::numeric < coalesce(nullif(crm_private.ads_cfg('meta_analyst_min_spend'), '')::numeric, 300) THEN
    RETURN format('too early: it has spent ₹%s of the ₹%s needed to judge it', coalesce(round((f->>'spend')::numeric), 0), crm_private.ads_cfg('meta_analyst_min_spend'));
  END IF;
  IF (f->>'called')::int < coalesce(nullif(crm_private.ads_cfg('meta_analyst_min_called'), '')::int, 5) THEN
    RETURN format('too early: %s of its leads were called, %s are needed', f->>'called', crm_private.ads_cfg('meta_analyst_min_called'));
  END IF;
  IF (f->>'spend_days')::int < 3 THEN RETURN 'too early: it has run less than 3 days'; END IF;
  SELECT count(*), sum((x->>'spend')::numeric), sum((x->>'good')::numeric) INTO n_other, o_spend, o_good
    FROM jsonb_array_elements(facts) x
   WHERE x->>'ad_id' <> p_ad AND x->>'status' = 'ACTIVE' AND x->>'campaign_id' IS NOT DISTINCT FROM f->>'campaign_id';
  IF coalesce(n_other, 0) = 0 THEN RETURN 'it is the last running ad of its campaign'; END IF;
  IF coalesce(o_good, 0) = 0 THEN RETURN 'the other ads have no good leads either, so this one is not clearly worse'; END IF;
  IF (f->>'good')::numeric > 0 AND (f->>'spend')::numeric / (f->>'good')::numeric < worse * (o_spend / o_good) THEN
    RETURN format('not clearly worse: ₹%s per good lead against ₹%s for the others', round((f->>'spend')::numeric / (f->>'good')::numeric), round(o_spend / o_good));
  END IF;
  RETURN NULL;
END $$;

-- ---------------------------------------------------------------- the answer's shape
CREATE OR REPLACE FUNCTION crm_private.ads_meta_analyst_problems(p jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = '' AS $$
DECLARE probs jsonb := '[]'; x jsonb;
BEGIN
  IF jsonb_typeof(p) <> 'object' THEN RETURN '["the answer must be one JSON object"]'; END IF;
  IF length(coalesce(p->>'verdict', '')) NOT BETWEEN 10 AND 800 THEN probs := probs || '["verdict: 10 to 800 characters"]'; END IF;
  IF jsonb_typeof(p->'pros') IS DISTINCT FROM 'array' OR jsonb_typeof(p->'cons') IS DISTINCT FROM 'array' THEN
    probs := probs || '["pros and cons must be lists"]';
  ELSE
    FOR x IN SELECT value FROM jsonb_array_elements(p->'pros' || p->'cons') LOOP
      IF length(coalesce(x->>'point', '')) < 5 OR length(coalesce(x->>'evidence', '')) < 3 THEN
        probs := probs || '["every pro and con needs a point and its evidence (numbers)"]'; EXIT;
      END IF;
    END LOOP;
  END IF;
  IF p ? 'auto_action' AND jsonb_typeof(p->'auto_action') = 'object'
     AND (p->'auto_action'->>'kind' NOT IN ('pause', 'activate') OR coalesce(p->'auto_action'->>'ad_id', '') !~ '^[0-9]{3,25}$'
          OR length(coalesce(p->'auto_action'->>'reason', '')) < 10) THEN
    probs := probs || '["auto_action: kind pause or activate, an ad_id from CONTEXT and a reason with numbers"]';
  END IF;
  IF p ? 'proposals' AND jsonb_typeof(p->'proposals') <> 'array' THEN probs := probs || '["proposals must be a list"]'; END IF;
  RETURN probs;
END $$;

-- ---------------------------------------------------------------- the morning tick
CREATE OR REPLACE FUNCTION crm_private.ads_meta_analyst_tick(p_force boolean DEFAULT false) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE today date := (now() AT TIME ZONE 'Asia/Kolkata')::date; rid bigint; v_run bigint;
BEGIN
  IF coalesce(crm_private.ads_cfg('meta_analyst_on'), 'true') <> 'true' AND NOT p_force THEN RETURN NULL; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.ads_accounts WHERE platform = 'meta' AND status = 'connected') THEN RETURN NULL; END IF;
  -- something to learn from: spend in the last 7 days or a running ad
  IF NOT EXISTS (SELECT 1 FROM public.ads_meta_ad_day WHERE day > today - 7 AND spend > 0)
     AND NOT EXISTS (SELECT 1 FROM public.ads_meta_object WHERE level = 'ad' AND upper(coalesce(status, '')) = 'ACTIVE') THEN
    RETURN NULL;
  END IF;
  IF EXISTS (SELECT 1 FROM public.ads_meta_review WHERE day = today AND status IN ('queued', 'running', 'ready')) THEN RETURN NULL; END IF;
  DELETE FROM public.ads_meta_review WHERE day = today;            -- a failed review of today is tried again
  INSERT INTO public.ads_meta_review (day, weekly) VALUES (today, extract(isodow FROM today) = 1 OR p_force) RETURNING id INTO rid;
  INSERT INTO public.ads_agent_runs (account_id, role, job, status, input)
  VALUES ((SELECT id FROM public.ads_accounts WHERE platform = 'meta' AND status = 'connected' LIMIT 1), 'meta_analyst', 'meta_review', 'queued',
          jsonb_build_object('review_id', rid, 'day', today))
  RETURNING id INTO v_run;
  UPDATE public.ads_meta_review SET run_id = v_run WHERE id = rid;
  RETURN rid;
END $$;

-- ---------------------------------------------------------------- the queue: hand out and take back meta_analyst steps
DO $$
BEGIN
  IF to_regprocedure('public.svc_ads_agent_next2_v152(boolean)') IS NULL THEN
    ALTER FUNCTION public.svc_ads_agent_next2(boolean) RENAME TO svc_ads_agent_next2_v152;
  END IF;
  IF to_regprocedure('public.svc_ads_meta_agent_finish_v152(bigint,boolean,jsonb,text,text)') IS NULL THEN
    ALTER FUNCTION public.svc_ads_meta_agent_finish(bigint, boolean, jsonb, text, text) RENAME TO svc_ads_meta_agent_finish_v152;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.svc_ads_agent_next2(p_meta boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r public.ads_agent_runs;
BEGIN
  IF coalesce(p_meta, false) AND coalesce(crm_private.ads_cfg('execution_paused'), '') <> 'true' THEN
    SELECT * INTO r FROM public.ads_agent_runs WHERE status = 'queued' AND role = 'meta_analyst' ORDER BY created_at, id LIMIT 1 FOR UPDATE SKIP LOCKED;
    IF r.id IS NOT NULL THEN
      UPDATE public.ads_agent_runs SET status = 'running', claimed_at = now(), claims = claims + 1 WHERE id = r.id RETURNING * INTO r;
      UPDATE public.ads_meta_review SET status = 'running' WHERE id = (r.input->>'review_id')::bigint;
      RETURN jsonb_build_object('run', jsonb_build_object('id', r.id, 'role', r.role, 'job', r.job, 'attempt', r.attempt, 'input', r.input),
        'context', crm_private.ads_meta_analyst_ctx(r));
    END IF;
  END IF;
  RETURN public.svc_ads_agent_next2_v152(p_meta);
END $$;

CREATE OR REPLACE FUNCTION public.svc_ads_meta_agent_finish(p_id bigint, p_ok boolean, p_output jsonb, p_summary text DEFAULT NULL,
  p_error text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r public.ads_agent_runs; rv public.ads_meta_review; probs jsonb; x jsonb; aa jsonb; why text; aid bigint; o public.ads_meta_object;
        added int := 0; retired int := 0; auto_out jsonb; props jsonb := '[]';
BEGIN
  SELECT * INTO r FROM public.ads_agent_runs WHERE id = p_id FOR UPDATE;
  IF r.id IS NULL OR r.role <> 'meta_analyst' THEN
    RETURN public.svc_ads_meta_agent_finish_v152(p_id, p_ok, p_output, p_summary, p_error);
  END IF;
  IF r.status <> 'running' THEN RETURN jsonb_build_object('handled', true, 'ignored', true); END IF;
  SELECT * INTO rv FROM public.ads_meta_review WHERE id = (r.input->>'review_id')::bigint FOR UPDATE;
  IF rv.id IS NULL THEN
    UPDATE public.ads_agent_runs SET status = 'failed', error = 'Review was deleted', finished_at = now() WHERE id = r.id;
    RETURN jsonb_build_object('handled', true);
  END IF;
  probs := CASE WHEN coalesce(p_ok, false) AND p_output IS NOT NULL THEN crm_private.ads_meta_analyst_problems(p_output)
                ELSE jsonb_build_array(coalesce(p_error, 'no answer')) END;
  IF jsonb_array_length(probs) > 0 THEN
    UPDATE public.ads_agent_runs SET status = CASE WHEN p_ok THEN 'rejected' ELSE 'failed' END, output = p_output,
           error = left(probs::text, 900), finished_at = now() WHERE id = r.id;
    IF r.attempt < 3 THEN
      INSERT INTO public.ads_agent_runs (account_id, role, job, status, attempt, parent_id, input)
      VALUES (r.account_id, 'meta_analyst', 'meta_review', 'queued', r.attempt + 1, r.id,
              r.input || jsonb_build_object('fix_these', probs, 'previous_answer', p_output))
      RETURNING id INTO aid;
      UPDATE public.ads_meta_review SET status = 'queued', run_id = aid WHERE id = rv.id;
    ELSE
      UPDATE public.ads_meta_review SET status = 'failed', error = left(probs::text, 600), finished_at = now() WHERE id = rv.id;
    END IF;
    RETURN jsonb_build_object('handled', true, 'problems', probs);
  END IF;

  -- lessons
  FOR x IN SELECT value FROM jsonb_array_elements(coalesce(p_output->'lessons_add', '[]')) WITH ORDINALITY t(value, i) WHERE i <= 3 LOOP
    IF length(coalesce(x->>'lesson', '')) BETWEEN 10 AND 400 THEN
      INSERT INTO public.ads_meta_lesson (lesson, evidence, source) VALUES (x->>'lesson', left(coalesce(x->>'evidence', ''), 600), 'analyst')
      ON CONFLICT ((lower(lesson))) DO UPDATE SET evidence = EXCLUDED.evidence, active = true;
      added := added + 1;
    END IF;
  END LOOP;
  FOR x IN SELECT value FROM jsonb_array_elements(coalesce(p_output->'lessons_retire', '[]')) WITH ORDINALITY t(value, i) WHERE i <= 3 LOOP
    UPDATE public.ads_meta_lesson SET active = false
     WHERE id = CASE WHEN jsonb_typeof(x) = 'number' THEN (x #>> '{}')::bigint ELSE nullif(x->>'id', '')::bigint END
       AND active AND source <> 'owner';                          -- the owner's own lessons are never retired by an agent
    retired := retired + (CASE WHEN FOUND THEN 1 ELSE 0 END);
  END LOOP;
  UPDATE public.ads_meta_lesson SET active = false
   WHERE active AND source <> 'owner' AND id NOT IN (SELECT id FROM public.ads_meta_lesson WHERE active ORDER BY (source = 'owner') DESC, id DESC LIMIT 25);

  -- the automatic change, checked by the CRM; refused ones become requests for the owner
  aa := CASE WHEN jsonb_typeof(p_output->'auto_action') = 'object' THEN p_output->'auto_action' END;
  IF aa IS NOT NULL THEN
    SELECT * INTO o FROM public.ads_meta_object WHERE level = 'ad' AND external_id = aa->>'ad_id';
    why := crm_private.ads_meta_analyst_auto_check(aa->>'kind', aa->>'ad_id');
    IF o.external_id IS NULL THEN
      auto_out := jsonb_build_object('refused', 'unknown ad ' || (aa->>'ad_id'));
    ELSIF why IS NULL THEN
      aid := crm_private.ads_meta_action_add('ad', aa->>'ad_id', aa->>'kind', '{}', 'Daily Lead Analyst: ' || (aa->>'reason'), 'agent', NULL, NULL, NULL);
      UPDATE public.ads_meta_action SET status = 'approved', auto = true, review_id = rv.id, decided_at = now(),
             note = 'Automatic (owner''s rule: the agent may pause a losing ad within the daily budget). Undo it from Meta Ads > Daily review.'
       WHERE id = aid;
      PERFORM crm_private.ads_log('meta_analyst_auto', 'meta_action', aid::text, jsonb_build_object('kind', aa->>'kind', 'ad', aa->>'ad_id'), 'system');
      auto_out := jsonb_build_object('action_id', aid, 'kind', aa->>'kind', 'ad_id', aa->>'ad_id', 'ad_name', o.name, 'reason', aa->>'reason');
    ELSE
      aid := crm_private.ads_meta_action_add('ad', aa->>'ad_id', aa->>'kind', '{}', 'Daily Lead Analyst asks: ' || (aa->>'reason'), 'agent', NULL, NULL, NULL);
      UPDATE public.ads_meta_action SET review_id = rv.id WHERE id = aid;
      auto_out := jsonb_build_object('refused', why, 'request_id', aid, 'kind', aa->>'kind', 'ad_id', aa->>'ad_id', 'ad_name', o.name, 'reason', aa->>'reason');
    END IF;
  END IF;

  -- proposals: pause / switch on become requests the owner approves; the rest stay as text
  FOR x IN SELECT value FROM jsonb_array_elements(coalesce(p_output->'proposals', '[]')) WITH ORDINALITY t(value, i) WHERE i <= 6 LOOP
    IF x->>'kind' IN ('pause', 'activate') AND coalesce(x->>'ad_id', '') ~ '^[0-9]{3,25}$'
       AND EXISTS (SELECT 1 FROM public.ads_meta_object WHERE level = 'ad' AND external_id = x->>'ad_id') THEN
      aid := crm_private.ads_meta_action_add('ad', x->>'ad_id', x->>'kind', '{}', left('Daily Lead Analyst asks: ' || coalesce(x->>'why', x->>'title', ''), 500), 'agent', NULL, NULL, NULL);
      IF aid IS NOT NULL THEN UPDATE public.ads_meta_action SET review_id = rv.id WHERE id = aid; END IF;
      props := props || jsonb_build_array(x || jsonb_build_object('request_id', aid));
    ELSE
      props := props || jsonb_build_array(jsonb_build_object('title', left(coalesce(x->>'title', ''), 160), 'why', left(coalesce(x->>'why', ''), 600),
                                                              'step', left(coalesce(x->>'step', ''), 400)));
    END IF;
  END LOOP;

  UPDATE public.ads_agent_runs SET status = 'done', output = p_output, summary = left(coalesce(p_summary, p_output->>'verdict'), 500), finished_at = now() WHERE id = r.id;
  UPDATE public.ads_meta_review SET status = 'ready', verdict = left(p_output->>'verdict', 800), pros = p_output->'pros', cons = p_output->'cons',
         proposals = props, system = coalesce(CASE WHEN jsonb_typeof(p_output->'system') = 'array' THEN p_output->'system' END, '[]'),
         lessons_added = added, lessons_retired = retired, auto = auto_out, error = NULL, finished_at = now(),
         facts = jsonb_build_object('ads_7_days', crm_private.ads_meta_ad_facts(7), 'ads_28_days', crm_private.ads_meta_ad_facts(28),
                                    'call_speed', crm_private.ads_meta_call_speed(28))
   WHERE id = rv.id;
  RETURN jsonb_build_object('handled', true, 'review', rv.id, 'auto', auto_out);
END $$;

-- ---------------------------------------------------------------- the screen
CREATE OR REPLACE FUNCTION public.api_ads_meta_reviews(p_limit int DEFAULT 14) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.ads_require_view();
  RETURN jsonb_build_object(
    'settings', jsonb_build_object('on', crm_private.ads_cfg('meta_analyst_on') = 'true', 'auto', crm_private.ads_cfg('meta_analyst_auto') = 'true',
        'min_spend', crm_private.ads_cfg('meta_analyst_min_spend')::numeric, 'min_called', crm_private.ads_cfg('meta_analyst_min_called')::int,
        'cooldown_days', crm_private.ads_cfg('meta_analyst_cooldown_days')::int, 'worse_x', crm_private.ads_cfg('meta_analyst_worse_x')::numeric),
    'can_approve', crm_private.ads_can_approve(),
    'reviews', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'day', r.day, 'status', r.status, 'weekly', r.weekly, 'verdict', r.verdict,
          'pros', r.pros, 'cons', r.cons, 'proposals', r.proposals, 'system', r.system, 'auto', r.auto, 'error', r.error,
          'lessons_added', r.lessons_added, 'lessons_retired', r.lessons_retired, 'facts', CASE WHEN r.id = m.id THEN r.facts END,
          'auto_status', (SELECT a.status FROM public.ads_meta_action a WHERE a.id = (r.auto->>'action_id')::bigint),
          'undone', EXISTS (SELECT 1 FROM public.ads_meta_action u WHERE u.params->>'undo_of' = r.auto->>'action_id'),
          'requests', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'kind', a.kind, 'object', a.object_name, 'status', a.status, 'reason', a.reason) ORDER BY a.id), '[]')
                         FROM public.ads_meta_action a WHERE a.review_id = r.id AND NOT a.auto)) ORDER BY r.day DESC), '[]')
       FROM (SELECT * FROM public.ads_meta_review ORDER BY day DESC LIMIT least(greatest(p_limit, 1), 60)) r,
            (SELECT max(id) id FROM public.ads_meta_review WHERE status = 'ready') m),
    'lessons', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'lesson', x.lesson, 'evidence', x.evidence, 'source', x.source, 'since', x.created_at::date) ORDER BY x.id DESC), '[]')
                  FROM public.ads_meta_lesson x WHERE x.active));
END $$;

-- Home card: today's verdict in one line, the automatic change, and what waits for approval
CREATE OR REPLACE FUNCTION public.api_ads_meta_review_today() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE r public.ads_meta_review;
BEGIN
  PERFORM crm_private.ads_require_view();
  SELECT * INTO r FROM public.ads_meta_review WHERE status = 'ready' ORDER BY day DESC LIMIT 1;
  IF r.id IS NULL THEN RETURN jsonb_build_object('review', NULL); END IF;
  RETURN jsonb_build_object('review', jsonb_build_object('id', r.id, 'day', r.day, 'verdict', r.verdict, 'auto', r.auto,
      'cons', (SELECT coalesce(jsonb_agg(c) , '[]') FROM (SELECT c FROM jsonb_array_elements(r.cons) c LIMIT 2) z)),
    'waiting', (SELECT count(*) FROM public.ads_meta_action WHERE source = 'agent' AND status = 'pending'),
    'call_speed', crm_private.ads_meta_call_speed(28));
END $$;

CREATE OR REPLACE FUNCTION public.api_ads_meta_review_run() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE rid bigint;
BEGIN
  PERFORM crm_private.ads_require_view();
  IF NOT crm_private.ads_can_approve() THEN RAISE EXCEPTION 'Only approvers can start a review' USING ERRCODE = 'PT403'; END IF;
  rid := crm_private.ads_meta_analyst_tick(true);
  IF rid IS NULL THEN RAISE EXCEPTION 'Today''s review is already waiting or done, or Meta is not connected' USING ERRCODE = 'PT409'; END IF;
  RETURN jsonb_build_object('ok', true, 'review', rid);
END $$;

-- undo an automatic change: the opposite change, approved by the person who clicks
CREATE OR REPLACE FUNCTION public.api_ads_meta_review_undo(p_action bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE a public.ads_meta_action; nid bigint;
BEGIN
  PERFORM crm_private.ads_require_view();
  IF NOT crm_private.ads_can_approve() THEN RAISE EXCEPTION 'Only approvers can undo a change' USING ERRCODE = 'PT403'; END IF;
  SELECT * INTO a FROM public.ads_meta_action WHERE id = p_action AND source = 'agent' AND auto;
  IF a.id IS NULL THEN RAISE EXCEPTION 'Unknown automatic change' USING ERRCODE = 'PT404'; END IF;
  IF a.status IN ('approved', 'pending') THEN
    UPDATE public.ads_meta_action SET status = 'cancelled', note = 'Undone before it ran', decided_at = now(), approved_by = auth.uid() WHERE id = a.id;
    RETURN jsonb_build_object('ok', true, 'cancelled', a.id);
  END IF;
  IF a.status <> 'done' THEN RAISE EXCEPTION 'This change is %: nothing to undo', a.status USING ERRCODE = 'PT409'; END IF;
  IF EXISTS (SELECT 1 FROM public.ads_meta_action WHERE params->>'undo_of' = a.id::text) THEN RAISE EXCEPTION 'Already undone' USING ERRCODE = 'PT409'; END IF;
  nid := crm_private.ads_meta_action_add(a.level, a.object_id, CASE a.kind WHEN 'pause' THEN 'activate' ELSE 'pause' END,
           jsonb_build_object('undo_of', a.id::text), 'Undo of the Daily Lead Analyst''s change ' || a.id, 'user', NULL, NULL, auth.uid());
  IF nid IS NULL THEN RAISE EXCEPTION 'A change for this ad is already waiting' USING ERRCODE = 'PT409'; END IF;
  UPDATE public.ads_meta_action SET status = 'approved', approved_by = auth.uid(), decided_at = now(), review_id = a.review_id WHERE id = nid;
  RETURN jsonb_build_object('ok', true, 'undo', nid);
END $$;

CREATE OR REPLACE FUNCTION public.api_ads_meta_analyst_settings(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k text; v text;
BEGIN
  PERFORM crm_private.ads_require_view();
  IF NOT crm_private.is_admin() THEN RAISE EXCEPTION 'Only Admin can change the Daily Lead Analyst' USING ERRCODE = 'PT403'; END IF;
  FOR k, v IN SELECT key, value #>> '{}' FROM jsonb_each(coalesce(p, '{}')) LOOP
    IF k = 'on' AND v IN ('true', 'false') THEN UPDATE public.ads_config SET value = v, updated_at = now() WHERE key = 'meta_analyst_on';
    ELSIF k = 'auto' AND v IN ('true', 'false') THEN UPDATE public.ads_config SET value = v, updated_at = now() WHERE key = 'meta_analyst_auto';
    ELSIF k = 'min_spend' AND v ~ '^\d+$' AND v::int BETWEEN 100 AND 20000 THEN UPDATE public.ads_config SET value = v, updated_at = now() WHERE key = 'meta_analyst_min_spend';
    ELSIF k = 'min_called' AND v ~ '^\d+$' AND v::int BETWEEN 2 AND 100 THEN UPDATE public.ads_config SET value = v, updated_at = now() WHERE key = 'meta_analyst_min_called';
    ELSIF k = 'cooldown_days' AND v ~ '^\d+$' AND v::int BETWEEN 1 AND 30 THEN UPDATE public.ads_config SET value = v, updated_at = now() WHERE key = 'meta_analyst_cooldown_days';
    ELSE RAISE EXCEPTION 'Unknown or out-of-range setting %', k USING ERRCODE = 'PT422';
    END IF;
  END LOOP;
  PERFORM crm_private.ads_log('meta_analyst_settings', 'ads_config', 'meta_analyst', p);
  RETURN public.api_ads_meta_reviews(1)->'settings';
END $$;

-- ---------------------------------------------------------------- privileges and schedule
REVOKE ALL ON FUNCTION crm_private.ads_meta_ad_facts(int), crm_private.ads_meta_call_speed(int), crm_private.ads_meta_analyst_ctx(public.ads_agent_runs),
  crm_private.ads_meta_analyst_auto_check(text, text), crm_private.ads_meta_analyst_problems(jsonb), crm_private.ads_meta_analyst_tick(boolean),
  public.svc_ads_agent_next2(boolean), public.svc_ads_meta_agent_finish(bigint, boolean, jsonb, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.svc_ads_agent_next2(boolean), public.svc_ads_meta_agent_finish(bigint, boolean, jsonb, text, text) TO service_role;
REVOKE ALL ON FUNCTION public.api_ads_meta_reviews(int), public.api_ads_meta_review_today(), public.api_ads_meta_review_run(),
  public.api_ads_meta_review_undo(bigint), public.api_ads_meta_analyst_settings(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.api_ads_meta_reviews(int), public.api_ads_meta_review_today(), public.api_ads_meta_review_run(),
  public.api_ads_meta_review_undo(bigint), public.api_ads_meta_analyst_settings(jsonb) TO authenticated;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.schedule('crm-ads-meta-analyst', '30 5 * * *', 'SELECT crm_private.ads_meta_analyst_tick()');   -- 11:00 India time
  END IF;
END $$;
