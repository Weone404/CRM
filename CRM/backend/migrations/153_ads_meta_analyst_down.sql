-- Undo 153 (Daily Lead Analyst): the agents queue and its finish handler as before, no reviews, no analyst settings.
-- Actions the agent already created stay in the history (their source becomes 'rule' so 110's check holds again).
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    BEGIN PERFORM cron.unschedule('crm-ads-meta-analyst'); EXCEPTION WHEN OTHERS THEN NULL; END;
  END IF;
  IF to_regprocedure('public.svc_ads_agent_next2_v152(boolean)') IS NOT NULL THEN
    DROP FUNCTION IF EXISTS public.svc_ads_agent_next2(boolean);
    ALTER FUNCTION public.svc_ads_agent_next2_v152(boolean) RENAME TO svc_ads_agent_next2;
  END IF;
  IF to_regprocedure('public.svc_ads_meta_agent_finish_v152(bigint,boolean,jsonb,text,text)') IS NOT NULL THEN
    DROP FUNCTION IF EXISTS public.svc_ads_meta_agent_finish(bigint, boolean, jsonb, text, text);
    ALTER FUNCTION public.svc_ads_meta_agent_finish_v152(bigint, boolean, jsonb, text, text) RENAME TO svc_ads_meta_agent_finish;
  END IF;
END $$;
DROP FUNCTION IF EXISTS public.api_ads_meta_reviews(int), public.api_ads_meta_review_today(), public.api_ads_meta_review_run(),
  public.api_ads_meta_review_undo(bigint), public.api_ads_meta_analyst_settings(jsonb),
  crm_private.ads_meta_analyst_tick(boolean), crm_private.ads_meta_analyst_problems(jsonb), crm_private.ads_meta_analyst_auto_check(text, text),
  crm_private.ads_meta_analyst_ctx(public.ads_agent_runs), crm_private.ads_meta_call_speed(int), crm_private.ads_meta_ad_facts(int);
DROP TABLE IF EXISTS public.ads_meta_review;
UPDATE public.ads_agent_runs SET status = 'failed', error = 'Daily Lead Analyst removed (153 rolled back)' WHERE role = 'meta_analyst' AND status IN ('queued', 'running');
DELETE FROM public.ads_agent_runs WHERE role = 'meta_analyst';
ALTER TABLE public.ads_agent_runs DROP CONSTRAINT IF EXISTS ads_agent_runs_role_check;
ALTER TABLE public.ads_agent_runs ADD CONSTRAINT ads_agent_runs_role_check
  CHECK (role IN ('researcher', 'builder', 'reviewer', 'allocator', 'learner', 'supervisor', 'team_lead', 'tracking',
                  'meta_researcher', 'meta_strategist', 'meta_reviewer', 'meta_content_analyst', 'meta_content_planner'));
UPDATE public.ads_meta_lesson SET source = 'strategist' WHERE source = 'analyst';
ALTER TABLE public.ads_meta_lesson DROP CONSTRAINT IF EXISTS ads_meta_lesson_source_check;
ALTER TABLE public.ads_meta_lesson ADD CONSTRAINT ads_meta_lesson_source_check CHECK (source IN ('test', 'owner', 'strategist'));
UPDATE public.ads_meta_action SET source = 'rule' WHERE source = 'agent';
ALTER TABLE public.ads_meta_action DROP CONSTRAINT IF EXISTS ads_meta_action_source_check;
ALTER TABLE public.ads_meta_action ADD CONSTRAINT ads_meta_action_source_check CHECK (source IN ('user', 'rule', 'test'));
ALTER TABLE public.ads_meta_action DROP COLUMN IF EXISTS review_id, DROP COLUMN IF EXISTS auto;
DELETE FROM public.ads_config WHERE key LIKE 'meta_analyst_%';
