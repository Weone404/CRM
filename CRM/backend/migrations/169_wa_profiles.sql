-- 169: WhatsApp profiles. WhatsApp opens on profile cards (We One Aviation, Book My Charter, + Add); each profile has
-- its own number, templates, flow, AI knowledge, spend and payment status. Any number of profiles (Flying Star, Legal
-- Group, ...). The profile key is the old "brand" value, so every chat, template and rule keeps working unchanged.
--   Add profile: a starter flow (welcome -> ask a question / call me), 4 utility templates (welcome + 3 follow-ups,
--   drafts until submitted from the profile), button routes. Connect WhatsApp from the profile does the rest.
--   Payment (Meta): Tech Providers have no credit line, so each business adds its own card in Meta. The CRM links to it
--   and shows the state: ok (a paid template was delivered), needed (Meta error 131042), added (you confirmed).
-- Run after 150 and 166-168. Re-runnable. Undo: 169_wa_profiles_down.sql.

CREATE TABLE IF NOT EXISTS public.wa_profile (
  key text PRIMARY KEY CHECK (key ~ '^[a-z][a-z0-9_]{1,30}$'),
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 60),
  color text NOT NULL DEFAULT '#25D366' CHECK (color ~ '^#[0-9A-Fa-f]{6}$'),
  contact_phone text,                                     -- shown as {{counsellor_phone}} in this profile's replies
  sort int NOT NULL DEFAULT 100,
  payment_confirmed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(), created_by uuid);
ALTER TABLE public.wa_profile ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.wa_profile FROM anon, authenticated;
GRANT ALL ON public.wa_profile TO service_role;
INSERT INTO public.wa_profile (key, name, color, sort) VALUES
  ('aviation', 'We One Aviation', '#1FA855', 10), ('charter', 'Book My Charter', '#8E3BB8', 20)
ON CONFLICT (key) DO NOTHING;

-- The two fixed brands become profiles: drop the old "aviation or charter" checks, point at wa_profile instead.
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT c.conname, c.conrelid::regclass AS tbl FROM pg_constraint c
            WHERE c.contype = 'c' AND c.conrelid IN ('public.wa_conversation'::regclass, 'public.wa_flow_step'::regclass,
                  'public.wa_reply_rule'::regclass, 'public.wa_knowledge'::regclass)
              AND pg_get_constraintdef(c.oid) ILIKE '%brand%charter%' LOOP
    EXECUTE format('ALTER TABLE %s DROP CONSTRAINT %I', r.tbl, r.conname);
  END LOOP;
END $$;
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['wa_conversation', 'wa_flow_step', 'wa_reply_rule', 'wa_knowledge', 'wa_template'] LOOP
    BEGIN
      EXECUTE format('ALTER TABLE public.%I ADD CONSTRAINT %I FOREIGN KEY (brand) REFERENCES public.wa_profile(key) ON UPDATE CASCADE', t, t || '_profile_fk');
    EXCEPTION WHEN duplicate_object THEN NULL;
    END;
  END LOOP;
END $$;

-- A template's profile follows what it is used for: "<key>" or "<key>_followup_N"; JustDial and plain follow-ups = We One Aviation.
CREATE OR REPLACE FUNCTION crm_private.wa_template_brand() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k text;
BEGIN
  SELECT p.key INTO k FROM public.wa_profile p
   WHERE NEW.purpose = p.key OR NEW.purpose ~ ('^' || p.key || '_followup_[0-9]$') ORDER BY length(p.key) DESC LIMIT 1;
  NEW.brand := coalesce(k, CASE WHEN TG_OP = 'UPDATE' THEN OLD.brand END, NEW.brand, 'aviation');
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS wa_template_brand ON public.wa_template;
CREATE TRIGGER wa_template_brand BEFORE INSERT OR UPDATE OF purpose ON public.wa_template FOR EACH ROW EXECUTE FUNCTION crm_private.wa_template_brand();

-- =====================================================================================================================
-- Profiles screen
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION public.api_wa_profiles() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.wa_settings;
BEGIN
  PERFORM crm_private.wa_require(false);
  SELECT * INTO s FROM public.wa_settings WHERE id;
  RETURN jsonb_build_object(
    'can_manage', crm_private.wa_can_manage(), 'live', s.enabled, 'test_mode', s.test_mode, 'paused', s.pause_all,
    'config_id', s.es_config_id,
    'profiles', coalesce((SELECT jsonb_agg(x ORDER BY x.sort, x.name) FROM (
      SELECT p.key, p.name, p.color, p.contact_phone, p.sort,
        (SELECT jsonb_build_object('id', n.id, 'display_phone', n.display_phone, 'verified_name', n.verified_name, 'state', n.connect_state,
                  'quality', n.quality_rating, 'coexistence', n.is_coexistence, 'history_progress', n.history_progress,
                  'waba_id', n.waba_id, 'business_id', n.business_id, 'shared', cardinality(n.brands) > 1)
           FROM public.wa_number n WHERE n.active AND p.key = ANY (n.brands) ORDER BY n.is_default DESC, n.connected_at DESC NULLS LAST LIMIT 1) AS number,
        (SELECT jsonb_build_object('approved', count(*) FILTER (WHERE t.meta_status = 'approved'),
                  'waiting', count(*) FILTER (WHERE t.meta_status IN ('pending', 'in_appeal')),
                  'rejected', count(*) FILTER (WHERE t.meta_status = 'rejected'), 'draft', count(*) FILTER (WHERE t.meta_status = 'draft'),
                  'welcome', (SELECT w.meta_status FROM public.wa_template w WHERE w.name = s.templates ->> p.key AND w.language = 'en'))
           FROM public.wa_template t WHERE t.brand = p.key) AS templates,
        crm_private.wa_payment_state(p.key) AS payment,
        (SELECT count(*) FROM public.wa_conversation v WHERE v.brand = p.key) AS chats,
        (SELECT count(*) FROM public.wa_conversation v WHERE v.brand = p.key AND v.status = 'human') AS needs_human,
        (SELECT count(*) FROM public.wa_conversation v WHERE v.brand = p.key AND v.unread > 0) AS unread
      FROM public.wa_profile p) x), '[]'));
END $$;

-- Payment: ok when a paid template reached someone in the last 30 days; needed when Meta refused one for payment (131042).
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

CREATE OR REPLACE FUNCTION public.api_wa_payment_confirm(p_key text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.wa_require(true);
  UPDATE public.wa_profile SET payment_confirmed_at = now() WHERE key = p_key;
  IF NOT FOUND THEN RAISE EXCEPTION 'Profile not found' USING ERRCODE = 'PT404'; END IF;
END $$;

-- New profile: name in, everything else set up (flow, templates as drafts, button routes).
CREATE OR REPLACE FUNCTION public.api_wa_profile_add(p_name text, p_color text DEFAULT NULL) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE nm text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g'); base text; k text; i int := 1;
BEGIN
  PERFORM crm_private.wa_require(true);
  IF length(nm) NOT BETWEEN 2 AND 60 THEN RAISE EXCEPTION 'Type the business name (2 to 60 characters)' USING ERRCODE = 'PT422'; END IF;
  IF EXISTS (SELECT 1 FROM public.wa_profile WHERE lower(name) = lower(nm)) THEN RAISE EXCEPTION 'A profile with this name already exists' USING ERRCODE = 'PT409'; END IF;
  base := left(trim(both '_' FROM regexp_replace(lower(nm), '[^a-z0-9]+', '_', 'g')), 24);
  IF base !~ '^[a-z]' THEN base := 'p_' || base; END IF;
  IF length(base) < 2 THEN base := 'profile'; END IF;
  k := base;
  WHILE EXISTS (SELECT 1 FROM public.wa_profile WHERE key = k) LOOP i := i + 1; k := base || '_' || i; END LOOP;
  INSERT INTO public.wa_profile (key, name, color, sort, created_by)
  VALUES (k, nm, CASE WHEN coalesce(p_color, '') ~ '^#[0-9A-Fa-f]{6}$' THEN p_color ELSE '#25D366' END,
          (SELECT coalesce(max(sort), 0) + 10 FROM public.wa_profile), crm_private.current_employee_id());

  INSERT INTO public.wa_flow_step (brand, key, title, kind, body, buttons, capture, next_key, auto_next, handoff, is_start, sort) VALUES
    (k, 'welcome', 'Welcome', 'buttons', 'Hi {{name}}, welcome to {{brand}}! How can we help you today?',
     '[{"id": "ask", "title": "Ask a question", "goto": "ask"}, {"id": "call", "title": "Call me", "action": "handoff"}]', NULL, NULL, NULL, false, true, 10),
    (k, 'ask', 'Their question', 'text', 'Sure, please type your question here and we will help you right away.', '[]', NULL, NULL, NULL, false, false, 20);

  INSERT INTO public.wa_template (name, language, category, purpose, brand, body, footer, buttons) VALUES
    (k || '_welcome', 'en', 'UTILITY', k, k,
     'Hi {{1}}, thank you for contacting ' || nm || '. Your enquiry is with us, and we are here to help. How would you like to continue?', nm, '["Chat here", "Call me"]'),
    (k || '_followup_a', 'en', 'UTILITY', k || '_followup_1', k,
     'Hi {{1}}, your enquiry (Ref {{2}}) is still open with us. Whenever you are ready, just reply here and we will pick up right where you left off.', nm, '["Continue here", "Call me"]'),
    (k || '_followup_b', 'en', 'UTILITY', k || '_followup_2', k,
     'Hi {{1}}, just checking in on your enquiry (Ref {{2}}). If you have any questions, even small ones, our team is happy to help at your pace.', nm, '["I have a question", "Call me"]'),
    (k || '_followup_c', 'en', 'UTILITY', k || '_followup_3', k,
     'Hi {{1}}, your enquiry (Ref {{2}}) stays open with ' || nm || '. No rush. Reply here anytime and we will be glad to assist.', nm, '["Continue here", "Call me"]')
  ON CONFLICT (name, language) DO NOTHING;
  UPDATE public.wa_settings SET templates = templates || jsonb_build_object(k, k || '_welcome', k || '_followup_1', k || '_followup_a',
    k || '_followup_2', k || '_followup_b', k || '_followup_3', k || '_followup_c'), updated_at = now() WHERE id;

  INSERT INTO public.wa_reply_rule (brand, step_key, match_type, patterns, priority, action, goto_key, reply_text, seed_key) VALUES
    (k, NULL, 'button', '{"chat here","continue here"}', 35, 'goto', 'welcome', NULL, k || '_continue'),
    (k, NULL, 'button', '{"i have a question"}', 35, 'goto', 'ask', NULL, k || '_question')
  ON CONFLICT (seed_key) DO NOTHING;
  PERFORM crm_private.wa_log(NULL, 'profile_added', jsonb_build_object('key', k, 'name', nm), false, coalesce(crm_private.current_employee_id()::text, 'staff'));
  RETURN k;
END $$;

CREATE OR REPLACE FUNCTION public.api_wa_profile_save(p_key text, p jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.wa_require(true);
  UPDATE public.wa_profile SET
    name = CASE WHEN length(btrim(coalesce(p ->> 'name', ''))) BETWEEN 2 AND 60 THEN btrim(p ->> 'name') ELSE name END,
    color = CASE WHEN coalesce(p ->> 'color', '') ~ '^#[0-9A-Fa-f]{6}$' THEN p ->> 'color' ELSE color END,
    contact_phone = CASE WHEN p ? 'contact_phone' THEN nullif(regexp_replace(p ->> 'contact_phone', '[^0-9+ ]', '', 'g'), '') ELSE contact_phone END
  WHERE key = p_key;
  IF NOT FOUND THEN RAISE EXCEPTION 'Profile not found' USING ERRCODE = 'PT404'; END IF;
END $$;

CREATE OR REPLACE FUNCTION public.svc_wa_profile_keys() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT coalesce(jsonb_agg(key ORDER BY sort), '[]') FROM public.wa_profile
$$;

-- =====================================================================================================================
-- Replaced functions: any profile instead of the two fixed brands
-- =====================================================================================================================
DROP FUNCTION IF EXISTS public.api_wa_spend();
DROP FUNCTION IF EXISTS public.api_wa_contacts(text, text, int);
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
  IF NOT EXISTS (SELECT 1 FROM public.wa_profile WHERE key = v_brand) THEN RAISE EXCEPTION 'Unknown profile' USING ERRCODE = 'PT400'; END IF;
  IF length(tok) < 20 OR tok ~ '\s' THEN RAISE EXCEPTION 'Meta did not return a usable token' USING ERRCODE = 'PT422'; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('wa_connect'));
  SELECT id INTO sid FROM vault.secrets WHERE name = 'wa_token_' || pid;
  IF sid IS NULL THEN PERFORM vault.create_secret(tok, 'wa_token_' || pid, 'WhatsApp business token for number ' || pid);
  ELSE PERFORM vault.update_secret(sid, tok); END IF;
  SELECT n0.waba_id INTO old_waba FROM public.wa_number n0 WHERE n0.active AND v_brand = ANY (n0.brands) ORDER BY n0.is_default DESC LIMIT 1;

  INSERT INTO public.wa_number (label, brands, phone_number_id, waba_id, app_id, business_id, display_phone, verified_name,
    quality_rating, status, is_default, is_coexistence, token_name, active, connect_state, connected_at, connected_by,
    disconnected_at, disconnect_reason, steps)
  VALUES (coalesce(nullif(btrim(p ->> 'label'), ''), (SELECT name FROM public.wa_profile WHERE key = v_brand)),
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

CREATE OR REPLACE FUNCTION public.svc_wa_nudges_due() RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.wa_settings; v record; n int := 0;
BEGIN
  SELECT * INTO s FROM public.wa_settings WHERE id;
  IF NOT s.enabled OR s.pause_all OR NOT s.nudge_enabled THEN RETURN 0; END IF;
  FOR v IN
    SELECT w.id, w.last_inbound_at, c.name, c.profile_name
      FROM public.wa_conversation w JOIN public.wa_contact c ON c.id = w.contact_id
     WHERE w.status = 'bot'
       AND w.last_inbound_at <= now() - make_interval(hours => s.nudge_after_hours)
       AND w.last_inbound_at > now() - interval '23 hours'                 -- still inside the free window
       AND w.last_outbound_at > w.last_inbound_at                          -- we answered; they went quiet
       AND w.nudged_for IS DISTINCT FROM w.last_inbound_at                 -- one nudge per window
       AND NOT c.opted_out AND NOT c.not_on_whatsapp
     ORDER BY w.last_inbound_at LIMIT 100
     FOR UPDATE OF w SKIP LOCKED
  LOOP
    UPDATE public.wa_conversation SET nudged_for = v.last_inbound_at WHERE id = v.id;
    INSERT INTO public.wa_queue (kind, conversation_id, idempotency_key, item, created_by)
    VALUES ('reply', v.id, 'nudge:' || v.id || ':' || v.last_inbound_at::text,
            jsonb_build_object('type', 'text', 'body', replace(s.nudge_text, '{{name}}', crm_private.wa_first_name(coalesce(v.name, v.profile_name)))),
            'bot')
    ON CONFLICT (idempotency_key) DO NOTHING;
    PERFORM crm_private.wa_log(v.id, 'nudge_sent', '{}');
    n := n + 1;
  END LOOP;
  RETURN n;
END $$;

CREATE OR REPLACE FUNCTION public.svc_wa_followups_due() RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.wa_settings; v record; n int := 0; purpose text;
BEGIN
  SELECT * INTO s FROM public.wa_settings WHERE id;
  IF NOT s.enabled OR s.pause_all THEN RETURN 0; END IF;
  FOR v IN
    SELECT w.* FROM public.wa_conversation w JOIN public.wa_contact c ON c.id = w.contact_id
     WHERE w.next_followup_at <= now() AND w.status = 'bot' AND w.welcomed_at IS NOT NULL
       AND (w.last_inbound_at IS NULL OR w.last_inbound_at < w.welcomed_at)
       AND w.followups_sent < s.max_followups AND NOT c.opted_out AND NOT c.not_on_whatsapp
     ORDER BY w.next_followup_at LIMIT 200
     FOR UPDATE OF w SKIP LOCKED
  LOOP
    purpose := CASE WHEN v.brand = 'aviation' THEN '' ELSE v.brand || '_' END || 'followup_' || (v.followups_sent + 1);
    UPDATE public.wa_conversation SET next_followup_at = NULL WHERE id = v.id;
    CONTINUE WHEN nullif(s.templates ->> purpose, '') IS NULL;       -- no follow-up template for this brand
    INSERT INTO public.wa_queue (kind, conversation_id, idempotency_key, item, created_by)
    VALUES ('followup', v.id, 'followup:' || v.id || ':' || coalesce(v.welcomed_at::text, '') || ':' || (v.followups_sent + 1),
            jsonb_build_object('type', 'template', 'purpose', purpose), 'bot')
    ON CONFLICT (idempotency_key) DO NOTHING;
    n := n + 1;
  END LOOP;
  RETURN n;
END $$;

CREATE OR REPLACE FUNCTION crm_private.wa_ctx(p_conv uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object(
    'conversation', to_jsonb(v) || jsonb_build_object('window_open', v.last_inbound_at > now() - interval '24 hours'),
    'contact', to_jsonb(c),
    'steps', coalesce((SELECT jsonb_agg(to_jsonb(s) ORDER BY s.sort, s.key) FROM public.wa_flow_step s WHERE s.brand = v.brand), '[]'),
    'rules', coalesce((SELECT jsonb_agg(to_jsonb(r) ORDER BY r.priority DESC, r.created_at) FROM public.wa_reply_rule r
                        WHERE r.active AND (r.brand IS NULL OR r.brand = v.brand)), '[]'),
    'vars', jsonb_build_object('name', crm_private.wa_first_name(coalesce(c.name, c.profile_name)),
                               'counsellor_phone', coalesce(nullif(p.contact_phone, ''), st.counsellor_phone),
                               'brand', coalesce(p.name, 'We One Aviation')),
    'brochure', jsonb_build_object('url', st.brochure_url, 'name', st.brochure_name))
  FROM public.wa_conversation v JOIN public.wa_contact c ON c.id = v.contact_id CROSS JOIN public.wa_settings st
  LEFT JOIN public.wa_profile p ON p.key = v.brand
  WHERE v.id = p_conv AND st.id
$$;

CREATE OR REPLACE FUNCTION public.api_wa_flow(p_brand text DEFAULT 'aviation') RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.wa_settings;
BEGIN
  PERFORM crm_private.wa_require();
  SELECT * INTO s FROM public.wa_settings WHERE id;
  RETURN jsonb_build_object(
    'steps', coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.sort, x.key) FROM public.wa_flow_step x WHERE x.brand = p_brand), '[]'),
    'rules', coalesce((SELECT jsonb_agg(to_jsonb(r) ORDER BY r.step_key NULLS LAST, r.priority DESC, r.created_at) FROM public.wa_reply_rule r
                        WHERE r.brand IS NULL OR r.brand = p_brand), '[]'),
    'vars', jsonb_build_object('name', 'Rahul',
                               'counsellor_phone', coalesce((SELECT nullif(contact_phone, '') FROM public.wa_profile WHERE key = p_brand), s.counsellor_phone),
                               'brand', coalesce((SELECT name FROM public.wa_profile WHERE key = p_brand), 'We One Aviation')),
    'brochure', jsonb_build_object('url', s.brochure_url, 'name', s.brochure_name),
    'can_manage', crm_private.wa_can_manage());
END $$;

CREATE OR REPLACE FUNCTION public.api_wa_contacts(p_search text DEFAULT NULL, p_filter text DEFAULT 'all', p_limit int DEFAULT 100, p_brand text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE q text := nullif(btrim(coalesce(p_search, '')), ''); digits text;
BEGIN
  PERFORM crm_private.wa_require();
  digits := nullif(regexp_replace(coalesce(q, ''), '\D', '', 'g'), '');
  RETURN coalesce((SELECT jsonb_agg(r) FROM (
    SELECT c.id, coalesce(c.name, c.profile_name) AS name, c.wa_id, c.phone10, c.first_source, c.brand, c.opted_in, c.opt_in_source, c.opt_in_at,
           c.opted_out, c.opted_out_at, c.opt_out_reason, c.not_on_whatsapp, c.lead_id, c.ads_lead_id, c.created_at,
           (SELECT v.id FROM public.wa_conversation v WHERE v.contact_id = c.id ORDER BY v.last_message_at DESC NULLS LAST LIMIT 1) AS conversation_id
      FROM public.wa_contact c
     WHERE CASE coalesce(p_filter, 'all') WHEN 'opted_out' THEN c.opted_out WHEN 'unreachable' THEN c.not_on_whatsapp
             WHEN 'opted_in' THEN c.opted_in AND NOT c.opted_out ELSE true END
       AND (p_brand IS NULL OR EXISTS (SELECT 1 FROM public.wa_conversation v WHERE v.contact_id = c.id AND v.brand = p_brand)
            OR (c.brand = p_brand AND NOT EXISTS (SELECT 1 FROM public.wa_conversation v WHERE v.contact_id = c.id)))
       AND (q IS NULL OR c.name ILIKE '%' || q || '%' OR c.profile_name ILIKE '%' || q || '%'
            OR (digits IS NOT NULL AND length(digits) >= 4 AND c.wa_id LIKE '%' || digits || '%'))
     ORDER BY c.created_at DESC LIMIT greatest(1, least(coalesce(p_limit, 100), 500))) r), '[]');
END $$;

CREATE OR REPLACE FUNCTION public.api_wa_spend(p_brand text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.wa_settings; m0 timestamptz := date_trunc('month', now() AT TIME ZONE 'Asia/Kolkata') AT TIME ZONE 'Asia/Kolkata';
  util int; mkt int; svc int; free_tpl int; quota int; paid_svc int; before numeric; gst numeric;
BEGIN
  PERFORM crm_private.wa_require(false);
  SELECT * INTO s FROM public.wa_settings WHERE id;
  WITH d AS (
    SELECT m.template_name IS NOT NULL AS tpl, lower(coalesce(m.category, t.category, 'service')) AS cat, m.billable, m.price_type
      FROM public.wa_message m LEFT JOIN public.wa_template t ON t.name = m.template_name AND t.language = 'en'
     WHERE m.direction = 'out' AND m.status IN ('delivered', 'read') AND m.created_at >= m0
       AND (p_brand IS NULL OR m.conversation_id IN (SELECT id FROM public.wa_conversation WHERE brand = p_brand))
       AND coalesce(m.sent_by, '') <> 'phone' AND NOT coalesce((m.payload ->> 'imported')::boolean, false))
  SELECT count(*) FILTER (WHERE tpl AND cat = 'utility' AND billable IS NOT false),
         count(*) FILTER (WHERE tpl AND cat = 'marketing' AND billable IS NOT false),
         count(*) FILTER (WHERE NOT tpl AND coalesce(price_type, '') <> 'free_entry_point'),
         count(*) FILTER (WHERE tpl AND billable IS false)
    INTO util, mkt, svc, free_tpl FROM d;
  quota := coalesce((s.rates ->> 'free_service')::int, 1000);
  paid_svc := greatest(0, svc - quota);
  before := round(util * (s.rates ->> 'utility')::numeric + mkt * (s.rates ->> 'marketing')::numeric + paid_svc * (s.rates ->> 'service')::numeric, 2);
  gst := coalesce((s.rates ->> 'gst')::numeric, 18);
  RETURN jsonb_build_object('month', to_char(now() AT TIME ZONE 'Asia/Kolkata', 'Mon YYYY'),
    'spent', round(before * (1 + gst / 100), 2), 'before_gst', before, 'gst_pct', gst,
    'free_used', least(svc, quota), 'free_quota', quota, 'paid_replies', paid_svc,
    'welcome_utility', util, 'marketing', mkt, 'free_templates', free_tpl, 'rates', s.rates,
    'phone_app', (SELECT count(*) FROM public.wa_message m WHERE m.direction = 'out' AND m.sent_by = 'phone' AND m.created_at >= m0
                   AND (p_brand IS NULL OR m.conversation_id IN (SELECT id FROM public.wa_conversation WHERE brand = p_brand))
                   AND NOT coalesce((m.payload ->> 'imported')::boolean, false)),
    'invites', (SELECT count(*) FROM public.wa_invite i WHERE i.state = 'sent' AND i.sent_at >= m0),
    'ai_replies', (SELECT count(*) FROM public.wa_event e WHERE e.kind = 'ai_reply' AND e.created_at >= m0),
    'nudges', (SELECT count(*) FROM public.wa_event e WHERE e.kind = 'nudge_sent' AND e.created_at >= m0));
END $$;
REVOKE ALL ON FUNCTION crm_private.wa_template_brand(), crm_private.wa_payment_state(text) FROM PUBLIC;
DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['svc_wa_profile_keys()', 'svc_wa_connect_save(jsonb)', 'svc_wa_nudges_due()', 'svc_wa_followups_due()'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO service_role', f);
  END LOOP;
  FOREACH f IN ARRAY ARRAY['api_wa_profiles()', 'api_wa_payment_confirm(text)', 'api_wa_profile_add(text, text)', 'api_wa_profile_save(text, jsonb)',
    'api_wa_spend(text)', 'api_wa_contacts(text, text, int, text)', 'api_wa_flow(text)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated, service_role', f);
  END LOOP;
END $$;
