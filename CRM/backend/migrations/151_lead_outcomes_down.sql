-- Undo 151. The 'Not enquired' enum value stays (Postgres cannot drop enum values); nothing uses it after this.
DROP FUNCTION IF EXISTS crm_private.ads_agent_context(public.ads_agent_runs);
DROP FUNCTION IF EXISTS crm_private.ads_meta_agent_ctx(public.ads_agent_runs);
ALTER FUNCTION crm_private.ads_agent_context_v150(public.ads_agent_runs) RENAME TO ads_agent_context;
ALTER FUNCTION crm_private.ads_meta_agent_ctx_v150(public.ads_agent_runs) RENAME TO ads_meta_agent_ctx;
DROP FUNCTION IF EXISTS crm_private.lead_quality_summary(int);

UPDATE public.ads_meta_event_map SET enabled = false WHERE source = 'instant_form' AND stage = 'lost';

DO $$
DECLARE d text := pg_get_functiondef('crm_private.jd_ingest(text, jsonb)'::regprocedure);
BEGIN
  d := replace(d, 'PERFORM crm_private.lead_reopen(ex, ''Enquired again on JustDial''); ', '');
  EXECUTE d;
  d := pg_get_functiondef('crm_private.ingest_website_lead(jsonb)'::regprocedure);
  d := replace(d, 'PERFORM crm_private.lead_reopen(ex, ''Enquired again on the website'');', '');
  EXECUTE d;
  d := pg_get_functiondef('public.api_leads()'::regprocedure);
  d := replace(d, ' ''invalid_reason'', l.invalid_reason, ''lost_reason'', l.lost_reason,', '');
  EXECUTE d;
  d := pg_get_functiondef('crm_private.ads_ad_leads()'::regprocedure);
  d := replace(d, ' AND l.invalid_reason IS NULL', '');
  EXECUTE d;
END $$;
DROP FUNCTION IF EXISTS crm_private.lead_reopen(uuid, text);

DROP FUNCTION IF EXISTS public.api_lead_settings_save(jsonb);
DROP FUNCTION IF EXISTS public.api_lead_settings();
DROP FUNCTION IF EXISTS public.api_lead_outcome(text, uuid, jsonb);
DROP FUNCTION IF EXISTS public.api_lead_outcome_state(text, uuid);
DROP FUNCTION IF EXISTS crm_private.invalid_label(text);
DROP FUNCTION IF EXISTS crm_private.can_mark_invalid();
DROP FUNCTION IF EXISTS crm_private.lead_cfg(text);

ALTER TABLE public.ads_lead DROP COLUMN IF EXISTS unreachable_at, DROP COLUMN IF EXISTS lost_reason, DROP COLUMN IF EXISTS invalid_reason;
ALTER TABLE public.lead DROP COLUMN IF EXISTS lost_reason, DROP COLUMN IF EXISTS invalid_reason;
DROP TABLE IF EXISTS public.lead_setting;
