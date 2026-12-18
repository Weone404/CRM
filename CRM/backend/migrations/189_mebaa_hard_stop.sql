-- 189 MEBAA hard stop (owner, 18 Dec 2026): no MEBAA email can be sent while mebaa_settings.sending_stopped is true.
-- The check sits in svc_mebaa_claim, which every send (first, follow-ups, manual) must pass before the mail server is touched,
-- so it holds for every screen and every user. Reading replies, the board and notes keep working.
-- To send again later: UPDATE public.mebaa_settings SET value = 'false' WHERE key = 'sending_stopped';
INSERT INTO public.mebaa_settings (key, value) VALUES ('sending_stopped', 'true'::jsonb)
ON CONFLICT (key) DO UPDATE SET value = 'true'::jsonb;

DO $$
DECLARE d text;
BEGIN
  d := pg_get_functiondef('public.svc_mebaa_claim(bigint, text, uuid)'::regprocedure);
  IF position('sending_stopped' IN d) = 0 THEN
    d := replace(d, 'PERFORM crm_private.mebaa_release_stale();',
      'PERFORM crm_private.mebaa_release_stale();
  IF coalesce((crm_private.mebaa_setting(''sending_stopped''))::text::boolean, false) THEN
    RAISE EXCEPTION ''MEBAA sending is stopped by the owner'' USING ERRCODE = ''PT423'';
  END IF;');
    EXECUTE d;
  END IF;
END $$;
