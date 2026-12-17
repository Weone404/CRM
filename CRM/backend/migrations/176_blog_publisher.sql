-- 176 Blog publisher: approver notifications (push + email, reminders on day 2 and day 5 for manual approval),
-- secrets for the websites' refresh endpoint and IndexNow, and the 15-minute publisher schedule.
-- Safe to run more than once.

ALTER TABLE public.blog_posts ADD COLUMN IF NOT EXISTS notified_at  timestamptz;
ALTER TABLE public.blog_posts ADD COLUMN IF NOT EXISTS notify_count int NOT NULL DEFAULT 0;

-- Entering "waiting for approval" again starts the notifications again.
CREATE OR REPLACE FUNCTION crm_private.blog_posts_notify_reset()
RETURNS trigger LANGUAGE plpgsql SET search_path TO '' AS $$
BEGIN
  IF NEW.status = 'awaiting_approval' AND (TG_OP = 'INSERT' OR OLD.status <> 'awaiting_approval' OR NEW.version <> OLD.version) THEN
    NEW.notified_at := NULL; NEW.notify_count := 0;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS blog_posts_notify_reset ON public.blog_posts;
CREATE TRIGGER blog_posts_notify_reset BEFORE INSERT OR UPDATE ON public.blog_posts FOR EACH ROW EXECUTE FUNCTION crm_private.blog_posts_notify_reset();

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'crm_blog_revalidate_secret') THEN
    PERFORM vault.create_secret(encode(extensions.gen_random_bytes(24), 'hex'), 'crm_blog_revalidate_secret', 'Websites: refresh a blog page after publishing');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'crm_indexnow_key') THEN
    PERFORM vault.create_secret(encode(extensions.gen_random_bytes(16), 'hex'), 'crm_indexnow_key', 'IndexNow key (each website serves /<key>.txt)');
  END IF;
END $$;

CREATE OR REPLACE FUNCTION crm_private.blog_cron_ok(p_token text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT coalesce(length(p_token) >= 32 AND p_token = (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'crm_cron_token'), false)
$$;

CREATE OR REPLACE FUNCTION public.svc_blog_tick(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT crm_private.blog_cron_ok(p_token) THEN RAISE EXCEPTION 'Bad cron token' USING ERRCODE = 'PT401'; END IF;
  RETURN jsonb_build_object('live', crm_private.blog_tick(),
    'sites', (SELECT coalesce(jsonb_object_agg(w.id, jsonb_build_object('name', w.name, 'url', w.url, 'revalidate_url', s.revalidate_url)), '{}')
              FROM public.web_site w JOIN public.site_agent_settings s ON s.site_id = w.id),
    'revalidate_secret', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'crm_blog_revalidate_secret'),
    'indexnow_key', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'crm_indexnow_key'));
END $$;

-- Who to tell, and how: the site's approver, or every Admin when no approver is set.
-- Manual approval: first notice, then reminders after 2 and 5 days. Timed review: one notice (the timer decides).
CREATE OR REPLACE FUNCTION public.svc_blog_notify_claim(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE out jsonb;
BEGIN
  IF NOT crm_private.blog_cron_ok(p_token) THEN RAISE EXCEPTION 'Bad cron token' USING ERRCODE = 'PT401'; END IF;
  WITH due AS (
    SELECT b.id, b.site_id, b.title, b.lang, b.review_deadline, b.notify_count, s.approver_id, w.name AS site
    FROM public.blog_posts b JOIN public.site_agent_settings s ON s.site_id = b.site_id JOIN public.web_site w ON w.id = b.site_id
    WHERE b.status = 'awaiting_approval' AND (
      b.notified_at IS NULL
      OR (s.approval_mode = 'manual' AND b.notify_count = 1 AND b.notified_at < now() - interval '2 days')
      OR (s.approval_mode = 'manual' AND b.notify_count = 2 AND b.notified_at < now() - interval '3 days'))
    FOR UPDATE OF b SKIP LOCKED
  ), marked AS (
    UPDATE public.blog_posts b SET notified_at = now(), notify_count = b.notify_count + 1 FROM due WHERE b.id = due.id RETURNING b.id
  ), people AS (
    SELECT d.id AS post_id, e.id AS employee_id, e.email
    FROM due d JOIN public.employee e ON (d.approver_id IS NOT NULL AND e.id = d.approver_id)
      OR (d.approver_id IS NULL AND e.department::text = 'Admin' AND coalesce(e.active, true))
  )
  SELECT jsonb_build_object(
    'items', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'site_id', d.site_id, 'site', d.site, 'title', d.title, 'lang', d.lang,
               'review_deadline', d.review_deadline, 'reminder', d.notify_count > 0,
               'to', (SELECT coalesce(jsonb_agg(DISTINCT p.employee_id), '[]') FROM people p WHERE p.post_id = d.id),
               'emails', (SELECT coalesce(jsonb_agg(DISTINCT p.email) FILTER (WHERE p.email IS NOT NULL), '[]') FROM people p WHERE p.post_id = d.id))), '[]')
              FROM due d WHERE EXISTS (SELECT 1 FROM marked m WHERE m.id = d.id)),
    'subs', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'employee_id', a.employee_id, 'endpoint', a.endpoint,
               'keys', jsonb_build_object('p256dh', a.p256dh, 'auth', a.auth))), '[]')
             FROM public.amazon_push_subs a WHERE a.employee_id IN (SELECT employee_id FROM people)))
  INTO out;
  RETURN out;
END $$;

REVOKE ALL ON FUNCTION public.svc_blog_notify_claim(text), public.svc_blog_tick(text), crm_private.blog_cron_ok(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.svc_blog_notify_claim(text), public.svc_blog_tick(text) TO service_role;

-- Every 15 minutes: publish what is due, refresh the website pages, ping IndexNow, notify approvers.
DO $$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'crm-blog-publisher';
  PERFORM cron.schedule('crm-blog-publisher', '*/15 * * * *', $job$
    SELECT net.http_post(url := 'https://syytqcadmtgowckdnbqh.supabase.co/functions/v1/crm-blog-publisher',
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-token', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'crm_cron_token')),
      body := '{}'::jsonb, timeout_milliseconds := 150000)
  $job$);
END $$;
