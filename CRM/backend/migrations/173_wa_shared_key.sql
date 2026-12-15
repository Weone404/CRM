-- 173: one Meta key for your own numbers, and a loud alert when Meta refuses it.
--   Numbers in your own Meta business (connected with "Use this number") now use the CRM's main key (Vault:
--   wa_access_token) directly instead of a copy made at connect time. Renewing the main key in WhatsApp > Settings >
--   Advanced then fixes every such number at once; nothing goes stale. Numbers connected by a client through Meta's
--   window keep their own key (it belongs to that client).
--   When Meta refuses the key (errors 10, 190, 200), the CRM raises one alert (at most every 6 hours) saying what to do.
-- Run after 172. Re-runnable. Undo: 173_wa_shared_key_down.sql.

-- A number that should use the main key: forget its own key name (the copy stays unused in the Vault).
CREATE OR REPLACE FUNCTION public.svc_wa_number_use_shared(p_pid text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  UPDATE public.wa_number SET token_name = NULL WHERE phone_number_id = p_pid
$$;

-- Meta refused the key while sending. One alert per 6 hours, with the fix.
CREATE OR REPLACE FUNCTION public.svc_wa_key_problem(p_pid text, p_code int, p_text text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF p_code IS NULL OR p_code NOT IN (10, 190, 200) THEN RETURN false; END IF;
  IF EXISTS (SELECT 1 FROM public.wa_event WHERE kind = 'meta_key_problem' AND created_at > now() - interval '6 hours') THEN RETURN false; END IF;
  PERFORM crm_private.wa_log(NULL, 'meta_key_problem',
    jsonb_build_object('phone_number_id', p_pid, 'code', p_code, 'text', left(coalesce(p_text, ''), 200)), true, 'system');
  RETURN true;
END $$;

REVOKE ALL ON FUNCTION public.svc_wa_number_use_shared(text), public.svc_wa_key_problem(text, int, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.svc_wa_number_use_shared(text), public.svc_wa_key_problem(text, int, text) TO service_role;
