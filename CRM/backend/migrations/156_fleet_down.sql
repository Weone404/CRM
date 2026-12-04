-- Rollback of 156 (Fleet). Removes everything Fleet added; Leads, Academy, ADS, Amazon and WhatsApp are untouched.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname IN ('crm-fleet-sweep', 'crm-fleet-homes', 'crm-fleet-retry');
  END IF;
END $$;
DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE (n.nspname = 'public' AND (p.proname LIKE 'api\_fleet\_%' OR p.proname LIKE 'svc\_fleet\_%' OR p.proname = 'api_public_empty_legs'))
               OR (n.nspname = 'crm_private' AND p.proname LIKE 'fleet\_%') LOOP
    EXECUTE format('DROP FUNCTION IF EXISTS %s CASCADE', f);
  END LOOP;
END $$;
DROP TABLE IF EXISTS public.fleet_area, public.fleet_geo, public.fleet_metar, public.fleet_offer, public.fleet_pick, public.fleet_sighting, public.fleet_sweep_log, public.fleet_note, public.fleet_flight, public.fleet_aircraft, public.fleet_operator,
  public.fleet_place, public.fleet_list_import, public.fleet_settings, public.fleet_access CASCADE;
DROP FUNCTION IF EXISTS public.fleet_fold(text);
DELETE FROM vault.secrets WHERE name = 'fleet_adsb_key';
