-- 161 down: removes Tenders (td_*) completely and puts the previous api_vault_overview back. Deletes the Tenders data and
-- the TenderDetail sign-in from Supabase Vault. Nothing else is touched (reminder tasks already created stay in Tasks).
DO $$ BEGIN
  IF to_regclass('cron.job') IS NOT NULL THEN
    EXECUTE $q$ SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'crm-tenders-sync' $q$;
  END IF;
END $$;

DO $$ BEGIN
  IF to_regprocedure('public.api_vault_overview_pre161()') IS NOT NULL THEN
    DROP FUNCTION IF EXISTS public.api_vault_overview();
    ALTER FUNCTION public.api_vault_overview_pre161() RENAME TO api_vault_overview;
    REVOKE ALL ON FUNCTION public.api_vault_overview() FROM PUBLIC, anon;
    GRANT EXECUTE ON FUNCTION public.api_vault_overview() TO authenticated;
  END IF;
END $$;

DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE (n.nspname = 'public' AND (p.proname LIKE 'api\_td\_%' OR p.proname LIKE 'svc\_td\_%'))
               OR (n.nspname = 'crm_private' AND p.proname LIKE 'td\_%') LOOP
    EXECUTE format('DROP FUNCTION %s', f);
  END LOOP;
END $$;

DROP TABLE IF EXISTS public.td_tender_history, public.td_view, public.td_access, public.td_sync_run, public.td_tender,
  public.td_query, public.td_settings;
DELETE FROM vault.secrets WHERE name IN ('crm_td_login_id', 'crm_td_password');
