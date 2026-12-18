-- 187 (applied live 18 Dec 2026): the Business Profile Places API key shows in Connections & keys (Google).
DO $$ BEGIN
  IF to_regprocedure('public.api_vault_overview_pre187()') IS NULL THEN ALTER FUNCTION public.api_vault_overview() RENAME TO api_vault_overview_pre187; END IF;
END $$;
CREATE OR REPLACE FUNCTION public.api_vault_overview() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE o jsonb := public.api_vault_overview_pre187();
BEGIN
  RETURN o || jsonb_build_object('gbp', jsonb_build_object('places_key', crm_private.vault_meta('gbp_places_key', false)));
END $$;
REVOKE ALL ON FUNCTION public.api_vault_overview_pre187() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.api_vault_overview() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.api_vault_overview() TO authenticated;
CREATE OR REPLACE FUNCTION public.api_gbp_places_key_remove() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT crm_private.is_admin() THEN RAISE EXCEPTION 'Only Admin can remove keys' USING ERRCODE = 'PT403'; END IF;
  DELETE FROM vault.secrets WHERE name = 'gbp_places_key';
  RETURN jsonb_build_object('removed', true);
END $$;
REVOKE ALL ON FUNCTION public.api_gbp_places_key_remove() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.api_gbp_places_key_remove() TO authenticated;
