-- 151: One lead window for every lead (website, JustDial, walk-in, Meta, Google): a status banner and three steps
-- (what happened on the call, their answer, the next step), saved by one call, api_lead_outcome.
--  * "Says not enquired": a family member or friend may have filled it (keep the lead), else the lead is Invalid.
--    Invalid (never enquired / wrong number) needs the "Mark invalid" permission that Admin grants (lead_setting).
--  * No answer / busy: a retry plan Admin can change (tries and gaps). After the last try the lead is Unreachable;
--    a new enquiry from the same number reopens it (Invalid ones too).
--  * Meta: Not interested and Invalid both move the ads lead to Lost, now sent to Meta as "disqualified" (only the stage,
--    never names or notes). Google: invalid leads are left out of the conversions sent to Google.
--  * The AI ad agents (Google and Meta) get a lead-quality summary per campaign, ad and form: invalid, not interested
--    (with reasons), unreachable and qualified counts. No personal data.
-- Undo: 151_lead_outcomes_down.sql.

ALTER TYPE public.disposition_enum ADD VALUE IF NOT EXISTS 'Not enquired';

CREATE TABLE IF NOT EXISTS public.lead_setting (key text PRIMARY KEY, value jsonb NOT NULL, updated_at timestamptz NOT NULL DEFAULT now(), updated_by uuid);
ALTER TABLE public.lead_setting ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.lead_setting FROM anon, authenticated;
INSERT INTO public.lead_setting (key, value) VALUES ('retry', '{"max_attempts": 3, "gaps_hours": [2, 24]}'), ('invalid_markers', '[]')
ON CONFLICT (key) DO NOTHING;

ALTER TABLE public.lead ADD COLUMN IF NOT EXISTS invalid_reason text CHECK (invalid_reason IN ('not_enquired', 'wrong_number', 'spam', 'duplicate', 'test'));
ALTER TABLE public.lead ADD COLUMN IF NOT EXISTS lost_reason text;
ALTER TABLE public.ads_lead ADD COLUMN IF NOT EXISTS invalid_reason text CHECK (invalid_reason IN ('not_enquired', 'wrong_number', 'spam', 'duplicate', 'test'));
ALTER TABLE public.ads_lead ADD COLUMN IF NOT EXISTS lost_reason text;
ALTER TABLE public.ads_lead ADD COLUMN IF NOT EXISTS unreachable_at timestamptz;

-- ---------------------------------------------------------------- helpers
CREATE OR REPLACE FUNCTION crm_private.lead_cfg(p_key text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$ SELECT s.value FROM public.lead_setting s WHERE s.key = p_key $$;
CREATE OR REPLACE FUNCTION crm_private.can_mark_invalid() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT crm_private.is_admin() OR coalesce(crm_private.lead_cfg('invalid_markers') ? (crm_private.current_employee_id())::text, false) $$;
CREATE OR REPLACE FUNCTION crm_private.invalid_label(p text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT CASE p WHEN 'not_enquired' THEN 'never enquired' WHEN 'wrong_number' THEN 'wrong number' WHEN 'spam' THEN 'spam'
    WHEN 'duplicate' THEN 'duplicate' WHEN 'test' THEN 'test' ELSE p END $$;

-- Where a lead stands now, for the banner and the steps.
CREATE OR REPLACE FUNCTION public.api_lead_outcome_state(p_kind text, p_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE l record; a record; sd record; cfg jsonb := crm_private.lead_cfg('retry'); att int := 0; st text; lab text; nf record; lastc record;
BEGIN
  PERFORM crm_private.lw_access(p_kind, p_id, false);
  IF p_kind = 'lead' THEN
    SELECT * INTO l FROM public.lead WHERE id = p_id;
    SELECT count(*) INTO att FROM public.contact_attempt ca WHERE ca.lead_id = p_id AND ca.disposition = 'Not reachable'
       AND ca.attempted_at > coalesce((SELECT max(c2.attempted_at) FROM public.contact_attempt c2 WHERE c2.lead_id = p_id AND c2.connected), '-infinity');
    SELECT ca.attempted_at AS at, ca.disposition::text AS what INTO lastc FROM public.contact_attempt ca WHERE ca.lead_id = p_id ORDER BY ca.attempted_at DESC LIMIT 1;
    SELECT f.due_date, f.has_time, f.reason INTO nf FROM public.followup f WHERE f.lead_id = p_id AND NOT coalesce(f.done, false) ORDER BY f.due_date LIMIT 1;
    st := CASE WHEN l.invalid_reason IS NOT NULL OR l.status IN ('Invalid', 'Wrong number', 'Not enquired') THEN 'invalid'
               WHEN l.closure_outcome::text IN ('admission_completed', 'booking_confirmed') THEN 'customer'
               WHEN l.status = 'Not interested' OR l.closure_outcome IS NOT NULL THEN 'not_interested'
               WHEN coalesce(l.parked, false) THEN 'unreachable'
               WHEN l.status = 'Not reachable' THEN 'not_reachable'
               WHEN l.status = 'Callback' THEN 'callback'
               WHEN l.status IN ('Interested', 'Connected') THEN 'interested'
               ELSE 'new' END;
    lab := CASE st WHEN 'interested' THEN coalesce('Interested · ' || nullif(l.interest_track, ''), 'Interested') ELSE NULL END;
    RETURN jsonb_build_object('kind', 'lead', 'id', p_id, 'state', st, 'label', lab, 'attempts', att,
      'invalid_reason', coalesce(l.invalid_reason, CASE l.status WHEN 'Wrong number' THEN 'wrong_number' WHEN 'Not enquired' THEN 'not_enquired' END),
      'lost_reason', l.lost_reason, 'closure', l.closure_outcome, 'age_min', round(extract(epoch FROM now() - l.created_at) / 60),
      'source', coalesce(nullif(l.utm_source, ''), 'Website'), 'segment', coalesce(l.segment, 'aviation'),
      'next_at', nf.due_date, 'next_has_time', nf.has_time, 'next_reason', nf.reason,
      'last_at', lastc.at, 'last_what', lastc.what, 'retry', cfg, 'can_invalid', crm_private.can_mark_invalid());
  END IF;
  SELECT * INTO a FROM public.ads_lead WHERE id = p_id;
  SELECT * INTO sd FROM public.ads_stage_def d WHERE d.pipeline = a.pipeline AND d.stage = a.stage;
  SELECT count(*) INTO att FROM public.ads_lead_contact c WHERE c.lead_id = p_id AND c.outcome IN ('no_answer', 'busy')
     AND c.at > coalesce((SELECT max(c2.at) FROM public.ads_lead_contact c2 WHERE c2.lead_id = p_id AND c2.outcome IN ('connected', 'callback_requested')), '-infinity');
  SELECT c.at, c.outcome AS what INTO lastc FROM public.ads_lead_contact c WHERE c.lead_id = p_id ORDER BY c.at DESC LIMIT 1;
  SELECT f.due_date, f.has_time, f.reason INTO nf FROM public.followup f WHERE f.ads_lead_id = p_id AND NOT coalesce(f.done, false) ORDER BY f.due_date LIMIT 1;
  st := CASE WHEN a.invalid_reason IS NOT NULL THEN 'invalid'
             WHEN sd.is_customer THEN 'customer'
             WHEN a.stage = 'lost' THEN 'not_interested'
             WHEN a.unreachable_at IS NOT NULL THEN 'unreachable'
             WHEN sd.ord >= 30 THEN 'interested'
             WHEN att > 0 THEN 'not_reachable'
             WHEN nf.due_date IS NOT NULL AND a.stage <> 'lead_created' THEN 'callback'
             WHEN a.contact_status = 'unreachable' THEN 'not_reachable'
             WHEN a.stage = 'contacted' THEN 'contacted'
             ELSE 'new' END;
  RETURN jsonb_build_object('kind', 'ads', 'id', p_id, 'state', st, 'label', CASE WHEN st IN ('interested', 'customer') THEN sd.label END, 'attempts', att,
    'invalid_reason', a.invalid_reason, 'lost_reason', a.lost_reason, 'stage', a.stage, 'pipeline', a.pipeline, 'quarantined', a.quarantined,
    'age_min', round(extract(epoch FROM now() - a.created_at) / 60), 'segment', CASE a.pipeline WHEN 'charter' THEN 'charter' ELSE 'aviation' END,
    'next_at', nf.due_date, 'next_has_time', nf.has_time, 'next_reason', nf.reason,
    'last_at', lastc.at, 'last_what', lastc.what, 'retry', cfg, 'can_invalid', crm_private.can_mark_invalid());
END $$;

-- One save for a call. p_kind 'lead' (website, JustDial, walk-in) or 'ads' (Meta, Google). p_data:
--   result: talked | no_answer | busy | later | wrong_number | not_enquired
--   filled_by_family: true (with not_enquired: someone else filled it; then the answer is needed as for "talked")
--   answer: interested | not_interested | thinking (after talked)   course: CPL, PPL, ...   reason: why not interested
--   next: {at, has_time, reason} a call back (else the retry plan sets it for no answer / busy)
--   demo, profile: passed on to api_lead_ws_save        note: free text (kept in the CRM only)
CREATE OR REPLACE FUNCTION public.api_lead_outcome(p_kind text, p_id uuid, p_data jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  me uuid := crm_private.lw_access(p_kind, p_id, true);
  r text := coalesce(p_data->>'result', ''); ans text := nullif(p_data->>'answer', ''); course text := nullif(btrim(coalesce(p_data->>'course', '')), '');
  reason text := left(nullif(btrim(coalesce(p_data->>'reason', '')), ''), 120); note text := left(nullif(btrim(coalesce(p_data->>'note', '')), ''), 2000);
  fam boolean := coalesce((p_data->>'filled_by_family')::boolean, false);
  cfg jsonb := crm_private.lead_cfg('retry'); maxa int; gaps jsonb; att int := 0; due timestamptz; inv text; disp text; outc text;
  a record; sd record; ws jsonb := '{}'; closing boolean := false; v_phone10 text;
BEGIN
  IF r NOT IN ('talked', 'no_answer', 'busy', 'later', 'wrong_number', 'not_enquired') THEN
    RAISE EXCEPTION 'Pick what happened on the call' USING ERRCODE = 'PT422'; END IF;
  IF r = 'not_enquired' AND fam THEN r := 'talked'; note := concat_ws(' · ', 'Form filled by a family member or friend', note); END IF;
  inv := CASE r WHEN 'wrong_number' THEN 'wrong_number' WHEN 'not_enquired' THEN 'not_enquired' END;
  IF r = 'talked' AND coalesce(ans, '') NOT IN ('interested', 'not_interested', 'thinking') THEN RAISE EXCEPTION 'Pick their answer' USING ERRCODE = 'PT422'; END IF;
  IF ans = 'not_interested' AND reason IS NULL THEN RAISE EXCEPTION 'Pick why they are not interested' USING ERRCODE = 'PT422'; END IF;
  IF (r = 'later' OR ans = 'thinking') AND nullif(p_data->'next'->>'at', '') IS NULL THEN RAISE EXCEPTION 'Pick when to call back' USING ERRCODE = 'PT422'; END IF;
  IF inv IS NOT NULL AND NOT crm_private.can_mark_invalid() THEN
    RAISE EXCEPTION 'Marking a lead invalid needs permission from Admin' USING ERRCODE = 'PT403'; END IF;
  maxa := least(greatest(coalesce((cfg->>'max_attempts')::int, 3), 1), 10);
  gaps := coalesce(cfg->'gaps_hours', '[2, 24]');

  IF p_kind = 'lead' THEN
    disp := CASE WHEN inv = 'wrong_number' THEN 'Wrong number' WHEN inv = 'not_enquired' THEN 'Not enquired'
                 WHEN r IN ('no_answer', 'busy') THEN 'Not reachable' WHEN r = 'later' THEN 'Callback'
                 WHEN ans = 'interested' THEN 'Interested' WHEN ans = 'not_interested' THEN 'Not interested' ELSE 'Callback' END;
    PERFORM public.api_lead_contact(p_id, jsonb_build_object('disposition', disp, 'channel', 'phone', 'interest_track', CASE lower(course) WHEN 'cpl' THEN 'CPL' WHEN 'ppl' THEN 'PPL' WHEN 'flying' THEN 'Flying' ELSE course END,
      'note', coalesce(note, CASE r WHEN 'busy' THEN 'Busy / switched off' WHEN 'no_answer' THEN 'No answer' END,
                       CASE WHEN ans = 'not_interested' THEN 'Not interested: ' || reason END)));
    IF r IN ('no_answer', 'busy') THEN
      SELECT count(*) INTO att FROM public.contact_attempt ca WHERE ca.lead_id = p_id AND ca.disposition = 'Not reachable'
         AND ca.attempted_at > coalesce((SELECT max(c2.attempted_at) FROM public.contact_attempt c2 WHERE c2.lead_id = p_id AND c2.connected), '-infinity');
      IF att >= maxa THEN UPDATE public.lead SET parked = true WHERE id = p_id; closing := true;
      ELSE UPDATE public.lead SET parked = false WHERE id = p_id;
           due := now() + interval '1 hour' * coalesce((gaps->>(att - 1))::numeric, (gaps->>(jsonb_array_length(gaps) - 1))::numeric, 24); END IF;
    ELSIF inv IS NOT NULL THEN
      UPDATE public.lead SET status = 'Invalid', closed = true, parked = false, invalid_reason = inv WHERE id = p_id; closing := true;
    ELSE
      UPDATE public.lead SET parked = false, invalid_reason = NULL,
        closed = CASE WHEN closure_outcome IS NOT NULL THEN closed ELSE ans IS NOT DISTINCT FROM 'not_interested' END,
        lost_reason = CASE WHEN ans = 'not_interested' THEN reason ELSE lost_reason END WHERE id = p_id;
      closing := ans = 'not_interested';
    END IF;
    SELECT right(regexp_replace(coalesce(l.phone, ''), '\D', '', 'g'), 10) INTO v_phone10 FROM public.lead l WHERE l.id = p_id;
  ELSE
    SELECT * INTO a FROM public.ads_lead WHERE id = p_id FOR UPDATE;
    SELECT * INTO sd FROM public.ads_stage_def d WHERE d.pipeline = a.pipeline AND d.stage = a.stage;
    outc := CASE r WHEN 'talked' THEN 'connected' WHEN 'later' THEN 'callback_requested' WHEN 'no_answer' THEN 'no_answer'
                   WHEN 'busy' THEN 'busy' WHEN 'wrong_number' THEN 'wrong_number' ELSE 'connected' END;
    IF inv IS NULL THEN
      PERFORM public.api_ads_lead_log_contact(p_id, 'phone', outc, coalesce(note, CASE WHEN ans = 'not_interested' THEN 'Not interested: ' || reason END));
    ELSE
      -- an invalid lead is still a real Meta/Google lead id: it is reported as disqualified, so its contact status stays usable
      INSERT INTO public.ads_lead_contact (lead_id, employee_id, channel, outcome, note)
      VALUES (p_id, me, 'phone', outc, concat_ws(' · ', 'Invalid: ' || crm_private.invalid_label(inv), note));
      UPDATE public.ads_lead SET invalid_reason = inv, unreachable_at = NULL, first_response_at = coalesce(first_response_at, now()),
        last_interaction_at = now(), updated_at = now() WHERE id = p_id;
      IF NOT sd.is_terminal THEN
        PERFORM public.api_ads_lead_set_stage(p_id, 'lost', 'Invalid: ' || crm_private.invalid_label(inv), '{}'); END IF;
      closing := true;
    END IF;
    IF r IN ('no_answer', 'busy') THEN
      SELECT count(*) INTO att FROM public.ads_lead_contact c WHERE c.lead_id = p_id AND c.outcome IN ('no_answer', 'busy')
         AND c.at > coalesce((SELECT max(c2.at) FROM public.ads_lead_contact c2 WHERE c2.lead_id = p_id AND c2.outcome IN ('connected', 'callback_requested')), '-infinity');
      IF att >= maxa THEN UPDATE public.ads_lead SET unreachable_at = now() WHERE id = p_id; closing := true;
      ELSE UPDATE public.ads_lead SET unreachable_at = NULL WHERE id = p_id;
           due := now() + interval '1 hour' * coalesce((gaps->>(att - 1))::numeric, (gaps->>(jsonb_array_length(gaps) - 1))::numeric, 24); END IF;
    ELSIF inv IS NULL THEN
      UPDATE public.ads_lead SET unreachable_at = NULL, invalid_reason = NULL,
        lost_reason = CASE WHEN ans = 'not_interested' THEN reason ELSE lost_reason END,
        course_interest = CASE WHEN ans = 'interested' AND course IS NOT NULL
          THEN CASE lower(course) WHEN 'cpl' THEN 'CPL' WHEN 'ppl' THEN 'PPL' WHEN 'flying' THEN 'Flying training' ELSE course END ELSE course_interest END WHERE id = p_id;
      SELECT * INTO a FROM public.ads_lead WHERE id = p_id;
      SELECT * INTO sd FROM public.ads_stage_def d WHERE d.pipeline = a.pipeline AND d.stage = a.stage;
      IF NOT sd.is_terminal THEN
        IF ans = 'not_interested' THEN
          PERFORM public.api_ads_lead_set_stage(p_id, 'lost', 'Not interested: ' || reason, '{}'); closing := true;
        ELSIF ans = 'interested' AND sd.ord < 30 AND EXISTS (SELECT 1 FROM public.ads_stage_def d WHERE d.pipeline = a.pipeline AND d.stage = 'interested') THEN
          PERFORM public.api_ads_lead_set_stage(p_id, 'interested', concat_ws(' · ', 'Interested', course), '{}');
        ELSIF a.stage = 'lead_created' AND NOT a.quarantined THEN
          PERFORM public.api_ads_lead_set_stage(p_id, 'contacted', 'Call logged', '{}');
        END IF;
      END IF;
    END IF;
    SELECT right(regexp_replace(coalesce(l.phone_e164, ''), '\D', '', 'g'), 10) INTO v_phone10 FROM public.ads_lead l WHERE l.id = p_id;
  END IF;

  -- next call: the one they asked for, else the retry plan; a closed lead keeps no open call
  IF closing THEN
    UPDATE public.task t SET status = 'done', completed_at = now() FROM public.followup f
     WHERE f.task_id = t.id AND NOT coalesce(f.done, false) AND t.status IN ('pending', 'in_progress')
       AND CASE WHEN p_kind = 'lead' THEN f.lead_id = p_id ELSE f.ads_lead_id = p_id END;
    UPDATE public.followup SET done = true, completed_at = now()
     WHERE NOT coalesce(done, false) AND CASE WHEN p_kind = 'lead' THEN lead_id = p_id ELSE ads_lead_id = p_id END;
  ELSIF nullif(p_data->'next'->>'at', '') IS NOT NULL THEN
    ws := ws || jsonb_build_object('followup', jsonb_build_object('at', p_data->'next'->>'at', 'has_time', coalesce((p_data->'next'->>'has_time')::boolean, true),
                                    'reason', coalesce(nullif(p_data->'next'->>'reason', ''), CASE WHEN r = 'later' THEN 'They asked for a call back' ELSE 'Follow-up' END)));
  ELSIF due IS NOT NULL THEN
    ws := ws || jsonb_build_object('followup', jsonb_build_object('at', to_char(due AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM-DD"T"HH24:MI:SS"+05:30"'), 'has_time', true,
                                    'reason', format('Try again: call %s of %s', att + 1, maxa)));
  END IF;
  IF jsonb_typeof(p_data->'demo') = 'object' THEN ws := ws || jsonb_build_object('demo', p_data->'demo'); END IF;
  IF jsonb_typeof(p_data->'profile') = 'object' THEN ws := ws || jsonb_build_object('profile', p_data->'profile'); END IF;
  IF ws <> '{}' THEN PERFORM public.api_lead_ws_save(p_kind, p_id, ws); END IF;

  -- an invalid number gets no more automatic WhatsApp messages
  IF inv IS NOT NULL AND to_regclass('public.wa_contact') IS NOT NULL AND length(coalesce(v_phone10, '')) = 10 THEN
    UPDATE public.wa_contact SET opted_out = true, opted_out_at = now(), opt_out_reason = 'Lead marked invalid: ' || crm_private.invalid_label(inv), updated_at = now()
     WHERE phone10 = v_phone10 AND NOT opted_out;
  END IF;
  INSERT INTO public.audit_log (actor, action, entity, payload)
  VALUES (me, 'lead_outcome', p_kind, jsonb_build_object('id', p_id, 'result', r, 'answer', ans, 'reason', reason, 'invalid', inv, 'attempt', att));
  RETURN public.api_lead_outcome_state(p_kind, p_id);
END $$;

-- Admin: the retry plan and who may mark leads invalid.
CREATE OR REPLACE FUNCTION public.api_lead_settings() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.require_sales_or_admin('Only Sales or Admin can work on leads');
  RETURN jsonb_build_object('retry', crm_private.lead_cfg('retry'), 'invalid_markers', coalesce(crm_private.lead_cfg('invalid_markers'), '[]'),
    'is_admin', crm_private.is_admin(), 'can_invalid', crm_private.can_mark_invalid(),
    'people', CASE WHEN crm_private.is_admin() THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'name', e.name, 'department', e.department) ORDER BY e.name), '[]')
                    FROM public.employee e WHERE e.active AND e.department::text IN ('Admin', 'Sales')) END);
END $$;

CREATE OR REPLACE FUNCTION public.api_lead_settings_save(p_data jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r jsonb := p_data->'retry'; m jsonb := p_data->'invalid_markers'; n int; g jsonb;
BEGIN
  IF NOT crm_private.is_admin() THEN RAISE EXCEPTION 'Only Admin can change lead settings' USING ERRCODE = 'PT403'; END IF;
  IF jsonb_typeof(r) = 'object' THEN
    n := (r->>'max_attempts')::int; g := r->'gaps_hours';
    IF n IS NULL OR n < 1 OR n > 10 THEN RAISE EXCEPTION 'Tries: 1 to 10' USING ERRCODE = 'PT422'; END IF;
    IF jsonb_typeof(g) <> 'array' OR jsonb_array_length(g) <> n - 1
       OR EXISTS (SELECT 1 FROM jsonb_array_elements(g) x WHERE jsonb_typeof(x) <> 'number' OR x::text::numeric < 0.25 OR x::text::numeric > 720) THEN
      RAISE EXCEPTION 'Give a wait between each try (15 minutes to 30 days)' USING ERRCODE = 'PT422'; END IF;
    INSERT INTO public.lead_setting (key, value, updated_at, updated_by) VALUES ('retry', jsonb_build_object('max_attempts', n, 'gaps_hours', g), now(), crm_private.current_employee_id())
    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now(), updated_by = EXCLUDED.updated_by;
  END IF;
  IF jsonb_typeof(m) = 'array' THEN
    IF EXISTS (SELECT 1 FROM jsonb_array_elements_text(m) x WHERE NOT EXISTS (SELECT 1 FROM public.employee e WHERE e.id::text = x AND e.active)) THEN
      RAISE EXCEPTION 'Only active team members can be given this permission' USING ERRCODE = 'PT422'; END IF;
    INSERT INTO public.lead_setting (key, value, updated_at, updated_by) VALUES ('invalid_markers', (SELECT coalesce(jsonb_agg(DISTINCT x), '[]') FROM jsonb_array_elements_text(m) x), now(), crm_private.current_employee_id())
    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now(), updated_by = EXCLUDED.updated_by;
  END IF;
  INSERT INTO public.audit_log (actor, action, entity, payload) VALUES (crm_private.current_employee_id(), 'lead_settings_saved', 'lead', p_data);
  RETURN public.api_lead_settings();
END $$;

-- api_leads also returns why a lead was lost or is invalid
DO $$
DECLARE d text := pg_get_functiondef('public.api_leads()'::regprocedure);
BEGIN
  IF d NOT LIKE '%''invalid_reason''%' THEN
    IF position('''closed'', coalesce(l.closed, false),' IN d) = 0 THEN RAISE EXCEPTION 'migration 151: api_leads changed'; END IF;
    d := replace(d, '''closed'', coalesce(l.closed, false),', '''closed'', coalesce(l.closed, false), ''invalid_reason'', l.invalid_reason, ''lost_reason'', l.lost_reason,');
    EXECUTE d;
  END IF;
END $$;

-- ---------------------------------------------------------------- a new enquiry reopens an Invalid or Unreachable lead
CREATE OR REPLACE FUNCTION crm_private.lead_reopen(p_id uuid, p_why text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  UPDATE public.lead SET status = 'new', closed = false, parked = false, invalid_reason = NULL,
         last_note = left(p_why, 500)
   WHERE id = p_id AND (status = 'Invalid' OR invalid_reason IS NOT NULL OR coalesce(parked, false)) AND closure_outcome IS NULL $$;

CREATE OR REPLACE FUNCTION crm_private.ingest_website_lead(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE raw_phone text := left(btrim(coalesce(p->>'phone', '')), 30); key text; ex uuid; lid uuid;
BEGIN
  IF jsonb_typeof(p) IS DISTINCT FROM 'object' THEN RETURN jsonb_build_object('error', 'Expected a JSON object'); END IF;
  IF length(regexp_replace(raw_phone, '\D', '', 'g')) NOT BETWEEN 7 AND 15 THEN
    RETURN jsonb_build_object('error', 'A valid phone number is required');
  END IF;
  key := crm_private.norm_phone(raw_phone);
  PERFORM pg_advisory_xact_lock(hashtext('lead|' || key));      -- two identical submits at once -> one lead
  SELECT l.id INTO ex FROM public.lead l WHERE l.dedup_key = key;
  IF FOUND THEN
    PERFORM crm_private.lead_reopen(ex, 'Enquired again on the website');
    RETURN jsonb_build_object('status', 'duplicate', 'lead_id', ex);
  END IF;
  INSERT INTO public.lead (name, phone, email, address, course_interest, utm_source, utm_medium, utm_campaign, status, dedup_key)
  VALUES (left(btrim(p->>'name'), 120), raw_phone, left(btrim(p->>'email'), 200), left(btrim(p->>'address'), 500),
          left(btrim(p->>'course_interest'), 120), left(btrim(p->>'utm_source'), 200), left(btrim(p->>'utm_medium'), 200),
          left(btrim(p->>'utm_campaign'), 200), 'new', key)
  RETURNING id INTO lid;
  INSERT INTO public.audit_log (action, entity, payload)
  VALUES ('create', 'lead', jsonb_build_object('lead_id', lid, 'source', 'website'));
  RETURN jsonb_build_object('status', 'created', 'lead_id', lid);
END $$;

DO $$
DECLARE d text := pg_get_functiondef('crm_private.jd_ingest(text, jsonb)'::regprocedure);
BEGIN
  IF d NOT LIKE '%lead_reopen%' THEN
    IF position('lid := ex; st := ''repeat'';' IN d) = 0 THEN RAISE EXCEPTION 'migration 151: jd_ingest changed'; END IF;
    d := replace(d, 'lid := ex; st := ''repeat'';', 'PERFORM crm_private.lead_reopen(ex, ''Enquired again on JustDial''); lid := ex; st := ''repeat'';');
    EXECUTE d;
  END IF;
END $$;

-- ---------------------------------------------------------------- ads: Meta hears "disqualified", Google skips invalid leads
UPDATE public.ads_meta_event_map SET enabled = true, meta_event_name = 'disqualified'
 WHERE source = 'instant_form' AND stage = 'lost';

-- Same as before (migration 099 and later), plus: an invalid lead is not a valid or qualified ad enquiry.
CREATE OR REPLACE FUNCTION crm_private.ads_ad_leads() RETURNS TABLE (lead_id uuid, campaign_id uuid, account_id uuid, client_id uuid, platform text,
  created_at timestamptz, stage text, valid boolean, qualified boolean, customer boolean, touch jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT l.id, c.id, coalesce(c.account_id, a2.id), coalesce(c.client_id, a2.client_id), coalesce(c.platform, a2.platform),
         l.created_at, l.stage,
         l.contact_status <> 'wrong_number' AND l.invalid_reason IS NULL,
         l.contact_status <> 'wrong_number' AND l.invalid_reason IS NULL AND sd.ord >= 40 AND l.stage <> 'lost',
         sd.is_customer, tt.t
    FROM public.ads_lead l
    JOIN public.ads_stage_def sd ON sd.pipeline = l.pipeline AND sd.stage = l.stage
    CROSS JOIN LATERAL (SELECT CASE
        WHEN crm_private.ads_touch_platform(l.first_touch) IS NOT NULL THEN l.first_touch
        WHEN crm_private.ads_touch_platform(l.last_non_direct) IS NOT NULL THEN l.last_non_direct
        WHEN crm_private.ads_touch_platform(l.last_touch) IS NOT NULL THEN l.last_touch END AS t) tt
    LEFT JOIN LATERAL (
      SELECT c0.id, c0.account_id, a0.client_id, a0.platform
        FROM public.ads_campaigns c0 JOIN public.ads_accounts a0 ON a0.id = c0.account_id
       WHERE c0.external_id = crm_private.ads_touch_num(tt.t, 'gad_campaignid', 'utm_campaignid', 'campaignid')
         AND a0.platform = crm_private.ads_touch_platform(tt.t)
       ORDER BY c0.created_at LIMIT 1) c ON true
    LEFT JOIN LATERAL (
      SELECT a0.id, a0.client_id, a0.platform
        FROM public.ads_accounts a0 JOIN public.ads_clients cl0 ON cl0.id = a0.client_id
       WHERE c.id IS NULL AND a0.platform = crm_private.ads_touch_platform(tt.t)
       ORDER BY coalesce(position(tt.t->>'site' IN lower(cl0.website)) > 0, false) DESC, a0.created_at LIMIT 1) a2 ON true
   WHERE l.deleted_at IS NULL AND NOT l.quarantined AND tt.t IS NOT NULL AND (c.id IS NOT NULL OR a2.id IS NOT NULL)
$$;

-- ---------------------------------------------------------------- what the AI ad agents learn from the calls (no personal data)
CREATE OR REPLACE FUNCTION crm_private.lead_quality_summary(p_days int DEFAULT 30) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  WITH ad AS (SELECT * FROM crm_private.ads_ad_leads()),
  x AS (
    SELECT l.id, l.stage, l.invalid_reason, l.lost_reason, l.unreachable_at, sd.ord, sd.is_customer,
           coalesce(ma.platform, ad.platform, 'unknown') AS platform,
           coalesce(ma.campaign, gc.name, '(unknown campaign)') AS campaign, ma.ad_name, ma.form
      FROM public.ads_lead l
      JOIN public.ads_stage_def sd ON sd.pipeline = l.pipeline AND sd.stage = l.stage
      LEFT JOIN LATERAL (SELECT 'meta' AS platform, coalesce(a.campaign_name, a.campaign_id) AS campaign, coalesce(a.ad_name, a.ad_id) AS ad_name,
                                coalesce(a.form_name, a.form_id) AS form
                           FROM public.ads_meta_lead_archive a WHERE a.ads_lead_id = l.id ORDER BY a.id LIMIT 1) ma ON true
      LEFT JOIN ad ON ad.lead_id = l.id
      LEFT JOIN public.ads_campaigns gc ON gc.id = ad.campaign_id
     WHERE l.deleted_at IS NULL AND l.created_at > now() - make_interval(days => p_days)),
  o AS (
    SELECT coalesce(nullif(l.utm_source, ''), 'website') AS source, coalesce(nullif(l.utm_campaign, ''), '(none)') AS campaign,
           l.status, l.invalid_reason, l.lost_reason, coalesce(l.parked, false) AS parked
      FROM public.lead l WHERE l.created_at > now() - make_interval(days => p_days))
  SELECT jsonb_build_object(
    'about', format('Results of the team''s calls to leads from the last %s days. invalid = the person says they never enquired, or a wrong number; not_interested comes with the reason they gave; unreachable = no answer after every retry; qualified = checked eligible or further. Use it to judge which campaigns, ads and forms bring real enquiries.', p_days),
    'by_campaign', (SELECT coalesce(jsonb_agg(jsonb_build_object('platform', platform, 'campaign', campaign, 'leads', n, 'invalid', inv, 'invalid_pct', round(100.0 * inv / n),
                      'not_interested', ni, 'unreachable', un, 'qualified', q, 'reasons', rs) ORDER BY n DESC), '[]') FROM (
        SELECT platform, campaign, count(*) n, count(*) FILTER (WHERE invalid_reason IS NOT NULL) inv,
               count(*) FILTER (WHERE stage = 'lost' AND invalid_reason IS NULL) ni, count(*) FILTER (WHERE unreachable_at IS NOT NULL) un,
               count(*) FILTER (WHERE ord >= 40 AND stage <> 'lost' AND invalid_reason IS NULL) q,
               (SELECT jsonb_object_agg(r, c) FROM (SELECT x2.lost_reason r, count(*) c FROM x x2 WHERE x2.platform = x.platform AND x2.campaign = x.campaign
                    AND x2.lost_reason IS NOT NULL GROUP BY 1) z) rs
          FROM x GROUP BY platform, campaign) s),
    'by_meta_ad', (SELECT coalesce(jsonb_agg(jsonb_build_object('ad', ad_name, 'form', form, 'leads', n, 'invalid', inv, 'not_interested', ni, 'qualified', q) ORDER BY n DESC), '[]') FROM (
        SELECT ad_name, form, count(*) n, count(*) FILTER (WHERE invalid_reason IS NOT NULL) inv,
               count(*) FILTER (WHERE stage = 'lost' AND invalid_reason IS NULL) ni,
               count(*) FILTER (WHERE ord >= 40 AND stage <> 'lost' AND invalid_reason IS NULL) q
          FROM x WHERE platform = 'meta' GROUP BY ad_name, form) s),
    'website_and_other_leads', (SELECT coalesce(jsonb_agg(jsonb_build_object('source', source, 'campaign', campaign, 'leads', n, 'invalid', inv,
                      'not_interested', ni, 'unreachable', un, 'interested', it, 'reasons', rs) ORDER BY n DESC), '[]') FROM (
        SELECT source, campaign, count(*) n, count(*) FILTER (WHERE invalid_reason IS NOT NULL OR status IN ('Invalid', 'Wrong number', 'Not enquired')) inv,
               count(*) FILTER (WHERE status = 'Not interested') ni, count(*) FILTER (WHERE parked) un, count(*) FILTER (WHERE status = 'Interested') it,
               (SELECT jsonb_object_agg(r, c) FROM (SELECT o2.lost_reason r, count(*) c FROM o o2 WHERE o2.source = o.source AND o2.campaign = o.campaign
                    AND o2.lost_reason IS NOT NULL GROUP BY 1) z) rs
          FROM o GROUP BY source, campaign) s))
$$;

DO $$
BEGIN
  IF to_regprocedure('crm_private.ads_agent_context_v150(public.ads_agent_runs)') IS NULL THEN
    ALTER FUNCTION crm_private.ads_agent_context(public.ads_agent_runs) RENAME TO ads_agent_context_v150;
  END IF;
  IF to_regprocedure('crm_private.ads_meta_agent_ctx_v150(public.ads_agent_runs)') IS NULL THEN
    ALTER FUNCTION crm_private.ads_meta_agent_ctx(public.ads_agent_runs) RENAME TO ads_meta_agent_ctx_v150;
  END IF;
END $$;
CREATE OR REPLACE FUNCTION crm_private.ads_agent_context(p_run public.ads_agent_runs) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT crm_private.ads_agent_context_v150(p_run) || jsonb_build_object('lead_quality', crm_private.lead_quality_summary(30)) $$;
CREATE OR REPLACE FUNCTION crm_private.ads_meta_agent_ctx(p_run public.ads_agent_runs) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE o jsonb := crm_private.ads_meta_agent_ctx_v150(p_run);
BEGIN
  IF o IS NULL THEN RETURN o; END IF;
  RETURN o || jsonb_build_object('lead_quality', crm_private.lead_quality_summary(30));
END $$;

-- ---------------------------------------------------------------- privileges
REVOKE ALL ON FUNCTION crm_private.lead_cfg(text), crm_private.can_mark_invalid(), crm_private.lead_reopen(uuid, text),
  crm_private.lead_quality_summary(int), crm_private.ads_agent_context(public.ads_agent_runs), crm_private.ads_meta_agent_ctx(public.ads_agent_runs) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.api_lead_outcome(text, uuid, jsonb), public.api_lead_outcome_state(text, uuid), public.api_lead_settings(),
  public.api_lead_settings_save(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.api_lead_outcome(text, uuid, jsonb), public.api_lead_outcome_state(text, uuid), public.api_lead_settings(),
  public.api_lead_settings_save(jsonb) TO authenticated;
