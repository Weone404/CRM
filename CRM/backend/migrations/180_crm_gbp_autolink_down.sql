-- Undo 180: automatic linking of websites to their Business Profile.
DROP TRIGGER IF EXISTS trg_gbp_autolink ON public.gbp_location;
DROP TRIGGER IF EXISTS trg_gbp_autolink_site ON public.web_site;
DROP FUNCTION IF EXISTS crm_private.gbp_autolink_trg();
DROP FUNCTION IF EXISTS crm_private.gbp_autolink();
