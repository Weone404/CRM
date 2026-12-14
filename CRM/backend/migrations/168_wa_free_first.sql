-- 168: WhatsApp cost control (We One Aviation): this month's spend bar, a free nudge before the 24-hour window closes,
-- invite-first (a free email invite; the paid welcome only if they have not written by then), and AI replies from
-- approved knowledge (Groq first; Gemini optional). Everything new is OFF until switched on in WhatsApp > Settings,
-- except the spend bar and the Meta pricing capture.
--   Meta pricing in status webhooks: pricing.billable / pricing.type / pricing.category, saved per message.
--   Free nudge: a normal (non-template) message inside the open 24-hour window = a service message (1,000 free/month).
--   AI: only when no step, button or rule matched; never for fees (rules catch those first); only the student's message
--   text and your knowledge are sent (phone numbers and emails removed); the reply language follows the student.
-- Run after 150, 166, 167. Re-runnable. Undo: 168_wa_free_first_down.sql.

-- =====================================================================================================================
-- 1. Columns
-- =====================================================================================================================
ALTER TABLE public.wa_message ADD COLUMN IF NOT EXISTS billable boolean, ADD COLUMN IF NOT EXISTS price_type text;
ALTER TABLE public.wa_conversation ADD COLUMN IF NOT EXISTS nudged_for timestamptz;   -- the last_inbound_at a nudge was sent for
ALTER TABLE public.wa_settings
  ADD COLUMN IF NOT EXISTS nudge_enabled boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS nudge_after_hours int NOT NULL DEFAULT 20,
  ADD COLUMN IF NOT EXISTS nudge_text text NOT NULL DEFAULT 'Hi {{name}}, just checking if you need anything else for your enquiry. Simply reply here and we will continue from where we left off.',
  ADD COLUMN IF NOT EXISTS invite_first boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS invite_wait_hours int NOT NULL DEFAULT 4,
  ADD COLUMN IF NOT EXISTS chat_text text NOT NULL DEFAULT 'Hi, I would like to know about pilot training at We One Aviation.',
  ADD COLUMN IF NOT EXISTS invite_mailbox jsonb NOT NULL DEFAULT '{}',              -- {host, username, from_name} (port 465)
  ADD COLUMN IF NOT EXISTS ai_enabled boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS ai_providers text[] NOT NULL DEFAULT '{groq}',            -- tried in this order
  ADD COLUMN IF NOT EXISTS ai_models jsonb NOT NULL DEFAULT '{"groq": "openai/gpt-oss-120b", "gemini": "gemini-flash-latest"}';
DO $$ BEGIN
  ALTER TABLE public.wa_settings ADD CONSTRAINT wa_settings_nudge_chk CHECK (nudge_after_hours BETWEEN 1 AND 23 AND invite_wait_hours BETWEEN 1 AND 48);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

-- Email invites (one per enquiry)
CREATE TABLE IF NOT EXISTS public.wa_invite (
  id bigserial PRIMARY KEY,
  conversation_id uuid NOT NULL UNIQUE REFERENCES public.wa_conversation(id) ON DELETE CASCADE,
  email text NOT NULL, name text,
  state text NOT NULL DEFAULT 'pending' CHECK (state IN ('pending', 'sent', 'failed', 'skipped')),
  attempts int NOT NULL DEFAULT 0, last_error text,
  created_at timestamptz NOT NULL DEFAULT now(), sent_at timestamptz);

-- What the AI may say: your approved answers (courses, eligibility, process, location). Edited in WhatsApp > Flow & replies.
CREATE TABLE IF NOT EXISTS public.wa_knowledge (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  brand text NOT NULL DEFAULT 'aviation' CHECK (brand IN ('aviation', 'charter')),
  title text NOT NULL CHECK (length(title) BETWEEN 2 AND 120),
  content text NOT NULL CHECK (length(content) BETWEEN 2 AND 4000),
  active boolean NOT NULL DEFAULT true,
  updated_at timestamptz NOT NULL DEFAULT now(), updated_by uuid);
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['wa_invite', 'wa_knowledge'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
    EXECUTE format('GRANT ALL ON public.%I TO service_role', t);
  END LOOP;
END $$;
GRANT USAGE, SELECT ON SEQUENCE public.wa_invite_id_seq TO service_role;

-- =====================================================================================================================
-- 2. Meta pricing per message (from the status webhook)
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION public.svc_wa_pricing(p_items jsonb) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE it jsonb; n int := 0;
BEGIN
  FOR it IN SELECT * FROM jsonb_array_elements(coalesce(p_items, '[]')) LOOP
    CONTINUE WHEN it ->> 'wamid' IS NULL OR NOT (it ? 'billable' OR it ? 'price_type');
    UPDATE public.wa_message SET billable = coalesce((it ->> 'billable')::boolean, billable),
      price_type = coalesce(it ->> 'price_type', price_type), category = coalesce(it ->> 'category', category)
     WHERE wamid = it ->> 'wamid' AND direction = 'out';
    IF FOUND THEN n := n + 1; END IF;
  END LOOP;
  RETURN n;
END $$;

-- This month (India time): spend estimate and the free reply quota. Messages typed on the phone app are free.
CREATE OR REPLACE FUNCTION public.api_wa_spend() RETURNS jsonb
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
                   AND NOT coalesce((m.payload ->> 'imported')::boolean, false)),
    'invites', (SELECT count(*) FROM public.wa_invite i WHERE i.state = 'sent' AND i.sent_at >= m0),
    'ai_replies', (SELECT count(*) FROM public.wa_event e WHERE e.kind = 'ai_reply' AND e.created_at >= m0),
    'nudges', (SELECT count(*) FROM public.wa_event e WHERE e.kind = 'nudge_sent' AND e.created_at >= m0));
END $$;

-- =====================================================================================================================
-- 3. Free nudge: they replied, the bot answered, then silence. One normal message before the window closes.
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION public.svc_wa_nudges_due() RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.wa_settings; v record; n int := 0;
BEGIN
  SELECT * INTO s FROM public.wa_settings WHERE id;
  IF NOT s.enabled OR s.pause_all OR NOT s.nudge_enabled THEN RETURN 0; END IF;
  FOR v IN
    SELECT w.id, w.last_inbound_at, c.name, c.profile_name
      FROM public.wa_conversation w JOIN public.wa_contact c ON c.id = w.contact_id
     WHERE w.status = 'bot' AND w.brand = 'aviation'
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

-- =====================================================================================================================
-- 4. Invite first: an email with a "chat on WhatsApp" link; the paid welcome waits and is dropped if they write first.
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION crm_private.wa_invite_hold() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.wa_settings; c public.wa_contact; v public.wa_conversation; mail text;
BEGIN
  IF NEW.kind <> 'welcome' OR coalesce(NEW.created_by, '') <> 'system' THEN RETURN NEW; END IF;
  SELECT * INTO s FROM public.wa_settings WHERE id;
  IF NOT s.invite_first THEN RETURN NEW; END IF;
  SELECT * INTO v FROM public.wa_conversation WHERE id = NEW.conversation_id;
  IF v.brand <> 'aviation' THEN RETURN NEW; END IF;
  SELECT * INTO c FROM public.wa_contact WHERE id = v.contact_id;
  IF c.lead_id IS NOT NULL THEN
    EXECUTE 'SELECT nullif(btrim(email), '''') FROM public.lead WHERE id = $1' INTO mail USING c.lead_id;
  END IF;
  IF mail IS NULL AND c.ads_lead_id IS NOT NULL THEN
    EXECUTE 'SELECT nullif(btrim(email), '''') FROM public.ads_lead WHERE id = $1' INTO mail USING c.ads_lead_id;
  END IF;
  IF mail IS NULL OR mail !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN RETURN NEW; END IF;   -- no email: the welcome goes now
  NEW.run_after := greatest(NEW.run_after, now() + make_interval(hours => s.invite_wait_hours));
  NEW.item := NEW.item || '{"after_invite": true}';
  INSERT INTO public.wa_invite (conversation_id, email, name) VALUES (v.id, lower(mail), c.name) ON CONFLICT (conversation_id) DO NOTHING;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS wa_invite_hold ON public.wa_queue;
CREATE TRIGGER wa_invite_hold BEFORE INSERT ON public.wa_queue FOR EACH ROW EXECUTE FUNCTION crm_private.wa_invite_hold();

CREATE OR REPLACE FUNCTION public.svc_wa_invites_due() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.wa_settings; out jsonb; num text;
BEGIN
  SELECT * INTO s FROM public.wa_settings WHERE id;
  IF NOT s.enabled OR s.pause_all OR NOT s.invite_first THEN RETURN jsonb_build_object('items', '[]'::jsonb); END IF;
  SELECT regexp_replace(coalesce(display_phone, ''), '\D', '', 'g') INTO num FROM public.wa_number
   WHERE active AND 'aviation' = ANY (brands) ORDER BY is_default DESC LIMIT 1;
  -- someone who already wrote to us does not need the invite
  UPDATE public.wa_invite i SET state = 'skipped', last_error = 'They already wrote on WhatsApp'
    FROM public.wa_conversation v WHERE v.id = i.conversation_id AND i.state = 'pending' AND v.last_inbound_at IS NOT NULL;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'email', i.email, 'name', crm_private.wa_first_name(i.name))), '[]') INTO out
    FROM (SELECT * FROM public.wa_invite WHERE state = 'pending' AND attempts < 3 ORDER BY id LIMIT 20) i;
  RETURN jsonb_build_object('items', out, 'number', num, 'chat_text', s.chat_text, 'mailbox', s.invite_mailbox,
    'password', crm_private.wa_secret('invite_password'));
END $$;

CREATE OR REPLACE FUNCTION public.svc_wa_invite_done(p_id bigint, p_ok boolean, p_error text DEFAULT NULL) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  UPDATE public.wa_invite SET attempts = attempts + 1, last_error = left(p_error, 300),
    state = CASE WHEN p_ok THEN 'sent' WHEN attempts + 1 >= 3 THEN 'failed' ELSE 'pending' END,
    sent_at = CASE WHEN p_ok THEN now() ELSE sent_at END
  WHERE id = p_id
$$;

-- They wrote first (after the invite, a website button or an ad): the waiting paid welcome is not needed.
CREATE OR REPLACE FUNCTION crm_private.wa_drop_welcome() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NEW.direction = 'in' THEN
    UPDATE public.wa_queue q SET state = 'skipped', last_error = 'They wrote first: free chat, no paid welcome needed', updated_at = now()
      FROM public.wa_conversation v
     WHERE q.state = 'pending' AND q.kind = 'welcome' AND q.conversation_id = v.id
       AND v.contact_id = (SELECT contact_id FROM public.wa_conversation WHERE id = NEW.conversation_id);
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS wa_drop_welcome ON public.wa_message;
CREATE TRIGGER wa_drop_welcome AFTER INSERT ON public.wa_message FOR EACH ROW EXECUTE FUNCTION crm_private.wa_drop_welcome();

-- =====================================================================================================================
-- 5. AI replies
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION public.svc_wa_ai_config(p_brand text DEFAULT 'aviation') RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('enabled', s.ai_enabled, 'providers', to_jsonb(s.ai_providers), 'models', s.ai_models,
    'keys', jsonb_build_object('groq', crm_private.wa_secret('groq_key'), 'gemini', crm_private.wa_secret('gemini_key')),
    'counsellor_phone', s.counsellor_phone,
    'knowledge', coalesce((SELECT jsonb_agg(jsonb_build_object('title', k.title, 'content', k.content) ORDER BY k.title)
                             FROM public.wa_knowledge k WHERE k.active AND k.brand = coalesce(p_brand, 'aviation')), '[]'))
  FROM public.wa_settings s WHERE s.id
$$;

CREATE OR REPLACE FUNCTION public.api_wa_knowledge() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.wa_require(false);
  RETURN jsonb_build_object(
    'items', coalesce((SELECT jsonb_agg(to_jsonb(k) ORDER BY k.brand, k.title) FROM public.wa_knowledge k), '[]'),
    'ai_enabled', (SELECT ai_enabled FROM public.wa_settings WHERE id),
    'ai_providers', (SELECT to_jsonb(ai_providers) FROM public.wa_settings WHERE id),
    'keys', jsonb_build_object('groq', crm_private.wa_secret('groq_key') IS NOT NULL, 'gemini', crm_private.wa_secret('gemini_key') IS NOT NULL));
END $$;

CREATE OR REPLACE FUNCTION public.api_wa_knowledge_save(p jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE kid uuid := nullif(p ->> 'id', '')::uuid; me uuid := crm_private.current_employee_id();
BEGIN
  PERFORM crm_private.wa_require(true);
  IF kid IS NULL THEN
    INSERT INTO public.wa_knowledge (brand, title, content, active, updated_by)
    VALUES (coalesce(nullif(p ->> 'brand', ''), 'aviation'), btrim(p ->> 'title'), btrim(p ->> 'content'), coalesce((p ->> 'active')::boolean, true), me)
    RETURNING id INTO kid;
  ELSE
    UPDATE public.wa_knowledge SET title = btrim(coalesce(p ->> 'title', title)), content = btrim(coalesce(p ->> 'content', content)),
      active = coalesce((p ->> 'active')::boolean, active), updated_at = now(), updated_by = me
     WHERE id = kid;
    IF NOT FOUND THEN RAISE EXCEPTION 'Not found' USING ERRCODE = 'PT404'; END IF;
  END IF;
  RETURN kid;
END $$;

CREATE OR REPLACE FUNCTION public.api_wa_knowledge_delete(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.wa_require(true);
  DELETE FROM public.wa_knowledge WHERE id = p_id;
END $$;

-- AI and invite settings, and their keys (keys go straight to the Vault; only "saved" is ever shown).
CREATE OR REPLACE FUNCTION public.api_wa_smart_save(p jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k text; v text; sid uuid;
BEGIN
  PERFORM crm_private.wa_require(true);
  UPDATE public.wa_settings SET
    nudge_enabled = coalesce((p ->> 'nudge_enabled')::boolean, nudge_enabled),
    nudge_after_hours = coalesce((p ->> 'nudge_after_hours')::int, nudge_after_hours),
    nudge_text = coalesce(nullif(btrim(p ->> 'nudge_text'), ''), nudge_text),
    invite_first = coalesce((p ->> 'invite_first')::boolean, invite_first),
    invite_wait_hours = coalesce((p ->> 'invite_wait_hours')::int, invite_wait_hours),
    chat_text = coalesce(nullif(btrim(p ->> 'chat_text'), ''), chat_text),
    invite_mailbox = CASE WHEN jsonb_typeof(p -> 'invite_mailbox') = 'object' THEN p -> 'invite_mailbox' ELSE invite_mailbox END,
    ai_enabled = coalesce((p ->> 'ai_enabled')::boolean, ai_enabled),
    ai_providers = CASE WHEN jsonb_typeof(p -> 'ai_providers') = 'array'
                        THEN ARRAY(SELECT x FROM jsonb_array_elements_text(p -> 'ai_providers') x WHERE x IN ('groq', 'gemini'))
                        ELSE ai_providers END,
    updated_at = now(), updated_by = crm_private.current_employee_id()
  WHERE id;
  FOREACH k IN ARRAY ARRAY['groq_key', 'gemini_key', 'invite_password'] LOOP
    v := btrim(coalesce(p ->> k, ''));
    CONTINUE WHEN v = '';
    IF length(v) NOT BETWEEN 8 AND 400 OR v ~ '\s' THEN RAISE EXCEPTION 'That key does not look right: paste the whole value, no spaces' USING ERRCODE = 'PT422'; END IF;
    SELECT id INTO sid FROM vault.secrets WHERE name = 'wa_' || k;
    IF sid IS NULL THEN PERFORM vault.create_secret(v, 'wa_' || k, 'WhatsApp ' || k); ELSE PERFORM vault.update_secret(sid, v); END IF;
    sid := NULL;
  END LOOP;
  PERFORM crm_private.wa_log(NULL, 'smart_settings_saved', p - 'groq_key' - 'gemini_key' - 'invite_password', false,
    coalesce(crm_private.current_employee_id()::text, 'staff'));
END $$;

CREATE OR REPLACE FUNCTION public.api_wa_smart() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.wa_settings;
BEGIN
  PERFORM crm_private.wa_require(false);
  SELECT * INTO s FROM public.wa_settings WHERE id;
  RETURN jsonb_build_object('nudge_enabled', s.nudge_enabled, 'nudge_after_hours', s.nudge_after_hours, 'nudge_text', s.nudge_text,
    'invite_first', s.invite_first, 'invite_wait_hours', s.invite_wait_hours, 'chat_text', s.chat_text, 'invite_mailbox', s.invite_mailbox,
    'invite_password_saved', crm_private.wa_secret('invite_password') IS NOT NULL,
    'ai_enabled', s.ai_enabled, 'ai_providers', to_jsonb(s.ai_providers),
    'groq_saved', crm_private.wa_secret('groq_key') IS NOT NULL, 'gemini_saved', crm_private.wa_secret('gemini_key') IS NOT NULL,
    'number', (SELECT regexp_replace(coalesce(display_phone, ''), '\D', '', 'g') FROM public.wa_number
                WHERE active AND 'aviation' = ANY (brands) ORDER BY is_default DESC LIMIT 1),
    'welcome_text', (SELECT body FROM public.wa_flow_step WHERE brand = 'aviation' AND is_start ORDER BY sort LIMIT 1));
END $$;

-- One tap from the lead window: opens WhatsApp on your phone with the welcome typed in. You press send (free).
CREATE OR REPLACE FUNCTION public.api_wa_phone_link(p_lead uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE l record; wid text; body text;
BEGIN
  IF NOT (crm_private.wa_can_view() OR coalesce(crm_private.current_department() IN ('Admin', 'Sales'), false)) THEN
    RAISE EXCEPTION 'You do not have access to WhatsApp' USING ERRCODE = 'PT403';
  END IF;
  EXECUTE 'SELECT name, phone FROM public.lead WHERE id = $1' INTO l USING p_lead;
  IF l IS NULL THEN RETURN NULL; END IF;
  wid := crm_private.wa_wa_id(l.phone);
  IF wid IS NULL THEN RETURN NULL; END IF;
  SELECT f.body INTO body FROM public.wa_flow_step f WHERE f.brand = 'aviation' AND f.is_start ORDER BY f.sort LIMIT 1;
  RETURN jsonb_build_object('wa_id', wid,
    'text', replace(coalesce(body, 'Hi {{name}}, thank you for your enquiry with We One Aviation.'), '{{name}}', crm_private.wa_first_name(l.name)),
    'wrote', EXISTS (SELECT 1 FROM public.wa_contact c JOIN public.wa_conversation v ON v.contact_id = c.id
                      WHERE c.wa_id = wid AND v.last_inbound_at IS NOT NULL));
END $$;

-- =====================================================================================================================
-- 6. Rights
-- =====================================================================================================================
REVOKE ALL ON FUNCTION crm_private.wa_invite_hold(), crm_private.wa_drop_welcome() FROM PUBLIC;
DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['svc_wa_pricing(jsonb)', 'svc_wa_nudges_due()', 'svc_wa_invites_due()', 'svc_wa_invite_done(bigint, boolean, text)',
    'svc_wa_ai_config(text)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO service_role', f);
  END LOOP;
  FOREACH f IN ARRAY ARRAY['api_wa_spend()', 'api_wa_knowledge()', 'api_wa_knowledge_save(jsonb)', 'api_wa_knowledge_delete(uuid)',
    'api_wa_smart_save(jsonb)', 'api_wa_smart()', 'api_wa_phone_link(uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated, service_role', f);
  END LOOP;
END $$;
