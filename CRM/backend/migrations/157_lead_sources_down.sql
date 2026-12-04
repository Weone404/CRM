-- Undo 157: put the old source expressions back into the two functions, then drop the helpers.
DO $$
DECLARE d text;
BEGIN
  d := pg_get_functiondef('public.api_leads_hub()'::regprocedure);
  d := replace(d, 'crm_private.lead_source_key(l.utm_source, l.utm_medium) AS source,', 'CASE WHEN l.utm_source ILIKE ''justdial%'' THEN ''justdial'' WHEN l.utm_source ILIKE ''walk%'' THEN ''walkin'' ELSE ''website'' END AS source,');
  d := replace(d, 'crm_private.lead_source_label(l.utm_source, l.utm_medium) AS source_label,', 'coalesce(nullif(l.utm_source, ''''), ''Website'') AS source_label,');
  EXECUTE d;
  d := pg_get_functiondef('public.api_leads_today()'::regprocedure);
  EXECUTE replace(d, 'crm_private.lead_source_label(l.utm_source, l.utm_medium)', 'CASE WHEN l.utm_source ILIKE ''justdial%'' THEN ''JustDial'' ELSE ''Website'' END');
END $$;
DROP FUNCTION IF EXISTS crm_private.lead_source_label(text, text);
DROP FUNCTION IF EXISTS crm_private.lead_source_key(text, text);
