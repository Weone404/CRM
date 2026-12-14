-- Undo 166 (WhatsApp Accounts / Connect). Restores the 150 versions of the functions 166 replaced and drops what it added.
-- Chats, messages and contacts imported from a phone stay (they are ordinary WhatsApp chats now).
DROP FUNCTION IF EXISTS public.api_wa_accounts();
DROP FUNCTION IF EXISTS public.api_wa_accounts_config_save(text);
DROP FUNCTION IF EXISTS public.api_wa_account_remove(uuid);
DROP FUNCTION IF EXISTS public.svc_wa_connect_save(jsonb);
DROP FUNCTION IF EXISTS public.svc_wa_number_update(text, jsonb);
DROP FUNCTION IF EXISTS public.svc_wa_sync_due();
DROP FUNCTION IF EXISTS public.svc_wa_echo(jsonb);
DROP FUNCTION IF EXISTS public.svc_wa_history(jsonb);
DROP FUNCTION IF EXISTS public.svc_wa_contacts_sync(jsonb);
DROP FUNCTION IF EXISTS public.svc_wa_account_event(jsonb);
DROP FUNCTION IF EXISTS crm_private.wa_conv_for(text, text, text, boolean, text);
DROP FUNCTION IF EXISTS crm_private.wa_brand_of(text);
DROP FUNCTION IF EXISTS public.svc_wa_secrets(text, text);
DROP FUNCTION IF EXISTS public.svc_wa_templates_meta(jsonb, text);
DROP FUNCTION IF EXISTS crm_private.wa_number_for(text, text);

CREATE OR REPLACE FUNCTION public.svc_wa_secrets() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object(
    'token', crm_private.wa_secret('access_token'), 'app_secret', crm_private.wa_secret('app_secret'),
    'verify_token', crm_private.wa_secret('verify_token'), 'version', crm_private.wa_api_version(),
    'phone_number_id', n.phone_number_id, 'waba_id', n.waba_id, 'app_id', n.app_id)
  FROM (SELECT 1) one LEFT JOIN LATERAL (SELECT * FROM public.wa_number ORDER BY is_default DESC, created_at LIMIT 1) n ON true
$$;

CREATE OR REPLACE FUNCTION public.svc_wa_inbound(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  wid text := regexp_replace(coalesce(p ->> 'from', ''), '\D', '', 'g'); c public.wa_contact; conv uuid; v_brand text;
  isnew boolean := false; s public.wa_settings; lid uuid; prev public.wa_conversation;
BEGIN
  IF wid !~ '^[0-9]{8,15}$' OR coalesce(p ->> 'wamid', '') = '' THEN RETURN jsonb_build_object('skip', 'bad message'); END IF;
  IF EXISTS (SELECT 1 FROM public.wa_message WHERE wamid = p ->> 'wamid') THEN RETURN jsonb_build_object('duplicate', true); END IF;
  PERFORM pg_advisory_xact_lock(hashtext('wa|' || wid));
  SELECT * INTO s FROM public.wa_settings WHERE id;
  SELECT * INTO c FROM public.wa_contact WHERE wa_id = wid;
  IF NOT FOUND THEN
    isnew := true;
    INSERT INTO public.wa_contact (wa_id, name, profile_name, first_source, opted_in, opt_in_source, opt_in_at)
    VALUES (wid, left(nullif(p ->> 'profile_name', ''), 120), left(nullif(p ->> 'profile_name', ''), 120),
            CASE WHEN p ? 'referral' THEN 'ctwa' ELSE 'whatsapp_inbound' END, true, 'messaged_us', now())
    RETURNING * INTO c;
    -- A new person who wrote to us becomes a lead (Leads > We One Aviation), when switched on.
    IF coalesce((s.auto_sources ->> 'whatsapp_inbound')::boolean, false) AND c.phone10 IS NOT NULL THEN
      BEGIN
        INSERT INTO public.lead (name, phone, utm_source, utm_medium, status, dedup_key)
        VALUES (coalesce(c.name, 'WhatsApp ' || c.phone10), c.phone10, 'whatsapp', CASE WHEN p ? 'referral' THEN 'ctwa' ELSE 'direct' END,
                'new', '+91' || c.phone10)
        ON CONFLICT (dedup_key) DO NOTHING RETURNING id INTO lid;
        IF lid IS NULL THEN SELECT id INTO lid FROM public.lead WHERE dedup_key = '+91' || c.phone10; END IF;
        UPDATE public.wa_contact SET lead_id = coalesce(lead_id, lid) WHERE id = c.id RETURNING * INTO c;
      EXCEPTION WHEN OTHERS THEN
        INSERT INTO public.wa_error (place, detail, ctx) VALUES ('inbound_lead', left(SQLERRM, 500), jsonb_build_object('wa_id', wid));
      END;
    END IF;
  ELSE
    UPDATE public.wa_contact SET profile_name = coalesce(nullif(p ->> 'profile_name', ''), profile_name),
      name = coalesce(name, nullif(p ->> 'profile_name', '')), not_on_whatsapp = false, updated_at = now()
    WHERE id = c.id RETURNING * INTO c;
  END IF;
  -- The chat they are answering: the one we wrote in last (a person can be in both Aviation and Charter).
  SELECT * INTO prev FROM public.wa_conversation WHERE contact_id = c.id
   ORDER BY greatest(last_outbound_at, last_inbound_at, created_at) DESC NULLS LAST LIMIT 1;
  v_brand := coalesce(prev.brand, c.brand, 'aviation');
  INSERT INTO public.wa_conversation (contact_id, brand, source) VALUES (c.id, v_brand, c.first_source)
  ON CONFLICT (contact_id, brand) DO NOTHING;
  SELECT w.id INTO conv FROM public.wa_conversation w WHERE w.contact_id = c.id AND w.brand = v_brand;
  INSERT INTO public.wa_message (conversation_id, direction, wamid, kind, body, payload, status, created_at)
  VALUES (conv, 'in', p ->> 'wamid', coalesce(p ->> 'kind', 'text'),
          left(coalesce(nullif(p ->> 'text', ''), nullif(p ->> 'button_title', ''), nullif(p ->> 'caption', '')), 4000),
          coalesce(p -> 'payload', '{}'), 'received', coalesce(to_timestamp(nullif(p ->> 'ts', '')::bigint), now()))
  ON CONFLICT (wamid) DO NOTHING;
  IF NOT FOUND THEN RETURN jsonb_build_object('duplicate', true); END IF;
  UPDATE public.wa_conversation SET last_inbound_at = now(), last_message_at = now(), unread = unread + 1,
    last_preview = left(coalesce(nullif(p ->> 'text', ''), nullif(p ->> 'button_title', ''), '[' || coalesce(p ->> 'kind', 'message') || ']'), 140),
    next_followup_at = NULL,                                       -- they replied: no more follow-ups
    status = CASE WHEN status = 'closed' THEN 'bot' ELSE status END, updated_at = now()
  WHERE id = conv;
  UPDATE public.wa_settings SET last_inbound_at = now() WHERE id;
  IF isnew AND p ? 'referral' THEN
    PERFORM crm_private.wa_log(conv, 'ctwa_in', jsonb_build_object('referral', p -> 'referral'));
  END IF;
  RETURN crm_private.wa_ctx(conv) || jsonb_build_object('conversation_id', conv, 'is_new', isnew,
    -- The bot answers test numbers any time (Setup's test step), everyone else only once live and out of Test mode.
    'bot_on', NOT s.pause_all AND (wid = ANY (ARRAY(SELECT crm_private.wa_wa_id(t) FROM unnest(s.test_numbers) t))
                                   OR (s.enabled AND NOT s.test_mode)));
END $$;

CREATE OR REPLACE FUNCTION public.svc_wa_templates_meta(p_items jsonb) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE it jsonb; n int := 0;
BEGIN
  FOR it IN SELECT * FROM jsonb_array_elements(coalesce(p_items, '[]')) LOOP
    UPDATE public.wa_template SET meta_status = lower(coalesce(it ->> 'status', meta_status)), meta_id = coalesce(it ->> 'id', meta_id),
      category = CASE WHEN upper(it ->> 'category') IN ('UTILITY', 'MARKETING') THEN upper(it ->> 'category') ELSE category END,
      rejection_reason = nullif(nullif(it ->> 'rejected_reason', ''), 'NONE'), synced_at = now()
    WHERE name = it ->> 'name' AND language = coalesce(it ->> 'language', language);
    IF FOUND THEN n := n + 1; END IF;
  END LOOP;
  RETURN n;
END $$;

REVOKE ALL ON FUNCTION public.svc_wa_secrets(), public.svc_wa_templates_meta(jsonb), public.svc_wa_inbound(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.svc_wa_secrets(), public.svc_wa_templates_meta(jsonb), public.svc_wa_inbound(jsonb) TO service_role;

ALTER TABLE public.wa_number DROP CONSTRAINT IF EXISTS wa_number_state_chk;
ALTER TABLE public.wa_number DROP COLUMN IF EXISTS business_id, DROP COLUMN IF EXISTS is_coexistence, DROP COLUMN IF EXISTS token_name,
  DROP COLUMN IF EXISTS active, DROP COLUMN IF EXISTS connect_state, DROP COLUMN IF EXISTS connected_at, DROP COLUMN IF EXISTS connected_by,
  DROP COLUMN IF EXISTS disconnected_at, DROP COLUMN IF EXISTS disconnect_reason, DROP COLUMN IF EXISTS contacts_sync_at,
  DROP COLUMN IF EXISTS contacts_sync_id, DROP COLUMN IF EXISTS history_sync_at, DROP COLUMN IF EXISTS history_sync_id,
  DROP COLUMN IF EXISTS sync_tried_at, DROP COLUMN IF EXISTS sync_error, DROP COLUMN IF EXISTS history_progress,
  DROP COLUMN IF EXISTS history_done_at, DROP COLUMN IF EXISTS contacts_imported, DROP COLUMN IF EXISTS messages_imported, DROP COLUMN IF EXISTS steps;
ALTER TABLE public.wa_settings DROP COLUMN IF EXISTS es_config_id;
ALTER TABLE public.wa_template DROP COLUMN IF EXISTS brand, DROP COLUMN IF EXISTS waba_id;
DROP INDEX IF EXISTS public.wa_contact_user_idx;
ALTER TABLE public.wa_contact DROP COLUMN IF EXISTS phone_book, DROP COLUMN IF EXISTS phone_book_name, DROP COLUMN IF EXISTS user_id;
