-- 157: say where every lead came from, the same way everywhere.
-- Before, the Leads list put only JustDial and Walk-in apart and called every other lead "Website", so a lead the
-- team typed in by hand as "Direct Call", "Direct Message", "Referral", "WhatsApp", "Email" or "Other" showed as
-- a website enquiry, and Home's Today called Walk-in leads "Website". One pair of helpers now decides for the list
-- and Today: a key (website | justdial | walkin | manual) and a label people read.

CREATE OR REPLACE FUNCTION crm_private.lead_source_key(p_src text, p_medium text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT CASE WHEN p_src ILIKE 'justdial%' THEN 'justdial'
              WHEN p_src ILIKE 'walk%' THEN 'walkin'
              WHEN lower(coalesce(p_medium, '')) = 'manual' THEN 'manual'
              ELSE 'website' END $$;

CREATE OR REPLACE FUNCTION crm_private.lead_source_label(p_src text, p_medium text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT CASE WHEN p_src ILIKE 'justdial%' THEN 'JustDial'
              WHEN p_src ILIKE 'walk%' THEN 'Walk-in'
              WHEN lower(coalesce(p_medium, '')) = 'manual' THEN coalesce(nullif(btrim(p_src), ''), 'Added by team')
              WHEN nullif(btrim(coalesce(p_src, '')), '') IS NULL OR p_src ILIKE 'website' THEN 'Website'
              ELSE p_src END $$;

-- Point the Leads list and Home's Today (migration 152) at the helpers. Fails loudly if either changed since.
DO $$
DECLARE d text; a text; b text;
BEGIN
  d := pg_get_functiondef('public.api_leads_hub()'::regprocedure);
  a := 'CASE WHEN l.utm_source ILIKE ''justdial%'' THEN ''justdial'' WHEN l.utm_source ILIKE ''walk%'' THEN ''walkin'' ELSE ''website'' END AS source,';
  b := 'coalesce(nullif(l.utm_source, ''''), ''Website'') AS source_label,';
  IF position(a IN d) = 0 OR position(b IN d) = 0 THEN RAISE EXCEPTION 'migration 157: api_leads_hub changed'; END IF;
  d := replace(replace(d, a, 'crm_private.lead_source_key(l.utm_source, l.utm_medium) AS source,'), b, 'crm_private.lead_source_label(l.utm_source, l.utm_medium) AS source_label,');
  EXECUTE d;
  d := pg_get_functiondef('public.api_leads_today()'::regprocedure);
  a := 'CASE WHEN l.utm_source ILIKE ''justdial%'' THEN ''JustDial'' ELSE ''Website'' END';
  IF position(a IN d) = 0 THEN RAISE EXCEPTION 'migration 157: api_leads_today changed'; END IF;
  EXECUTE replace(d, a, 'crm_private.lead_source_label(l.utm_source, l.utm_medium)');
END $$;

REVOKE ALL ON FUNCTION crm_private.lead_source_key(text, text), crm_private.lead_source_label(text, text) FROM PUBLIC, anon, authenticated;
