-- Undo 179: website <-> Business Profile link, Google sign-in states, the website Business Profile tab data.
DROP FUNCTION IF EXISTS public.api_gbp_site(uuid);
DROP FUNCTION IF EXISTS public.api_gbp_site_link(uuid, uuid, boolean);
DROP FUNCTION IF EXISTS public.svc_gbp_oauth_save(text, text, text);
DROP FUNCTION IF EXISTS public.svc_gbp_oauth_take(text);
DROP FUNCTION IF EXISTS public.svc_gbp_oauth_client();
DROP FUNCTION IF EXISTS public.api_gbp_oauth_start(uuid, text, text);
DROP FUNCTION IF EXISTS crm_private.gbp_origin_ok(text);
DROP FUNCTION IF EXISTS crm_private.gbp_host(text);
DROP TABLE IF EXISTS public.gbp_oauth_state;
DROP TABLE IF EXISTS public.gbp_site_link;
