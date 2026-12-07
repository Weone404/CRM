-- Rollback of 159 (MEBAA) and 159b. Removes everything MEBAA added and puts the previous Vault overview back.
-- Leads, Academy, ADS, Amazon, WhatsApp, Fleet and FlightBridge are untouched.
DO $$
BEGIN
  IF to_regprocedure('public.api_vault_overview_pre159()') IS NOT NULL THEN
    DROP FUNCTION IF EXISTS public.api_vault_overview();
    ALTER FUNCTION public.api_vault_overview_pre159() RENAME TO api_vault_overview;
    REVOKE ALL ON FUNCTION public.api_vault_overview() FROM PUBLIC, anon;
    GRANT EXECUTE ON FUNCTION public.api_vault_overview() TO authenticated;
  END IF;
END $$;
DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE (n.nspname = 'public' AND (p.proname LIKE 'api\_mebaa\_%' OR p.proname LIKE 'svc\_mebaa\_%'))
               OR (n.nspname = 'crm_private' AND p.proname LIKE 'mebaa\_%') LOOP
    EXECUTE format('DROP FUNCTION IF EXISTS %s CASCADE', f);
  END LOOP;
END $$;
DROP TABLE IF EXISTS public.mebaa_email_log, public.mebaa_notes, public.mebaa_meetings, public.mebaa_companies,
  public.mebaa_settings, public.mebaa_access CASCADE;
DELETE FROM vault.secrets WHERE name = 'crm_mebaa_smtp_password';
