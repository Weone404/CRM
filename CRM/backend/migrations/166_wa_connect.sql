-- 166: WhatsApp > Accounts: "Connect WhatsApp" (Meta Embedded Signup v4 with Coexistence) and one number per brand.
--
--   Accounts > + New > Connect WhatsApp  ->  Meta's own window (the business keeps using the WhatsApp Business app)  ->
--   wa-admin "connect" swaps the one-time code for the business token (Vault), subscribes the app to the account, registers
--   the number when it is not on the app, asks Meta for the phone's contacts and chat history (allowed once, within 24 h),
--   submits that brand's starter templates and runs the checks.  Everything after the tap is automatic.
--
--   One number per brand (We One Aviation = aviation, Book My Charter = charter): replies and sends use the number of the
--   chat's brand. Messages typed on the phone app (smb_message_echoes) and the imported history show in the Inbox, and a
--   chat a person handled on the phone is not touched by the bot.
--
-- Run after 150. Re-runnable. Only WhatsApp tables and functions change (Leads, Academy, ADS, Amazon untouched).
-- Undo: 166_wa_connect_down.sql.

-- =====================================================================================================================
-- 1. Columns
-- =====================================================================================================================
ALTER TABLE public.wa_number
  ADD COLUMN IF NOT EXISTS business_id text,
  ADD COLUMN IF NOT EXISTS is_coexistence boolean NOT NULL DEFAULT false,      -- number also stays on the WhatsApp Business app
  ADD COLUMN IF NOT EXISTS token_name text,                                    -- Vault secret 'wa_' || token_name (NULL = wa_access_token)
  ADD COLUMN IF NOT EXISTS active boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS connect_state text NOT NULL DEFAULT 'connected',
  ADD COLUMN IF NOT EXISTS connected_at timestamptz, ADD COLUMN IF NOT EXISTS connected_by uuid,
  ADD COLUMN IF NOT EXISTS disconnected_at timestamptz, ADD COLUMN IF NOT EXISTS disconnect_reason text,
  ADD COLUMN IF NOT EXISTS contacts_sync_at timestamptz, ADD COLUMN IF NOT EXISTS contacts_sync_id text,
  ADD COLUMN IF NOT EXISTS history_sync_at timestamptz, ADD COLUMN IF NOT EXISTS history_sync_id text,
  ADD COLUMN IF NOT EXISTS sync_tried_at timestamptz, ADD COLUMN IF NOT EXISTS sync_error text,
  ADD COLUMN IF NOT EXISTS history_progress int, ADD COLUMN IF NOT EXISTS history_done_at timestamptz,
  ADD COLUMN IF NOT EXISTS contacts_imported int NOT NULL DEFAULT 0, ADD COLUMN IF NOT EXISTS messages_imported int NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS steps jsonb NOT NULL DEFAULT '{}';                  -- the progress list Accounts shows
DO $$ BEGIN
  ALTER TABLE public.wa_number ADD CONSTRAINT wa_number_state_chk
    CHECK (connect_state IN ('connected', 'syncing', 'attention', 'disconnected'));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

ALTER TABLE public.wa_settings ADD COLUMN IF NOT EXISTS es_config_id text DEFAULT '1675359144132756';   -- Facebook Login for Business configuration

ALTER TABLE public.wa_template ADD COLUMN IF NOT EXISTS brand text, ADD COLUMN IF NOT EXISTS waba_id text;
UPDATE public.wa_template SET brand = CASE WHEN name LIKE 'bmc\_%' OR purpose = 'charter' THEN 'charter' ELSE 'aviation' END
 WHERE brand IS NULL;
ALTER TABLE public.wa_template ALTER COLUMN brand SET DEFAULT 'aviation';

ALTER TABLE public.wa_contact
  ADD COLUMN IF NOT EXISTS phone_book boolean NOT NULL DEFAULT false,          -- saved in the business's WhatsApp app contacts
  ADD COLUMN IF NOT EXISTS phone_book_name text,
  ADD COLUMN IF NOT EXISTS user_id text;                                       -- Meta's business-scoped user id (usernames)
CREATE INDEX IF NOT EXISTS wa_contact_user_idx ON public.wa_contact (user_id) WHERE user_id IS NOT NULL;

-- =====================================================================================================================
-- 2. Which number serves a brand, and its secrets
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION crm_private.wa_number_for(p_brand text DEFAULT NULL, p_pid text DEFAULT NULL) RETURNS public.wa_number
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT n.* FROM public.wa_number n
   WHERE (p_pid IS NOT NULL AND n.phone_number_id = p_pid)
      OR (p_pid IS NULL AND n.active AND (p_brand IS NULL OR p_brand = ANY (n.brands)))
   ORDER BY (p_pid IS NOT NULL AND n.phone_number_id = p_pid) DESC, n.is_default DESC, n.connected_at DESC NULLS LAST, n.created_at
   LIMIT 1
$$;

-- Old callers use svc_wa_secrets() with no arguments: same answer as before (the default number).
DROP FUNCTION IF EXISTS public.svc_wa_secrets();
CREATE OR REPLACE FUNCTION public.svc_wa_secrets(p_brand text DEFAULT NULL, p_phone_number_id text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE n public.wa_number;
BEGIN
  n := crm_private.wa_number_for(p_brand, nullif(p_phone_number_id, ''));
  IF n.id IS NULL AND p_brand IS NOT NULL THEN n := crm_private.wa_number_for(NULL, NULL); END IF;
  RETURN jsonb_build_object(
    'token', coalesce(CASE WHEN n.token_name IS NOT NULL THEN crm_private.wa_secret(n.token_name) END, crm_private.wa_secret('access_token')),
    'app_secret', crm_private.wa_secret('app_secret'), 'verify_token', crm_private.wa_secret('verify_token'),
    'version', crm_private.wa_api_version(),
    'phone_number_id', n.phone_number_id, 'waba_id', n.waba_id,
    'app_id', coalesce(n.app_id, (SELECT x.app_id FROM public.wa_number x WHERE x.app_id IS NOT NULL ORDER BY x.is_default DESC LIMIT 1)),
    'brands', to_jsonb(n.brands), 'display_phone', n.display_phone, 'is_coexistence', coalesce(n.is_coexistence, false));
END $$;

-- =====================================================================================================================
-- 3. Connect (called by wa-admin after Meta's window closes; the token never reaches the browser)
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION public.svc_wa_connect_save(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  pid text := nullif(regexp_replace(coalesce(p ->> 'phone_number_id', ''), '\D', '', 'g'), '');
  wid text := nullif(regexp_replace(coalesce(p ->> 'waba_id', ''), '\D', '', 'g'), '');
  v_brand text := coalesce(nullif(p ->> 'brand', ''), 'aviation');
  tok text := btrim(coalesce(p ->> 'token', ''));
  coex boolean := coalesce((p ->> 'is_coexistence')::boolean, false);
  sid uuid; n public.wa_number; old_waba text;
BEGIN
  IF pid IS NULL OR wid IS NULL THEN RAISE EXCEPTION 'Meta did not return the phone number and account ids' USING ERRCODE = 'PT422'; END IF;
  IF v_brand NOT IN ('aviation', 'charter') THEN RAISE EXCEPTION 'Unknown brand' USING ERRCODE = 'PT400'; END IF;
  IF length(tok) < 20 OR tok ~ '\s' THEN RAISE EXCEPTION 'Meta did not return a usable token' USING ERRCODE = 'PT422'; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('wa_connect'));
  SELECT id INTO sid FROM vault.secrets WHERE name = 'wa_token_' || pid;
  IF sid IS NULL THEN PERFORM vault.create_secret(tok, 'wa_token_' || pid, 'WhatsApp business token for number ' || pid);
  ELSE PERFORM vault.update_secret(sid, tok); END IF;
  SELECT n0.waba_id INTO old_waba FROM public.wa_number n0 WHERE n0.active AND v_brand = ANY (n0.brands) ORDER BY n0.is_default DESC LIMIT 1;

  INSERT INTO public.wa_number (label, brands, phone_number_id, waba_id, app_id, business_id, display_phone, verified_name,
    quality_rating, status, is_default, is_coexistence, token_name, active, connect_state, connected_at, connected_by,
    disconnected_at, disconnect_reason, steps)
  VALUES (coalesce(nullif(btrim(p ->> 'label'), ''), CASE v_brand WHEN 'charter' THEN 'Book My Charter' ELSE 'We One Aviation' END),
    ARRAY[v_brand], pid, wid, nullif(p ->> 'app_id', ''), nullif(p ->> 'business_id', ''), nullif(p ->> 'display_phone', ''),
    nullif(p ->> 'verified_name', ''), nullif(p ->> 'quality_rating', ''), nullif(p ->> 'status', ''), true, coex, 'token_' || pid,
    true, CASE WHEN coex THEN 'syncing' ELSE 'connected' END, now(), nullif(p ->> 'by', '')::uuid, NULL, NULL,
    jsonb_build_object('connected', now()))
  ON CONFLICT (phone_number_id) DO UPDATE SET
    label = EXCLUDED.label, brands = EXCLUDED.brands, waba_id = EXCLUDED.waba_id, app_id = coalesce(EXCLUDED.app_id, public.wa_number.app_id),
    business_id = coalesce(EXCLUDED.business_id, public.wa_number.business_id),
    display_phone = coalesce(EXCLUDED.display_phone, public.wa_number.display_phone),
    verified_name = coalesce(EXCLUDED.verified_name, public.wa_number.verified_name),
    quality_rating = coalesce(EXCLUDED.quality_rating, public.wa_number.quality_rating), status = coalesce(EXCLUDED.status, public.wa_number.status),
    is_default = true, is_coexistence = EXCLUDED.is_coexistence, token_name = EXCLUDED.token_name, active = true,
    connect_state = EXCLUDED.connect_state, connected_at = now(), connected_by = EXCLUDED.connected_by,
    disconnected_at = NULL, disconnect_reason = NULL, sync_error = NULL,
    -- a reconnect is a new onboarding: Meta allows a fresh contacts + history request
    contacts_sync_at = NULL, contacts_sync_id = NULL, history_sync_at = NULL, history_sync_id = NULL, sync_tried_at = NULL,
    history_progress = NULL, history_done_at = NULL, steps = EXCLUDED.steps
  RETURNING * INTO n;

  -- This number now serves the brand: other numbers stop serving it (kept for their chat history).
  UPDATE public.wa_number SET brands = array_remove(brands, v_brand), is_default = false WHERE id <> n.id;
  UPDATE public.wa_number SET active = false WHERE id <> n.id AND cardinality(brands) = 0;
  -- Templates belong to one WhatsApp account: the brand's templates go to Meta again for the new account.
  IF old_waba IS DISTINCT FROM wid THEN
    UPDATE public.wa_template SET meta_status = 'draft', meta_id = NULL, rejection_reason = NULL, waba_id = NULL, synced_at = NULL
     WHERE brand = v_brand AND waba_id IS DISTINCT FROM wid;
  END IF;
  DELETE FROM public.wa_setup_check WHERE step IN ('number', 'ids', 'subscribed', 'registered', 'templates', 'test');
  PERFORM crm_private.wa_log(NULL, 'number_connected', jsonb_build_object('phone', n.display_phone, 'brand', v_brand, 'coexistence', coex),
    true, coalesce(p ->> 'by', 'staff'));
  RETURN to_jsonb(n) - 'token_name';
END $$;

-- Progress of one number (the list on Accounts). Only these fields can change here.
CREATE OR REPLACE FUNCTION public.svc_wa_number_update(p_pid text, p jsonb) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  UPDATE public.wa_number SET
    steps = steps || coalesce(p -> 'steps', '{}'),
    connect_state = coalesce(p ->> 'connect_state', connect_state),
    contacts_sync_at = CASE WHEN p ? 'contacts_sync_id' THEN now() ELSE contacts_sync_at END,
    contacts_sync_id = coalesce(p ->> 'contacts_sync_id', contacts_sync_id),
    history_sync_at = CASE WHEN p ? 'history_sync_id' THEN now() ELSE history_sync_at END,
    history_sync_id = coalesce(p ->> 'history_sync_id', history_sync_id),
    sync_tried_at = CASE WHEN p ? 'sync_tried' THEN now() ELSE sync_tried_at END,
    sync_error = CASE WHEN p ? 'sync_error' THEN nullif(left(p ->> 'sync_error', 500), '') ELSE sync_error END,
    display_phone = coalesce(p ->> 'display_phone', display_phone), verified_name = coalesce(p ->> 'verified_name', verified_name),
    quality_rating = coalesce(p ->> 'quality_rating', quality_rating), status = coalesce(p ->> 'status', status),
    messaging_limit = coalesce(p ->> 'messaging_limit', messaging_limit), last_checked_at = now()
  WHERE phone_number_id = p_pid
$$;

-- Coexistence numbers whose contacts or history were not requested yet. Meta allows each request once, within 24 hours
-- of connecting: wa-worker retries every few minutes until 23.5 hours have passed, then the number needs attention.
CREATE OR REPLACE FUNCTION public.svc_wa_sync_due() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE out jsonb;
BEGIN
  UPDATE public.wa_number SET connect_state = 'attention',
    sync_error = coalesce(sync_error, 'Meta allows the contacts and chat history copy only within 24 hours of connecting. Disconnect the number in the WhatsApp Business app (Settings > Account > Business Platform) and press Reconnect.')
   WHERE is_coexistence AND active AND connect_state = 'syncing' AND connected_at < now() - interval '23 hours 30 minutes'
     AND (contacts_sync_at IS NULL OR history_sync_at IS NULL);
  SELECT coalesce(jsonb_agg(jsonb_build_object('phone_number_id', n.phone_number_id,
           'contacts', n.contacts_sync_at IS NULL, 'history', n.history_sync_at IS NULL)), '[]')
    INTO out
    FROM public.wa_number n
   WHERE n.is_coexistence AND n.active AND n.connect_state = 'syncing' AND n.connected_at >= now() - interval '23 hours 30 minutes'
     AND (n.contacts_sync_at IS NULL OR n.history_sync_at IS NULL)
     AND (n.sync_tried_at IS NULL OR n.sync_tried_at < now() - interval '3 minutes');
  RETURN out;
END $$;

-- =====================================================================================================================
-- 4. What the phone app sends us (coexistence)
-- =====================================================================================================================
-- The chat for a person on a number's brand. p_human: a new chat starts with a person in charge (not the bot).
CREATE OR REPLACE FUNCTION crm_private.wa_conv_for(p_wid text, p_brand text, p_name text, p_human boolean, p_user_id text DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE c public.wa_contact; conv uuid;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('wa|' || p_wid));
  SELECT * INTO c FROM public.wa_contact WHERE wa_id = p_wid;
  IF NOT FOUND THEN
    INSERT INTO public.wa_contact (wa_id, name, profile_name, first_source, brand, user_id)
    VALUES (p_wid, left(nullif(p_name, ''), 120), left(nullif(p_name, ''), 120), 'phone_app', p_brand, nullif(p_user_id, ''))
    RETURNING * INTO c;
  ELSIF p_user_id IS NOT NULL AND c.user_id IS NULL THEN
    UPDATE public.wa_contact SET user_id = p_user_id WHERE id = c.id;
  END IF;
  INSERT INTO public.wa_conversation (contact_id, brand, source, status)
  VALUES (c.id, p_brand, coalesce(c.first_source, 'phone_app'), CASE WHEN p_human THEN 'human' ELSE 'bot' END)
  ON CONFLICT (contact_id, brand) DO NOTHING;
  SELECT id INTO conv FROM public.wa_conversation WHERE contact_id = c.id AND brand = p_brand;
  RETURN conv;
END $$;

CREATE OR REPLACE FUNCTION crm_private.wa_brand_of(p_pid text) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT coalesce((SELECT n.brands[1] FROM public.wa_number n WHERE n.phone_number_id = p_pid AND cardinality(n.brands) > 0), 'aviation')
$$;

-- A message the business typed on the phone app: shows in the Inbox as "Phone", and the bot leaves that chat alone.
CREATE OR REPLACE FUNCTION public.svc_wa_echo(p jsonb) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE it jsonb; wid text; conv uuid; n int := 0; ts timestamptz; v_brand text;
BEGIN
  FOR it IN SELECT * FROM jsonb_array_elements(coalesce(p -> 'items', '[]')) LOOP
    wid := regexp_replace(coalesce(it ->> 'to', ''), '\D', '', 'g');
    IF wid !~ '^[0-9]{8,15}$' OR coalesce(it ->> 'wamid', '') = '' THEN CONTINUE; END IF;      -- username-only chats: no phone to file under
    IF EXISTS (SELECT 1 FROM public.wa_message WHERE wamid = it ->> 'wamid') THEN CONTINUE; END IF;
    v_brand := crm_private.wa_brand_of(it ->> 'phone_number_id');
    conv := crm_private.wa_conv_for(wid, v_brand, NULL, true, it ->> 'user_id');
    ts := coalesce(to_timestamp(nullif(it ->> 'ts', '')::bigint), now());
    INSERT INTO public.wa_message (conversation_id, direction, wamid, kind, body, payload, status, sent_by, created_at)
    VALUES (conv, 'out', it ->> 'wamid', coalesce(it ->> 'kind', 'text'), left(nullif(it ->> 'text', ''), 4000),
            coalesce(it -> 'payload', '{}'), 'sent', 'phone', ts)
    ON CONFLICT (wamid) DO NOTHING;
    IF NOT FOUND THEN CONTINUE; END IF;
    UPDATE public.wa_conversation SET last_outbound_at = greatest(last_outbound_at, ts), last_message_at = greatest(last_message_at, ts),
      last_preview = left(coalesce(nullif(it ->> 'text', ''), '[' || coalesce(it ->> 'kind', 'message') || ']'), 140),
      status = 'human', taken_over_at = now(), next_followup_at = NULL, updated_at = now()
     WHERE id = conv;
    n := n + 1;
  END LOOP;
  RETURN n;
END $$;

-- Chat history from the phone (up to 180 days, in chunks). Imported chats are marked as handled by a person.
CREATE OR REPLACE FUNCTION public.svc_wa_history(p jsonb) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE th jsonb; m jsonb; wid text; conv uuid; n int := 0; ts timestamptz; v_brand text; biz text; mine boolean;
        last_ts timestamptz; last_txt text; any_in boolean;
BEGIN
  v_brand := crm_private.wa_brand_of(p ->> 'phone_number_id');
  biz := regexp_replace(coalesce(p ->> 'business_phone', ''), '\D', '', 'g');
  IF biz = '' THEN
    SELECT regexp_replace(coalesce(display_phone, ''), '\D', '', 'g') INTO biz FROM public.wa_number WHERE phone_number_id = p ->> 'phone_number_id';
  END IF;
  FOR th IN SELECT * FROM jsonb_array_elements(coalesce(p -> 'threads', '[]')) LOOP
    wid := regexp_replace(coalesce(th ->> 'wa_id', ''), '\D', '', 'g');
    IF wid !~ '^[0-9]{8,15}$' THEN CONTINUE; END IF;
    conv := crm_private.wa_conv_for(wid, v_brand, NULL, true, th ->> 'user_id');
    last_ts := NULL; any_in := false;
    FOR m IN SELECT * FROM jsonb_array_elements(coalesce(th -> 'messages', '[]')) LOOP
      IF coalesce(m ->> 'wamid', '') = '' THEN CONTINUE; END IF;
      mine := regexp_replace(coalesce(m ->> 'from', ''), '\D', '', 'g') = biz AND biz <> '';
      ts := coalesce(to_timestamp(nullif(m ->> 'ts', '')::bigint), now());
      INSERT INTO public.wa_message (conversation_id, direction, wamid, kind, body, payload, status, sent_by, created_at)
      VALUES (conv, CASE WHEN mine THEN 'out' ELSE 'in' END, m ->> 'wamid', coalesce(m ->> 'kind', 'text'),
              left(nullif(m ->> 'text', ''), 4000), jsonb_build_object('imported', true, 'type', m ->> 'kind'),
              CASE WHEN mine THEN CASE WHEN m ->> 'status' IN ('delivered', 'read', 'sent') THEN m ->> 'status' ELSE 'sent' END ELSE 'received' END,
              CASE WHEN mine THEN 'phone' END, ts)
      ON CONFLICT (wamid) DO NOTHING;
      IF FOUND THEN
        n := n + 1;
        IF NOT mine THEN any_in := true; END IF;
        IF last_ts IS NULL OR ts > last_ts THEN last_ts := ts; last_txt := coalesce(nullif(m ->> 'text', ''), '[' || coalesce(m ->> 'kind', 'message') || ']'); END IF;
      END IF;
    END LOOP;
    IF last_ts IS NOT NULL THEN
      UPDATE public.wa_conversation SET
        last_message_at = greatest(coalesce(last_message_at, last_ts), last_ts),
        last_preview = CASE WHEN last_message_at IS NULL OR last_ts >= last_message_at THEN left(last_txt, 140) ELSE last_preview END,
        updated_at = now()
       WHERE id = conv;
      IF any_in THEN      -- they wrote to the business before: that is an opt-in for replies
        UPDATE public.wa_contact SET opted_in = true, opt_in_source = coalesce(opt_in_source, 'phone_app_history'), opt_in_at = coalesce(opt_in_at, now())
         WHERE id = (SELECT contact_id FROM public.wa_conversation WHERE id = conv) AND NOT opted_in;
      END IF;
    END IF;
  END LOOP;
  UPDATE public.wa_number SET messages_imported = messages_imported + n,
    history_progress = greatest(coalesce(history_progress, 0), coalesce((p ->> 'progress')::int, 0)),
    history_done_at = CASE WHEN coalesce((p ->> 'progress')::int, 0) >= 100 THEN coalesce(history_done_at, now()) ELSE history_done_at END,
    connect_state = CASE WHEN coalesce((p ->> 'progress')::int, 0) >= 100 AND connect_state = 'syncing' AND contacts_sync_at IS NOT NULL
                         THEN 'connected' ELSE connect_state END,
    sync_error = CASE WHEN p ? 'error' THEN left(p ->> 'error', 500) ELSE sync_error END,
    steps = steps || CASE WHEN coalesce((p ->> 'progress')::int, 0) >= 100 THEN jsonb_build_object('history', now()) ELSE '{}' END
   WHERE phone_number_id = p ->> 'phone_number_id';
  -- The business said no to sharing history on the phone: that's fine, nothing more to wait for.
  IF p ? 'error' THEN
    UPDATE public.wa_number SET connect_state = 'connected', steps = steps || jsonb_build_object('history_declined', now())
     WHERE phone_number_id = p ->> 'phone_number_id' AND connect_state = 'syncing';
  END IF;
  RETURN n;
END $$;

-- The phone's saved contacts: names for the Inbox, and a saved contact who writes in is answered by a person, not the bot.
CREATE OR REPLACE FUNCTION public.svc_wa_contacts_sync(p jsonb) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE it jsonb; wid text; n int := 0; v_brand text;
BEGIN
  v_brand := crm_private.wa_brand_of(p ->> 'phone_number_id');
  FOR it IN SELECT * FROM jsonb_array_elements(coalesce(p -> 'items', '[]')) LOOP
    wid := regexp_replace(coalesce(it ->> 'phone', ''), '\D', '', 'g');
    IF wid !~ '^[0-9]{8,15}$' THEN CONTINUE; END IF;
    IF coalesce(it ->> 'action', 'add') = 'remove' THEN
      UPDATE public.wa_contact SET phone_book = false, updated_at = now() WHERE wa_id = wid;
    ELSE
      INSERT INTO public.wa_contact (wa_id, name, phone_book, phone_book_name, first_source, brand, user_id)
      VALUES (wid, left(nullif(it ->> 'name', ''), 120), true, left(nullif(it ->> 'name', ''), 120), 'phone_app', v_brand, nullif(it ->> 'user_id', ''))
      ON CONFLICT (wa_id) DO UPDATE SET phone_book = true,
        phone_book_name = coalesce(EXCLUDED.phone_book_name, public.wa_contact.phone_book_name),
        name = coalesce(public.wa_contact.name, EXCLUDED.name), user_id = coalesce(public.wa_contact.user_id, EXCLUDED.user_id),
        updated_at = now();
    END IF;
    n := n + 1;
  END LOOP;
  UPDATE public.wa_number SET contacts_imported = contacts_imported + n, steps = steps || jsonb_build_object('contacts', now())
   WHERE phone_number_id = p ->> 'phone_number_id';
  RETURN n;
END $$;

-- account_update from Meta. PARTNER_REMOVED: the business disconnected the CRM in the app (or Meta did).
CREATE OR REPLACE FUNCTION public.svc_wa_account_event(p jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF p ->> 'event' = 'PARTNER_REMOVED' THEN
    UPDATE public.wa_number SET active = false, connect_state = 'disconnected', disconnected_at = now(),
      disconnect_reason = left(concat_ws(' / ', p ->> 'reason', p ->> 'initiated_by'), 200)
     WHERE waba_id = p ->> 'waba_id';
    IF FOUND THEN
      PERFORM crm_private.wa_log(NULL, 'number_disconnected', jsonb_build_object('waba_id', p ->> 'waba_id', 'reason', p ->> 'reason'), true);
    END IF;
  END IF;
END $$;

-- =====================================================================================================================
-- 5. Replaced from 150: inbound uses the number's brand, and phone-book contacts start with a person
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION public.svc_wa_inbound(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  wid text := regexp_replace(coalesce(p ->> 'from', ''), '\D', '', 'g'); c public.wa_contact; conv uuid; v_brand text;
  isnew boolean := false; s public.wa_settings; lid uuid; prev public.wa_conversation; nb text[];
BEGIN
  IF wid !~ '^[0-9]{8,15}$' OR coalesce(p ->> 'wamid', '') = '' THEN RETURN jsonb_build_object('skip', 'bad message'); END IF;
  IF EXISTS (SELECT 1 FROM public.wa_message WHERE wamid = p ->> 'wamid') THEN RETURN jsonb_build_object('duplicate', true); END IF;
  PERFORM pg_advisory_xact_lock(hashtext('wa|' || wid));
  SELECT * INTO s FROM public.wa_settings WHERE id;
  SELECT * INTO c FROM public.wa_contact WHERE wa_id = wid;
  IF NOT FOUND THEN
    isnew := true;
    INSERT INTO public.wa_contact (wa_id, name, profile_name, first_source, opted_in, opt_in_source, opt_in_at, user_id)
    VALUES (wid, left(nullif(p ->> 'profile_name', ''), 120), left(nullif(p ->> 'profile_name', ''), 120),
            CASE WHEN p ? 'referral' THEN 'ctwa' ELSE 'whatsapp_inbound' END, true, 'messaged_us', now(), nullif(p ->> 'user_id', ''))
    RETURNING * INTO c;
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
      name = coalesce(name, nullif(p ->> 'profile_name', '')), not_on_whatsapp = false,
      opted_in = true, opt_in_source = coalesce(opt_in_source, 'messaged_us'), opt_in_at = coalesce(opt_in_at, now()),
      user_id = coalesce(user_id, nullif(p ->> 'user_id', '')), updated_at = now()
    WHERE id = c.id RETURNING * INTO c;
  END IF;
  -- A number that serves one brand files the chat under that brand; otherwise: the chat we wrote in last.
  SELECT n.brands INTO nb FROM public.wa_number n WHERE n.phone_number_id = nullif(p ->> 'phone_number_id', '');
  IF cardinality(nb) = 1 THEN
    v_brand := nb[1];
  ELSE
    SELECT * INTO prev FROM public.wa_conversation WHERE contact_id = c.id
     ORDER BY greatest(last_outbound_at, last_inbound_at, created_at) DESC NULLS LAST LIMIT 1;
    v_brand := coalesce(prev.brand, c.brand, 'aviation');
  END IF;
  INSERT INTO public.wa_conversation (contact_id, brand, source, status)
  VALUES (c.id, v_brand, c.first_source, CASE WHEN c.phone_book THEN 'human' ELSE 'bot' END)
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
    next_followup_at = NULL,
    status = CASE WHEN status = 'closed' THEN 'bot' ELSE status END, updated_at = now()
  WHERE id = conv;
  UPDATE public.wa_settings SET last_inbound_at = now() WHERE id;
  IF isnew AND p ? 'referral' THEN
    PERFORM crm_private.wa_log(conv, 'ctwa_in', jsonb_build_object('referral', p -> 'referral'));
  END IF;
  RETURN crm_private.wa_ctx(conv) || jsonb_build_object('conversation_id', conv, 'is_new', isnew,
    'bot_on', NOT s.pause_all AND (wid = ANY (ARRAY(SELECT crm_private.wa_wa_id(t) FROM unnest(s.test_numbers) t))
                                   OR (s.enabled AND NOT s.test_mode)));
END $$;

-- Template states from Meta. With p_brand: only that brand's templates (each brand's number has its own account).
DROP FUNCTION IF EXISTS public.svc_wa_templates_meta(jsonb);
CREATE OR REPLACE FUNCTION public.svc_wa_templates_meta(p_items jsonb, p_brand text DEFAULT NULL) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE it jsonb; n int := 0;
BEGIN
  FOR it IN SELECT * FROM jsonb_array_elements(coalesce(p_items, '[]')) LOOP
    UPDATE public.wa_template SET meta_status = lower(coalesce(it ->> 'status', meta_status)), meta_id = coalesce(it ->> 'id', meta_id),
      category = CASE WHEN upper(it ->> 'category') IN ('UTILITY', 'MARKETING') THEN upper(it ->> 'category') ELSE category END,
      rejection_reason = nullif(nullif(it ->> 'rejected_reason', ''), 'NONE'), synced_at = now(),
      waba_id = coalesce(nullif(it ->> 'waba_id', ''), waba_id)
    WHERE name = it ->> 'name' AND language = coalesce(it ->> 'language', language) AND (p_brand IS NULL OR brand = p_brand);
    IF FOUND THEN n := n + 1; END IF;
  END LOOP;
  RETURN n;
END $$;

-- =====================================================================================================================
-- 6. CRM functions (Accounts page)
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION public.api_wa_accounts() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.wa_require(true);
  RETURN jsonb_build_object(
    'me', crm_private.current_employee_id(),
    'config_id', (SELECT es_config_id FROM public.wa_settings WHERE id),
    'app_id', (SELECT x.app_id FROM public.wa_number x WHERE x.app_id IS NOT NULL ORDER BY x.is_default DESC LIMIT 1),
    'app_secret_set', crm_private.wa_secret('app_secret') IS NOT NULL,
    'accounts', coalesce((SELECT jsonb_agg(to_jsonb(n) - 'token_name' - 'app_id'
                                  || jsonb_build_object('templates', (SELECT jsonb_build_object(
                                        'approved', count(*) FILTER (WHERE t.meta_status = 'approved'),
                                        'waiting', count(*) FILTER (WHERE t.meta_status IN ('pending', 'in_appeal')),
                                        'rejected', count(*) FILTER (WHERE t.meta_status = 'rejected'),
                                        'draft', count(*) FILTER (WHERE t.meta_status = 'draft'))
                                      FROM public.wa_template t WHERE t.brand = ANY (n.brands)))
                                  ORDER BY n.active DESC, n.is_default DESC, n.connected_at DESC NULLS LAST, n.created_at)
                           FROM public.wa_number n), '[]'));
END $$;

CREATE OR REPLACE FUNCTION public.api_wa_accounts_config_save(p_config_id text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v text := regexp_replace(coalesce(p_config_id, ''), '\D', '', 'g');
BEGIN
  PERFORM crm_private.wa_require(true);
  IF length(v) NOT BETWEEN 8 AND 30 THEN RAISE EXCEPTION 'The Configuration ID is a long number (Meta app > Facebook Login for Business > Configurations)' USING ERRCODE = 'PT422'; END IF;
  UPDATE public.wa_settings SET es_config_id = v, updated_at = now(), updated_by = crm_private.current_employee_id() WHERE id;
END $$;

-- Stop using a number in the CRM (its chats stay). Meta's side is undone in the phone app or WhatsApp Manager.
CREATE OR REPLACE FUNCTION public.api_wa_account_remove(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.wa_require(true);
  UPDATE public.wa_number SET active = false, is_default = false, brands = '{}', connect_state = 'disconnected',
    disconnected_at = now(), disconnect_reason = 'Removed in the CRM'
   WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Number not found' USING ERRCODE = 'PT404'; END IF;
  -- the newest other active number becomes the default
  UPDATE public.wa_number SET is_default = true
   WHERE id = (SELECT id FROM public.wa_number WHERE active ORDER BY connected_at DESC NULLS LAST, created_at DESC LIMIT 1)
     AND NOT EXISTS (SELECT 1 FROM public.wa_number WHERE active AND is_default);
  PERFORM crm_private.wa_log(NULL, 'number_removed', jsonb_build_object('id', p_id), false, coalesce(crm_private.current_employee_id()::text, 'staff'));
END $$;

-- =====================================================================================================================
-- 7. Rights
-- =====================================================================================================================
REVOKE ALL ON FUNCTION crm_private.wa_number_for(text, text), crm_private.wa_conv_for(text, text, text, boolean, text),
  crm_private.wa_brand_of(text) FROM PUBLIC;
DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['svc_wa_secrets(text, text)', 'svc_wa_connect_save(jsonb)', 'svc_wa_number_update(text, jsonb)',
    'svc_wa_sync_due()', 'svc_wa_echo(jsonb)', 'svc_wa_history(jsonb)', 'svc_wa_contacts_sync(jsonb)', 'svc_wa_account_event(jsonb)',
    'svc_wa_inbound(jsonb)', 'svc_wa_templates_meta(jsonb, text)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO service_role', f);
  END LOOP;
  FOREACH f IN ARRAY ARRAY['api_wa_accounts()', 'api_wa_accounts_config_save(text)', 'api_wa_account_remove(uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated, service_role', f);
  END LOOP;
END $$;
