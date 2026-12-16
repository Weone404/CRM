-- 174: Legal Group (legalgroup.in) website enquiries -> CRM Leads, own "Legal Group" tab.
--
-- What it does
--   1. Allows lead.segment = 'legal' (Pilot Training / Charter / Legal Group).
--   2. crm_private.ingest_legal_lead(): validated insert from the legalgroup.in server; repeat enquiries
--      from the same mobile re-open the existing Legal Group lead instead of creating a duplicate.
--   3. Token "crm_legal_ingest_token" in Supabase Vault + svc_* wrappers for the crm-leads Edge Function
--      (route POST /crm-leads/legal), same pattern as Book My Charter (migration 052).
--   4. WhatsApp automation skips Legal Group leads: the We One Aviation / Book My Charter welcome
--      messages must never go to a law-firm enquiry.
-- Nothing else changes: aviation and charter leads, JustDial, ads and WhatsApp keep working as before.
--
-- Run once in the Supabase SQL Editor (project "GenLio", ref syytqcadmtgowckdnbqh). Safe to re-run.
-- After running: SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'crm_legal_ingest_token';
-- and put that value in Vercel (legalgroup.in project) as CRM_LEGAL_INGEST_TOKEN.

BEGIN;

-- 1. Segment ------------------------------------------------------------------------------
ALTER TABLE public.lead DROP CONSTRAINT IF EXISTS lead_segment_check;
ALTER TABLE public.lead ADD CONSTRAINT lead_segment_check CHECK (segment IN ('aviation', 'charter', 'legal'));

-- 2. Ingest -------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION crm_private.ingest_legal_lead(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  nm text := left(btrim(coalesce(p->>'name', '')), 120);
  raw_phone text := left(btrim(coalesce(p->>'phone', '')), 30);
  matter text := left(btrim(coalesce(p->>'matter', '')), 40);
  msg text := left(btrim(coalesce(p->>'message', '')), 1000);
  key text; ex uuid; lid uuid;
BEGIN
  IF jsonb_typeof(p) IS DISTINCT FROM 'object' THEN RETURN jsonb_build_object('error', 'Expected a JSON object'); END IF;
  IF length(nm) < 2 THEN RETURN jsonb_build_object('error', 'Name is required'); END IF;
  IF length(regexp_replace(raw_phone, '\D', '', 'g')) NOT BETWEEN 10 AND 13 THEN
    RETURN jsonb_build_object('error', 'A valid phone number is required');
  END IF;
  IF matter NOT IN ('Criminal', 'Family', 'Property', 'Civil', 'Other') THEN matter := 'Other'; END IF;
  IF coalesce((p->>'consent')::boolean, false) IS NOT TRUE THEN RETURN jsonb_build_object('error', 'Consent is required'); END IF;

  key := 'legal:' || crm_private.norm_phone(raw_phone);
  PERFORM pg_advisory_xact_lock(hashtext('lead|' || key));      -- two identical submits at once -> one lead
  SELECT l.id INTO ex FROM public.lead l WHERE l.dedup_key = key;
  IF FOUND THEN
    PERFORM crm_private.lead_reopen(ex, 'Enquired again on legalgroup.in (' || matter || ')');
    IF msg <> '' THEN UPDATE public.lead SET last_note = msg WHERE id = ex; END IF;
    INSERT INTO public.audit_log (action, entity, payload)
    VALUES ('repeat', 'lead', jsonb_build_object('lead_id', ex, 'segment', 'legal', 'source', 'Legal Group website', 'matter', matter,
            'page', p->>'page', 'consent_at', p->>'consent_at'));
    RETURN jsonb_build_object('status', 'duplicate', 'lead_id', ex);
  END IF;

  INSERT INTO public.lead (name, phone, email, course_interest, utm_source, utm_medium, utm_campaign, status, dedup_key, segment, last_note)
  VALUES (nm, raw_phone, nullif(left(btrim(coalesce(p->>'email', '')), 200), ''), matter,
          'Legal Group website', coalesce(nullif(left(btrim(p->>'utm_medium'), 200), ''), 'website'),
          coalesce(nullif(left(btrim(p->>'utm_campaign'), 200), ''), nullif(left(btrim(p->>'page'), 200), '')),
          'new', key, 'legal', nullif(msg, ''))
  RETURNING id INTO lid;
  INSERT INTO public.audit_log (action, entity, payload)
  VALUES ('create', 'lead', jsonb_build_object('lead_id', lid, 'segment', 'legal', 'source', 'Legal Group website', 'matter', matter,
          'page', p->>'page', 'utm_source', p->>'utm_source', 'gclid', p->>'gclid',
          'consent', true, 'consent_at', p->>'consent_at', 'consent_text', left(p->>'consent_text', 300)));
  RETURN jsonb_build_object('status', 'created', 'lead_id', lid);
END $$;

-- 3. Token + service wrappers -------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'crm_legal_ingest_token') THEN
    PERFORM vault.create_secret(encode(extensions.gen_random_bytes(24), 'hex'), 'crm_legal_ingest_token',
                                'Token for legalgroup.in sending website enquiries (crm-leads Edge Function, /legal)');
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.svc_ingest_legal_lead(payload jsonb) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$ SELECT crm_private.ingest_legal_lead(payload) $$;
CREATE OR REPLACE FUNCTION public.svc_legal_token_ok(token text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$ SELECT crm_private.token_ok('crm_legal_ingest_token', token) $$;

REVOKE ALL ON FUNCTION crm_private.ingest_legal_lead(jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.svc_ingest_legal_lead(jsonb), public.svc_legal_token_ok(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.svc_ingest_legal_lead(jsonb), public.svc_legal_token_ok(text) TO service_role;

-- 4. WhatsApp: same function as migration 150, plus the Legal Group skip at the top -----------
CREATE OR REPLACE FUNCTION crm_private.wa_on_lead() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NEW.segment = 'legal' THEN RETURN NULL; END IF;   -- migration 174: no aviation/charter WhatsApp for law-firm enquiries
  BEGIN
    PERFORM crm_private.wa_intake('lead', NEW.id, NEW.name, NEW.phone, crm_private.wa_source_of(NEW.utm_source, NEW.segment), NEW.segment);
  EXCEPTION WHEN OTHERS THEN
    BEGIN INSERT INTO public.wa_error (place, detail, ctx) VALUES ('lead_trigger', left(SQLERRM, 500), jsonb_build_object('lead_id', NEW.id));
    EXCEPTION WHEN OTHERS THEN NULL; END;
  END;
  RETURN NULL;
END $$;

COMMIT;

-- Check (should return 1 row, segment legal, then delete the test lead):
-- SELECT public.svc_ingest_legal_lead('{"name":"Test Legal","phone":"9999900000","matter":"Civil","consent":true,"page":"/contact"}');
-- DELETE FROM public.lead WHERE dedup_key = 'legal:' || crm_private.norm_phone('9999900000');
