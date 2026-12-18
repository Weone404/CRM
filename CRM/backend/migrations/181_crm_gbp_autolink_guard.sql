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
         AND (SELECT count(*) FROM public.gbp_location x WHERE x.connection_id = l.connection_id) = 1
         AND NOT EXISTS (SELECT 1 FROM public.web_site o WHERE o.id <> s.id AND crm_private.gbp_host(o.url) = crm_private.gbp_host(l.website))
         AND NOT EXISTS (SELECT 1 FROM public.gbp_site_link k WHERE k.location_id = l.id);
    END IF;
    IF coalesce(array_length(cand, 1), 0) = 1 THEN
      INSERT INTO public.gbp_site_link (site_id, location_id) VALUES (s.id, cand[1]) ON CONFLICT DO NOTHING;
      UPDATE public.gbp_location SET tracked = true WHERE id = cand[1] AND NOT tracked;
      n := n + 1;
    END IF;
  END LOOP;
  RETURN n;
END $$;
REVOKE ALL ON FUNCTION crm_private.gbp_autolink() FROM PUBLIC, anon, authenticated;
