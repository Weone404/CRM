-- 180 Business Profile: single tap. After "Sign in with Google" (or any nightly check) every website that has no profile
-- linked yet gets its profile linked and tracked by itself:
--   1. the one profile whose website address is the same as the website's, or
--   2. when no profile has that address: the only profile of a login that was signed in from that website's tab.
-- Anything ambiguous (several candidates) is left for a person to choose. A website that already has a link is never touched,
-- so a person's own choice always wins. Additive; safe to run more than once.

CREATE OR REPLACE FUNCTION crm_private.gbp_autolink() RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE s record; cand uuid[]; n int := 0;
BEGIN
  FOR s IN SELECT w.id, w.url FROM public.web_site w
            WHERE crm_private.gbp_host(w.url) IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.gbp_site_link k WHERE k.site_id = w.id) LOOP
    SELECT array_agg(l.id) INTO cand FROM public.gbp_location l WHERE crm_private.gbp_host(l.website) = crm_private.gbp_host(s.url);
    IF coalesce(array_length(cand, 1), 0) = 0 THEN
      SELECT array_agg(l.id) INTO cand FROM public.gbp_location l
       WHERE l.connection_id IN (SELECT o.connection_id FROM public.gbp_oauth_state o WHERE o.site_id = s.id AND o.connection_id IS NOT NULL)
         AND (SELECT count(*) FROM public.gbp_location x WHERE x.connection_id = l.connection_id) = 1;
    END IF;
    IF coalesce(array_length(cand, 1), 0) = 1 THEN
      INSERT INTO public.gbp_site_link (site_id, location_id) VALUES (s.id, cand[1]) ON CONFLICT DO NOTHING;
      UPDATE public.gbp_location SET tracked = true WHERE id = cand[1] AND NOT tracked;
      n := n + 1;
    END IF;
  END LOOP;
  RETURN n;
END $$;

CREATE OR REPLACE FUNCTION crm_private.gbp_autolink_trg() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF pg_trigger_depth() > 1 THEN RETURN NULL; END IF;     -- its own "tracked" update must not run it again
  PERFORM crm_private.gbp_autolink();
  RETURN NULL;
END $$;

DROP TRIGGER IF EXISTS trg_gbp_autolink ON public.gbp_location;
CREATE TRIGGER trg_gbp_autolink AFTER INSERT OR UPDATE OF website ON public.gbp_location
  FOR EACH STATEMENT EXECUTE FUNCTION crm_private.gbp_autolink_trg();
DROP TRIGGER IF EXISTS trg_gbp_autolink_site ON public.web_site;
CREATE TRIGGER trg_gbp_autolink_site AFTER INSERT OR UPDATE OF url ON public.web_site
  FOR EACH STATEMENT EXECUTE FUNCTION crm_private.gbp_autolink_trg();

REVOKE ALL ON FUNCTION crm_private.gbp_autolink(), crm_private.gbp_autolink_trg() FROM PUBLIC, anon, authenticated;
SELECT crm_private.gbp_autolink();
