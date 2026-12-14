-- Undo 170: the 169 payment check, and the test number serves both profiles again.
CREATE OR REPLACE FUNCTION crm_private.wa_payment_state(p_key text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE ok_at timestamptz; bad_at timestamptz; conf timestamptz; n public.wa_number;
BEGIN
  SELECT max(m.created_at) INTO ok_at FROM public.wa_message m JOIN public.wa_conversation v ON v.id = m.conversation_id
   WHERE v.brand = p_key AND m.direction = 'out' AND m.template_name IS NOT NULL AND m.status IN ('delivered', 'read')
     AND m.created_at > now() - interval '30 days';
  SELECT max(m.created_at) INTO bad_at FROM public.wa_message m JOIN public.wa_conversation v ON v.id = m.conversation_id
   WHERE v.brand = p_key AND m.direction = 'out' AND m.error_code = 131042 AND m.created_at > now() - interval '14 days';
  SELECT payment_confirmed_at INTO conf FROM public.wa_profile WHERE key = p_key;
  SELECT * INTO n FROM public.wa_number x WHERE x.active AND p_key = ANY (x.brands) ORDER BY x.is_default DESC LIMIT 1;
  RETURN jsonb_build_object(
    'state', CASE WHEN bad_at IS NOT NULL AND (ok_at IS NULL OR bad_at > ok_at) THEN 'needed'
                  WHEN ok_at IS NOT NULL THEN 'ok' WHEN conf IS NOT NULL THEN 'added' ELSE 'unknown' END,
    'confirmed_at', conf,
    'link', CASE WHEN n.waba_id IS NOT NULL
                 THEN 'https://business.facebook.com/wa/manage/home/?waba_id=' || n.waba_id || coalesce('&business_id=' || n.business_id, '')
                 ELSE 'https://business.facebook.com/billing_hub/payment_settings' END);
END $$;
UPDATE public.wa_number SET active = true, is_default = true, brands = '{aviation,charter}', connect_state = 'connected',
  disconnected_at = NULL, disconnect_reason = NULL
 WHERE phone_number_id = '1575760532276353' AND NOT EXISTS (SELECT 1 FROM public.wa_number WHERE active);
