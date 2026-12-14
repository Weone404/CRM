-- Undo 169 (profiles). Profiles other than We One Aviation and Book My Charter must be removed first (their chats,
-- steps, rules and templates are deleted with them below). Restores the 166/168 versions of the replaced functions.
DROP TRIGGER IF EXISTS wa_template_brand ON public.wa_template;
DROP FUNCTION IF EXISTS crm_private.wa_template_brand();
DROP FUNCTION IF EXISTS public.api_wa_profiles();
DROP FUNCTION IF EXISTS crm_private.wa_payment_state(text);
DROP FUNCTION IF EXISTS public.api_wa_payment_confirm(text);
DROP FUNCTION IF EXISTS public.api_wa_profile_add(text, text);
DROP FUNCTION IF EXISTS public.api_wa_profile_save(text, jsonb);
DROP FUNCTION IF EXISTS public.svc_wa_profile_keys();
DROP FUNCTION IF EXISTS public.api_wa_spend(text);
DROP FUNCTION IF EXISTS public.api_wa_contacts(text, text, int, text);
DELETE FROM public.wa_conversation WHERE brand NOT IN ('aviation', 'charter');
DELETE FROM public.wa_flow_step WHERE brand NOT IN ('aviation', 'charter');
DELETE FROM public.wa_reply_rule WHERE brand NOT IN ('aviation', 'charter');
DELETE FROM public.wa_knowledge WHERE brand NOT IN ('aviation', 'charter');
DELETE FROM public.wa_template WHERE brand NOT IN ('aviation', 'charter');
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['wa_conversation', 'wa_flow_step', 'wa_reply_rule', 'wa_knowledge', 'wa_template'] LOOP
    EXECUTE format('ALTER TABLE public.%I DROP CONSTRAINT IF EXISTS %I', t, t || '_profile_fk');
  END LOOP;
END $$;
DROP TABLE IF EXISTS public.wa_profile;
ALTER TABLE public.wa_conversation ADD CONSTRAINT wa_conversation_brand_check CHECK (brand IN ('aviation', 'charter'));
ALTER TABLE public.wa_flow_step ADD CONSTRAINT wa_flow_step_brand_check CHECK (brand IN ('aviation', 'charter'));
ALTER TABLE public.wa_reply_rule ADD CONSTRAINT wa_reply_rule_brand_check CHECK (brand IS NULL OR brand IN ('aviation', 'charter'));
ALTER TABLE public.wa_knowledge ADD CONSTRAINT wa_knowledge_brand_check CHECK (brand IN ('aviation', 'charter'));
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
    purpose := CASE WHEN v.brand = 'charter' THEN 'charter_' ELSE '' END || 'followup_' || (v.followups_sent + 1);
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
                               'counsellor_phone', st.counsellor_phone,
                               'brand', CASE WHEN v.brand = 'charter' THEN 'Book My Charter' ELSE 'We One Aviation' END),
    'brochure', jsonb_build_object('url', st.brochure_url, 'name', st.brochure_name))
  FROM public.wa_conversation v JOIN public.wa_contact c ON c.id = v.contact_id CROSS JOIN public.wa_settings st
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
    'vars', jsonb_build_object('name', 'Rahul', 'counsellor_phone', s.counsellor_phone,
                               'brand', CASE WHEN p_brand = 'charter' THEN 'Book My Charter' ELSE 'We One Aviation' END),
    'brochure', jsonb_build_object('url', s.brochure_url, 'name', s.brochure_name),
    'can_manage', crm_private.wa_can_manage());
END $$;

CREATE OR REPLACE FUNCTION public.api_wa_contacts(p_search text DEFAULT NULL, p_filter text DEFAULT 'all', p_limit int DEFAULT 100) RETURNS jsonb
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
       AND (q IS NULL OR c.name ILIKE '%' || q || '%' OR c.profile_name ILIKE '%' || q || '%'
            OR (digits IS NOT NULL AND length(digits) >= 4 AND c.wa_id LIKE '%' || digits || '%'))
     ORDER BY c.created_at DESC LIMIT greatest(1, least(coalesce(p_limit, 100), 500))) r), '[]');
END $$;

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
REVOKE ALL ON FUNCTION public.api_wa_spend(), public.api_wa_contacts(text, text, int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.api_wa_spend(), public.api_wa_contacts(text, text, int) TO authenticated, service_role;
