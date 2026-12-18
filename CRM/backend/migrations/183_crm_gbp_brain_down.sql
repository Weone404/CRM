-- Undo 183/185: the Business Profile agent team. Leaves the profile data (gbp_location, metrics, reviews) untouched.
DO $$ BEGIN IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'crm-gbp-brain'; END IF; END $$;
DROP FUNCTION IF EXISTS public.api_gbp_home(), public.api_gbp_places_key_save(text), public.api_gbp_competitor_set(text,boolean,boolean), public.api_gbp_fact_remove(uuid),
  public.api_gbp_fact_save(uuid,text,text), public.api_gbp_action_decide(bigint,text,text), public.api_gbp_brain_run(), public.api_gbp_agent_set(text,boolean,jsonb), public.api_gbp_brain(uuid),
  public.svc_gbp_agent_mark(text,text,text), public.svc_gbp_post_draft(uuid,text,text,text,text), public.svc_gbp_research_save(text,text,int,text), public.svc_gbp_competitors_save(text,jsonb), public.svc_gbp_agents_work(),
  crm_private.gbp_orchestrate(boolean), crm_private.gbp_mark(text,text,text), crm_private.gbp_due(text), crm_private.gbp_scorecard_make(), crm_private.gbp_agent_competitor_compare(),
  crm_private.gbp_agent_reputation(), crm_private.gbp_agent_website(), crm_private.gbp_agent_guardian(), crm_private.gbp_agent_demand(), crm_private.gbp_agent_analyst(),
  crm_private.gbp_propose(text,uuid,text,text,text,jsonb,int,text,text,text), crm_private.gbp_policy(text,text), crm_private.gbp_find(text,uuid,text,text,text,jsonb), crm_private.gbp_team_locations(), crm_private.gbp_on(text);
DROP TABLE IF EXISTS public.gbp_review_ask, public.gbp_scorecard, public.gbp_research_page, public.gbp_competitor_snap, public.gbp_competitor, public.gbp_fact, public.gbp_action, public.gbp_finding, public.gbp_agent;
-- gbp_reported_day stays (the website tab and the older page use it).
