-- 170: WhatsApp go-live fixes. The payment tick only counts paid messages sent from the profile's current number
-- (test-number messages no longer mark it done), and the Meta test number is detached from the real profiles, so
-- We One Aviation and Book My Charter show "Connect WhatsApp" for their real numbers. The test number row and its
-- chats stay; reconnecting it is one tap. Re-runnable. Undo: 170_wa_go_live_down.sql.

CREATE OR REPLACE FUNCTION crm_private.wa_payment_state(p_key text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE ok_at timestamptz; bad_at timestamptz; conf timestamptz; n public.wa_number;
BEGIN
  SELECT * INTO n FROM public.wa_number x WHERE x.active AND p_key = ANY (x.brands) ORDER BY x.is_default DESC LIMIT 1;
  -- only messages from the number connected now count (a test number's messages say nothing about this account's card)
  SELECT max(m.created_at) INTO ok_at FROM public.wa_message m JOIN public.wa_conversation v ON v.id = m.conversation_id
   WHERE v.brand = p_key AND m.direction = 'out' AND m.template_name IS NOT NULL AND m.status IN ('delivered', 'read')
     AND m.created_at > greatest(now() - interval '30 days', coalesce(n.connected_at, n.created_at, now()));
  SELECT max(m.created_at) INTO bad_at FROM public.wa_message m JOIN public.wa_conversation v ON v.id = m.conversation_id
   WHERE v.brand = p_key AND m.direction = 'out' AND m.error_code = 131042 AND m.created_at > now() - interval '14 days';
  SELECT payment_confirmed_at INTO conf FROM public.wa_profile WHERE key = p_key;
  RETURN jsonb_build_object(
    'state', CASE WHEN bad_at IS NOT NULL AND (ok_at IS NULL OR bad_at > ok_at) THEN 'needed'
                  WHEN ok_at IS NOT NULL THEN 'ok' WHEN conf IS NOT NULL THEN 'added' ELSE 'unknown' END,
    'confirmed_at', conf,
    'link', CASE WHEN n.waba_id IS NOT NULL
                 THEN 'https://business.facebook.com/wa/manage/home/?waba_id=' || n.waba_id || coalesce('&business_id=' || n.business_id, '')
                 ELSE 'https://business.facebook.com/billing_hub/payment_settings' END);
END $$;

-- Meta's test number (+1 555 646 9501, phone number id 1575760532276353) stops serving the real profiles.
UPDATE public.wa_number SET active = false, is_default = false, brands = '{}', connect_state = 'disconnected',
  disconnected_at = coalesce(disconnected_at, now()), disconnect_reason = 'Test number: replaced by the real number'
 WHERE phone_number_id = '1575760532276353' AND active;
