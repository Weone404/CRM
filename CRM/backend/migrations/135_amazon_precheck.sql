-- 135: "Checked with Amazon" on every waiting change
-- Before anyone approves, the CRM asks Amazon's own validation whether the change would be accepted (nothing is sent
-- for real) and stores the answer on the change: ok / rejected (with Amazon's reason) / stale / manual / error.
-- Re-runnable.
ALTER TABLE public.amazon_change_queue ADD COLUMN IF NOT EXISTS precheck jsonb;

-- The change as the checker needs it. Only waiting changes; nothing is claimed or altered.
CREATE OR REPLACE FUNCTION public.svc_amz_precheck_get(p_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT to_jsonb(q) || jsonb_build_object('seller_sku', q.sku,
           'product_type', (SELECT l.product_type FROM public.amazon_listings l WHERE l.sku = q.sku))
    FROM public.amazon_change_queue q WHERE q.id = p_id AND q.status = 'pending'
$$;

-- Waiting changes that still need a check: never checked, or the last check could not reach Amazon, or older than a day.
CREATE OR REPLACE FUNCTION public.svc_amz_precheck_list(p_limit int DEFAULT 25, p_force boolean DEFAULT false) RETURNS uuid[]
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT coalesce(array_agg(id), '{}') FROM (
    SELECT q.id FROM public.amazon_change_queue q
     WHERE q.status = 'pending' AND q.sku IS NOT NULL AND q.kind <> 'ads_budget'
       AND (p_force OR q.precheck IS NULL
            OR (q.precheck->>'state' = 'error' AND (q.precheck->>'checked_at')::timestamptz < now() - interval '30 minutes')
            OR (q.precheck->>'checked_at')::timestamptz < now() - interval '24 hours')
     ORDER BY (q.precheck IS NULL) DESC, q.precheck->>'checked_at' NULLS FIRST, q.created_at
     LIMIT greatest(1, least(coalesce(p_limit, 25), 60))) s
$$;

CREATE OR REPLACE FUNCTION public.svc_amz_precheck_save(p_id uuid, p_result jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF coalesce(p_result->>'state', '') NOT IN ('ok', 'rejected', 'stale', 'manual', 'error') THEN
    RAISE EXCEPTION 'Unknown check result' USING ERRCODE = 'PT422';
  END IF;
  UPDATE public.amazon_change_queue
     SET precheck = jsonb_build_object('state', p_result->>'state', 'message', left(coalesce(p_result->>'message', ''), 600),
                                       'warnings', coalesce(p_result->'warnings', '[]'), 'checked_at', now())
   WHERE id = p_id AND status = 'pending';
END $$;

-- An edited change, or one whose product moved on, must be checked again.
CREATE OR REPLACE FUNCTION crm_private.amz_precheck_reset() RETURNS trigger
LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  IF NEW.after IS DISTINCT FROM OLD.after OR NEW.before IS DISTINCT FROM OLD.before THEN NEW.precheck := NULL; END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS amz_precheck_reset ON public.amazon_change_queue;
CREATE TRIGGER amz_precheck_reset BEFORE UPDATE OF after, before ON public.amazon_change_queue
  FOR EACH ROW EXECUTE FUNCTION crm_private.amz_precheck_reset();

REVOKE ALL ON FUNCTION public.svc_amz_precheck_get(uuid), public.svc_amz_precheck_list(int, boolean), public.svc_amz_precheck_save(uuid, jsonb)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.svc_amz_precheck_get(uuid), public.svc_amz_precheck_list(int, boolean), public.svc_amz_precheck_save(uuid, jsonb) TO service_role;
REVOKE ALL ON FUNCTION crm_private.amz_precheck_reset() FROM PUBLIC, anon, authenticated;

-- Hourly: check new waiting changes without anyone pressing a button (25 per run; Amazon allows 5 listing calls a second).
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'crm-amazon-precheck';
    PERFORM cron.schedule('crm-amazon-precheck', '47 * * * *', $job$
      SELECT net.http_post(url := 'https://syytqcadmtgowckdnbqh.supabase.co/functions/v1/amazon-execute',
        headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-token', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'crm_cron_token')),
        body := '{"check_all": true}'::jsonb, timeout_milliseconds := 140000) $job$);
  END IF;
END $$;
