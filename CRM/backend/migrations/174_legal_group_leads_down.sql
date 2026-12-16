-- Undo 174. Legal Group leads must be removed or moved first, or the constraint will fail.
BEGIN;
DROP FUNCTION IF EXISTS public.svc_ingest_legal_lead(jsonb);
DROP FUNCTION IF EXISTS public.svc_legal_token_ok(text);
DROP FUNCTION IF EXISTS crm_private.ingest_legal_lead(jsonb);
CREATE OR REPLACE FUNCTION crm_private.wa_on_lead() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  BEGIN
    PERFORM crm_private.wa_intake('lead', NEW.id, NEW.name, NEW.phone, crm_private.wa_source_of(NEW.utm_source, NEW.segment), NEW.segment);
  EXCEPTION WHEN OTHERS THEN
    BEGIN INSERT INTO public.wa_error (place, detail, ctx) VALUES ('lead_trigger', left(SQLERRM, 500), jsonb_build_object('lead_id', NEW.id));
    EXCEPTION WHEN OTHERS THEN NULL; END;
  END;
  RETURN NULL;
END $$;
ALTER TABLE public.lead DROP CONSTRAINT IF EXISTS lead_segment_check;
ALTER TABLE public.lead ADD CONSTRAINT lead_segment_check CHECK (segment IN ('aviation', 'charter'));
-- The Vault secret crm_legal_ingest_token is left in place; delete it in Vault if no longer needed.
COMMIT;
