-- 188 Business Profile agents act on their own (Nikhil's decision, 18 Dec 2026: no approval step).
-- Reputation: review requests go out by themselves (WhatsApp template, once per student, no reward, same for everyone).
-- Profile editor (new agent): safe edits applied directly on Google: the business description, removing additional categories
-- that misrepresent the business, and opening hours taken from Business facts. Never: name, address, phone, primary category,
-- or Google's own suggested edits (Google's third-party policy forbids discarding those automatically).
-- Every edit stores the value before, so it can be undone in one tap. One edit per field per 14 days (Google re-reviews edits).
-- Additive; safe to run more than once.

INSERT INTO public.gbp_agent (key, name, role, sort, every, enabled, config) VALUES
  ('editor', 'Profile editor', 'Applies safe edits on Google by itself: description (to cover real searches), removing additional categories that are not this business, opening hours from Business facts. Never name, address, phone or main category.', 10, 'weekly', false,
   '{"auto": true, "edit_gap_days": 14}')
ON CONFLICT (key) DO NOTHING;
UPDATE public.gbp_agent SET config = config || '{"auto": true}' WHERE key = 'reputation' AND NOT config ? 'auto';

INSERT INTO public.gbp_fact (key, label, value, sort)
SELECT 'opening_hours', 'Opening hours (e.g. Mon-Sat 10:00-18:00; Sun closed)', NULL, 4
WHERE NOT EXISTS (SELECT 1 FROM public.gbp_fact WHERE key = 'opening_hours');

-- Google's description rules (Business Profile guidelines): no links, no phone numbers, no prices or offers, no claims to prove.
CREATE OR REPLACE FUNCTION crm_private.gbp_policy(p_kind text, p_text text) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = '' AS $$
DECLARE t text := lower(coalesce(p_text, '')); notes text[] := '{}'; ok boolean := true;
BEGIN
  IF p_kind IN ('post_draft', 'edit_description') THEN
    IF p_kind = 'post_draft' AND length(p_text) > 1500 THEN ok := false; notes := array_append(notes, 'Longer than 1,500 characters (Google''s limit for a post).'::text); END IF;
    IF p_kind = 'edit_description' AND length(p_text) > 750 THEN ok := false; notes := array_append(notes, 'Longer than 750 characters (Google''s limit for a description).'::text); END IF;
    IF p_kind = 'edit_description' AND length(p_text) < 250 THEN ok := false; notes := array_append(notes, 'Shorter than 250 characters.'::text); END IF;
    IF t ~ '(\+?91[\s-]?)?[6-9][0-9]{4}[\s-]?[0-9]{5}' THEN ok := false; notes := array_append(notes, 'Has a phone number in the text.'::text); END IF;
    IF t ~ '(https?://|www\.)' THEN ok := false; notes := array_append(notes, 'Has a link in the text.'::text); END IF;
    IF t ~ '(guarantee|100\s?%|assured job|job guarantee|best in (india|delhi)|number\s?1|no\.?\s?1|#1)' THEN ok := false; notes := array_append(notes, 'Makes a claim that must be proven (guarantee, best, number 1).'::text); END IF;
    IF p_kind = 'edit_description' AND t ~ '(₹|rs\.?\s?[0-9]|inr|discount|offer|% off|sale)' THEN ok := false; notes := array_append(notes, 'Mentions prices or offers (not allowed in a description).'::text); END IF;
  ELSIF p_kind = 'review_ask' THEN
    IF t ~ '(discount|cashback|gift|reward|free|voucher|offer|coupon|5[\s-]?star|five[\s-]?star)' THEN ok := false;
      notes := array_append(notes, 'Review requests may not offer anything or ask for a particular rating (Google fake-engagement policy).'::text); END IF;
  END IF;
  RETURN jsonb_build_object('ok', ok, 'notes', to_jsonb(notes));
END $$;
REVOKE ALL ON FUNCTION crm_private.gbp_policy(text, text) FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------- review requests, sent by the agent itself
-- Sends the template to every due student who has a WhatsApp chat with the CRM; students without a chat stay due (nobody is
-- marked asked who was not actually sent). Returns how many were queued.
CREATE OR REPLACE FUNCTION crm_private.gbp_review_send(p_action bigint, p_actor uuid DEFAULT NULL, p_manual boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE a public.gbp_action; s record; queued int := 0; manual jsonb := '[]'; waiting int := 0; tpl_ok boolean; nm text; msg text;
BEGIN
  SELECT * INTO a FROM public.gbp_action WHERE id = p_action FOR UPDATE;
  IF NOT FOUND OR a.kind <> 'review_ask' OR a.status NOT IN ('proposed') THEN RETURN jsonb_build_object('queued', 0, 'skipped', true); END IF;
  tpl_ok := EXISTS (SELECT 1 FROM public.wa_template WHERE name = a.payload->>'template' AND meta_status = 'approved');
  FOR s IN SELECT st.id, st.first_name, right(regexp_replace(coalesce(st.mobile_normalized, st.mobile), '\D', '', 'g'), 10) AS p10,
                  (SELECT cv.id FROM public.wa_contact ct JOIN public.wa_conversation cv ON cv.contact_id = ct.id
                    WHERE ct.phone10 = right(regexp_replace(coalesce(st.mobile_normalized, st.mobile), '\D', '', 'g'), 10) AND NOT coalesce(ct.opted_out, false)
                    ORDER BY cv.last_message_at DESC NULLS LAST LIMIT 1) AS conv
             FROM public.student st WHERE st.id IN (SELECT (jsonb_array_elements_text(a.payload->'students'))::uuid)
              AND NOT EXISTS (SELECT 1 FROM public.gbp_review_ask x WHERE x.student_id = st.id) LOOP
    nm := coalesce(nullif(btrim(s.first_name), ''), 'there');
    msg := replace(a.payload->>'message', '{name}', nm);
    IF s.conv IS NOT NULL AND tpl_ok THEN
      INSERT INTO public.wa_queue (kind, conversation_id, idempotency_key, item, created_by)
      VALUES ('manual', s.conv, 'gbp_review:' || s.id, jsonb_build_object('type', 'template', 'name', a.payload->>'template', 'force', true), coalesce(p_actor::text, 'gbp-agent'))
      ON CONFLICT DO NOTHING;
      INSERT INTO public.gbp_review_ask (student_id, location_id, action_id, channel) VALUES (s.id, a.location_id, a.id, 'whatsapp_template') ON CONFLICT DO NOTHING;
      queued := queued + 1;
    ELSIF p_manual AND s.p10 ~ '^[6-9][0-9]{9}$' THEN
      manual := manual || jsonb_build_object('student_id', s.id, 'name', nm, 'link', 'https://wa.me/91' || s.p10 || '?text=' ||
        replace(replace(replace(replace(replace(replace(msg, ' ', '%20'), ':', '%3A'), '/', '%2F'), '?', '%3F'), '=', '%3D'), '&', '%26'));
      INSERT INTO public.gbp_review_ask (student_id, location_id, action_id, channel) VALUES (s.id, a.location_id, a.id, 'manual_link') ON CONFLICT DO NOTHING;
    ELSE
      waiting := waiting + 1;
    END IF;
  END LOOP;
  IF queued > 0 OR jsonb_array_length(manual) > 0 THEN
    UPDATE public.gbp_action SET status = 'done', decided_at = now(), decided_by = p_actor,
           result = format('%s sent on WhatsApp%s%s', queued, CASE WHEN jsonb_array_length(manual) > 0 THEN ', ' || jsonb_array_length(manual) || ' to send by tap' ELSE '' END,
                           CASE WHEN waiting > 0 THEN ', ' || waiting || ' waiting (no WhatsApp chat with the CRM yet' || CASE WHEN tpl_ok THEN '' ELSE ', template not approved' END || ')' ELSE '' END),
           payload = payload || jsonb_build_object('manual', manual) WHERE id = p_action;
  ELSE
    UPDATE public.gbp_action SET result = format('Waiting: %s', CASE WHEN NOT tpl_ok THEN 'the WhatsApp template "' || (a.payload->>'template') || '" is not approved by Meta yet' ELSE 'none of these students has a WhatsApp chat with the CRM yet' END)
     WHERE id = p_action;
  END IF;
  RETURN jsonb_build_object('queued', queued, 'manual', manual, 'waiting', waiting, 'template_ok', tpl_ok);
END $$;
REVOKE ALL ON FUNCTION crm_private.gbp_review_send(bigint, uuid, boolean) FROM PUBLIC, anon, authenticated;

-- Reputation agent: propose as before, then send by itself when its "auto" setting is on.
DO $$
DECLARE def text;
BEGIN
  SELECT pg_get_functiondef('crm_private.gbp_agent_reputation()'::regprocedure) INTO def;
  IF position('gbp_review_send' IN def) = 0 THEN
    def := replace(def, 'RETURN format(''%s reviews in 30 days; %s student(s) due'', r30, array_length(ids, 1));',
      'IF coalesce((cfg->>''auto'')::boolean, false) THEN
    DECLARE res jsonb; aid bigint;
    BEGIN
      SELECT id INTO aid FROM public.gbp_action WHERE dedupe = ''reputation:ask:'' || loc AND status = ''proposed'' ORDER BY id DESC LIMIT 1;
      IF aid IS NOT NULL THEN
        res := crm_private.gbp_review_send(aid, NULL, false);
        RETURN format(''%s reviews in 30 days; %s student(s) due, %s sent automatically%s'', r30, array_length(ids, 1), res->>''queued'',
                      CASE WHEN NOT (res->>''template_ok'')::boolean THEN '' (template not approved yet)'' ELSE '''' END);
      END IF;
    END;
  END IF;
  RETURN format(''%s reviews in 30 days; %s student(s) due'', r30, array_length(ids, 1));');
    IF position('gbp_review_send' IN def) = 0 THEN RAISE EXCEPTION 'reputation patch target not found'; END IF;
    EXECUTE def;
  END IF;
END $$;

-- The Approve button uses the same sender (plus one-tap links for students without a chat).
CREATE OR REPLACE FUNCTION public.api_gbp_action_decide(p_id bigint, p_decision text, p_note text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE a public.gbp_action; me uuid := crm_private.current_employee_id(); r jsonb;
BEGIN
  IF NOT crm_private.gbp_can_run() THEN RAISE EXCEPTION 'Only Admin or approvers can decide' USING ERRCODE = 'PT403'; END IF;
  SELECT * INTO a FROM public.gbp_action WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Not found' USING ERRCODE = 'PT404'; END IF;
  IF a.status NOT IN ('proposed', 'blocked') THEN RAISE EXCEPTION 'Already decided' USING ERRCODE = 'PT422'; END IF;
  IF p_decision = 'dismiss' THEN
    UPDATE public.gbp_action SET status = 'dismissed', decided_at = now(), decided_by = me, result = left(p_note, 300) WHERE id = p_id;
    RETURN jsonb_build_object('status', 'dismissed');
  END IF;
  IF p_decision <> 'done' THEN RAISE EXCEPTION 'Decision must be done or dismiss' USING ERRCODE = 'PT422'; END IF;
  IF a.status = 'blocked' THEN RAISE EXCEPTION 'Blocked by the policy check: fix it or dismiss it' USING ERRCODE = 'PT422'; END IF;
  IF a.kind = 'review_ask' THEN
    r := crm_private.gbp_review_send(p_id, me, true);
    RETURN jsonb_build_object('status', 'done') || r;
  END IF;
  UPDATE public.gbp_action SET status = 'done', decided_at = now(), decided_by = me, result = left(coalesce(p_note, 'Done'), 300) WHERE id = p_id;
  RETURN jsonb_build_object('status', 'done');
END $$;
REVOKE ALL ON FUNCTION public.api_gbp_action_decide(bigint, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.api_gbp_action_decide(bigint, text, text) TO authenticated;

-- ---------------------------------------------------------------- profile editor (crm-gbp-agents Edge Function)
-- What the editor needs: the team's profiles (with their Google login), the owner's facts, the uncovered searches, the recent edits.
CREATE OR REPLACE FUNCTION public.svc_gbp_editor_work() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object(
    'on', crm_private.gbp_on('editor'),
    'config', (SELECT config FROM public.gbp_agent WHERE key = 'editor'),
    'groq_key', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'wa_groq_key'),
    'facts', (SELECT coalesce(jsonb_object_agg(key, value), '{}') FROM public.gbp_fact WHERE key IS NOT NULL AND value IS NOT NULL),
    'facts_all', (SELECT coalesce(jsonb_agg(jsonb_build_object('label', label, 'value', value)), '[]') FROM public.gbp_fact WHERE value IS NOT NULL),
    'locations', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'connection_id', l.connection_id, 'title', l.title, 'category', l.category,
        'gaps', (SELECT coalesce(jsonb_agg(DISTINCT f.data->>'keyword'), '[]') FROM public.gbp_finding f WHERE f.agent = 'demand' AND f.location_id = l.id AND f.day > current_date - 35),
        'recent', (SELECT coalesce(jsonb_object_agg(x.kind, x.at), '{}') FROM (SELECT a.kind, max(a.decided_at) at FROM public.gbp_action a
                     WHERE a.location_id = l.id AND a.kind LIKE 'edit\_%' AND a.status = 'done' GROUP BY a.kind) x))), '[]')
      FROM public.gbp_location l WHERE l.id IN (SELECT * FROM crm_private.gbp_team_locations())))
$$;
-- Record an edit the editor made (or would make, when "auto" is off). Done edits keep the value before for undo.
CREATE OR REPLACE FUNCTION public.svc_gbp_edit_record(p_location uuid, p_kind text, p_title text, p_detail text, p_payload jsonb, p_applied boolean, p_result text) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE nid bigint; pol jsonb;
BEGIN
  IF p_kind NOT IN ('edit_description', 'edit_categories', 'edit_hours', 'edit_undo') THEN RAISE EXCEPTION 'unknown edit kind'; END IF;
  pol := CASE WHEN p_kind = 'edit_description' THEN crm_private.gbp_policy('edit_description', p_payload->>'text') END;
  INSERT INTO public.gbp_action (agent, location_id, kind, title, detail, payload, score, tier, status, policy, dedupe, decided_at, result)
  VALUES ('editor', p_location, p_kind, left(p_title, 200), left(p_detail, 3000), coalesce(p_payload, '{}'), 70, 'approve',
          CASE WHEN p_applied THEN 'done' WHEN pol IS NOT NULL AND NOT (pol->>'ok')::boolean THEN 'blocked' ELSE 'proposed' END, pol,
          CASE WHEN p_applied THEN NULL ELSE 'editor:' || p_location || ':' || p_kind END, CASE WHEN p_applied THEN now() END, left(p_result, 300))
  ON CONFLICT (dedupe) WHERE status IN ('proposed', 'blocked') DO UPDATE SET payload = EXCLUDED.payload, detail = EXCLUDED.detail
  RETURNING id INTO nid;
  RETURN nid;
END $$;
CREATE OR REPLACE FUNCTION public.svc_gbp_edit_undone(p_id bigint, p_result text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  UPDATE public.gbp_action SET payload = payload || jsonb_build_object('undone_at', now()), result = left(coalesce(result, '') || ' · undone: ' || p_result, 300) WHERE id = p_id
$$;
CREATE OR REPLACE FUNCTION public.svc_gbp_edit_get(p_id bigint) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('id', a.id, 'kind', a.kind, 'status', a.status, 'payload', a.payload, 'location_name', l.name, 'connection_id', l.connection_id, 'location_id', l.id)
    FROM public.gbp_action a JOIN public.gbp_location l ON l.id = a.location_id WHERE a.id = p_id
$$;
REVOKE ALL ON FUNCTION public.svc_gbp_editor_work(), public.svc_gbp_edit_record(uuid, text, text, text, jsonb, boolean, text), public.svc_gbp_edit_undone(bigint, text), public.svc_gbp_edit_get(bigint) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.svc_gbp_editor_work(), public.svc_gbp_edit_record(uuid, text, text, text, jsonb, boolean, text), public.svc_gbp_edit_undone(bigint, text), public.svc_gbp_edit_get(bigint) TO service_role;

-- The orchestrator also asks the Edge Function for the editor when it is due.
DO $$
DECLARE def text;
BEGIN
  SELECT pg_get_functiondef('crm_private.gbp_orchestrate(boolean)'::regprocedure) INTO def;
  IF position('''editor''' IN def) = 0 THEN
    def := replace(def, 'FOREACH k IN ARRAY ARRAY[''competitor'', ''research'', ''content''] LOOP', 'FOREACH k IN ARRAY ARRAY[''competitor'', ''research'', ''content'', ''editor''] LOOP');
    IF position('''editor''' IN def) = 0 THEN RAISE EXCEPTION 'orchestrator patch target not found'; END IF;
    EXECUTE def;
  END IF;
END $$;
