-- 152: one Leads list for every source, a status line on every card, and Today on Home.
--  * api_leads_hub(): website, JustDial, walk-in, Book My Charter, Meta and Google leads in one list, each with its
--    status now (same rules as api_lead_outcome_state, migration 151), its next call or demo, and a bucket for the
--    status chips (tocall, followups, interested, unreachable, closed, invalid, quarantine).
--  * api_leads_today(): adds tomorrow's demos (shown a day early) and a section per item: overdue, today, tomorrow.
--  * demo_class.confirmed_at + api_demo_confirm(): "Confirm" on a tomorrow demo.

ALTER TABLE public.demo_class ADD COLUMN IF NOT EXISTS confirmed_at timestamptz;

CREATE OR REPLACE FUNCTION public.api_leads_hub() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE sales boolean := crm_private.is_sales_or_admin(); ads boolean := crm_private.ads_can_view();
        cfg jsonb := crm_private.lead_cfg('retry'); maxa int;
BEGIN
  PERFORM crm_private.require_employee();
  IF NOT sales AND NOT ads THEN RAISE EXCEPTION 'Only Sales or Admin can see leads' USING ERRCODE = 'PT403'; END IF;
  maxa := least(greatest(coalesce((cfg->>'max_attempts')::int, 3), 1), 10);
  RETURN jsonb_build_object('max_attempts', maxa, 'can_invalid', crm_private.can_mark_invalid(), 'rows', coalesce((
    SELECT jsonb_agg(r ORDER BY r.created_at DESC) FROM (
      -- website, JustDial, walk-in, Book My Charter
      SELECT 'lead' AS kind, l.id, l.name, l.phone, nullif(btrim(l.address), '') AS city,
             CASE WHEN l.utm_source ILIKE 'justdial%' THEN 'justdial' WHEN l.utm_source ILIKE 'walk%' THEN 'walkin' ELSE 'website' END AS source,
             coalesce(nullif(l.utm_source, ''), 'Website') AS source_label, coalesce(l.segment, 'aviation') AS segment,
             st.state, CASE WHEN st.state = 'interested' THEN coalesce('Interested · ' || nullif(l.interest_track, ''), 'Interested') END AS label,
             att.n AS attempts, nf.due_date AS next_at, nf.has_time AS next_has_time, nf.reason AS next_reason,
             dm.scheduled_at AS demo_at, dm.has_time AS demo_has_time, dm.mode AS demo_mode,
             l.lost_reason, coalesce(l.invalid_reason, CASE l.status WHEN 'Wrong number' THEN 'wrong_number' WHEN 'Not enquired' THEN 'not_enquired' END) AS invalid_reason,
             e.name AS owner, l.assigned_to AS owner_id, l.created_at, l.first_contacted_at,
             coalesce(nullif(l.interest_track, ''), l.course_interest) AS course, l.last_note, NULL::text AS stage, NULL::text AS pipeline,
             l.closure_outcome::text AS closure, false AS quarantined,
             CASE st.state WHEN 'invalid' THEN 'invalid' WHEN 'customer' THEN 'closed' WHEN 'not_interested' THEN 'closed'
                  WHEN 'unreachable' THEN 'unreachable' WHEN 'interested' THEN 'interested'
                  WHEN 'callback' THEN 'followups' ELSE 'tocall' END AS bucket
        FROM public.lead l
        LEFT JOIN public.employee e ON e.id = l.assigned_to
        CROSS JOIN LATERAL (SELECT count(*)::int AS n FROM public.contact_attempt ca WHERE ca.lead_id = l.id AND ca.disposition = 'Not reachable'
             AND ca.attempted_at > coalesce((SELECT max(c2.attempted_at) FROM public.contact_attempt c2 WHERE c2.lead_id = l.id AND c2.connected), '-infinity')) att
        LEFT JOIN LATERAL (SELECT f.due_date, f.has_time, f.reason FROM public.followup f WHERE f.lead_id = l.id AND NOT coalesce(f.done, false) ORDER BY f.due_date LIMIT 1) nf ON true
        LEFT JOIN LATERAL (SELECT d.scheduled_at, d.has_time, d.mode FROM public.demo_class d WHERE d.lead_id = l.id AND d.status = 'scheduled' ORDER BY d.scheduled_at LIMIT 1) dm ON true
        CROSS JOIN LATERAL (SELECT CASE
             WHEN l.invalid_reason IS NOT NULL OR l.status IN ('Invalid', 'Wrong number', 'Not enquired') THEN 'invalid'
             WHEN l.closure_outcome::text IN ('admission_completed', 'booking_confirmed') THEN 'customer'
             WHEN l.status = 'Not interested' OR l.closure_outcome IS NOT NULL THEN 'not_interested'
             WHEN coalesce(l.parked, false) THEN 'unreachable'
             WHEN l.status = 'Not reachable' THEN 'not_reachable'
             WHEN l.status = 'Callback' THEN 'callback'
             WHEN l.status IN ('Interested', 'Connected') THEN 'interested'
             WHEN l.first_contacted_at IS NOT NULL AND nf.due_date IS NOT NULL THEN 'callback'
             WHEN l.first_contacted_at IS NOT NULL THEN 'contacted'
             ELSE 'new' END AS state) st
       WHERE sales
      UNION ALL
      -- Meta and Google
      SELECT 'ads', a.id, a.name, a.phone_e164,
             (SELECT x->>'a' FROM jsonb_array_elements(coalesce(crm_private.ads_meta_lead_answers(a.id), '[]')) x WHERE lower(x->>'q') = 'city' LIMIT 1),
             CASE WHEN 'google' = ANY (crm_private.ads_lead_platforms(a)) AND NOT ('meta' = ANY (crm_private.ads_lead_platforms(a))) THEN 'google' ELSE 'meta' END,
             CASE WHEN a.first_touch->>'meta_source' = 'instant_form' THEN 'Meta form' WHEN a.first_touch->>'meta_source' = 'ctwa' THEN 'WhatsApp ad'
                  WHEN 'google' = ANY (crm_private.ads_lead_platforms(a)) AND NOT ('meta' = ANY (crm_private.ads_lead_platforms(a))) THEN 'Google ad' ELSE 'Meta ad' END,
             CASE a.pipeline WHEN 'charter' THEN 'charter' ELSE 'aviation' END,
             st.state, CASE WHEN st.state IN ('interested', 'customer') THEN sd.label END,
             att.n, nf.due_date, nf.has_time, nf.reason, dm.scheduled_at, dm.has_time, dm.mode,
             a.lost_reason, a.invalid_reason, e.name, a.owner_employee_id, a.created_at, a.first_response_at,
             a.course_interest, NULL::text, a.stage, a.pipeline, NULL::text, a.quarantined,
             CASE WHEN a.quarantined THEN 'quarantine' ELSE CASE st.state WHEN 'invalid' THEN 'invalid' WHEN 'customer' THEN 'closed' WHEN 'not_interested' THEN 'closed'
                  WHEN 'unreachable' THEN 'unreachable' WHEN 'interested' THEN 'interested' WHEN 'callback' THEN 'followups'
                  WHEN 'contacted' THEN CASE WHEN nf.due_date IS NOT NULL THEN 'followups' ELSE 'tocall' END ELSE 'tocall' END END
        FROM public.ads_lead a
        JOIN public.ads_stage_def sd ON sd.pipeline = a.pipeline AND sd.stage = a.stage
        LEFT JOIN public.employee e ON e.id = a.owner_employee_id
        CROSS JOIN LATERAL (SELECT count(*)::int AS n FROM public.ads_lead_contact c WHERE c.lead_id = a.id AND c.outcome IN ('no_answer', 'busy')
             AND c.at > coalesce((SELECT max(c2.at) FROM public.ads_lead_contact c2 WHERE c2.lead_id = a.id AND c2.outcome IN ('connected', 'callback_requested')), '-infinity')) att
        LEFT JOIN LATERAL (SELECT f.due_date, f.has_time, f.reason FROM public.followup f WHERE f.ads_lead_id = a.id AND NOT coalesce(f.done, false) ORDER BY f.due_date LIMIT 1) nf ON true
        LEFT JOIN LATERAL (SELECT d.scheduled_at, d.has_time, d.mode FROM public.demo_class d WHERE d.ads_lead_id = a.id AND d.status = 'scheduled' ORDER BY d.scheduled_at LIMIT 1) dm ON true
        CROSS JOIN LATERAL (SELECT CASE
             WHEN a.invalid_reason IS NOT NULL THEN 'invalid'
             WHEN sd.is_customer THEN 'customer'
             WHEN a.stage = 'lost' THEN 'not_interested'
             WHEN a.unreachable_at IS NOT NULL THEN 'unreachable'
             WHEN sd.ord >= 30 THEN 'interested'
             WHEN att.n > 0 THEN 'not_reachable'
             WHEN nf.due_date IS NOT NULL AND a.stage <> 'lead_created' THEN 'callback'
             WHEN a.contact_status = 'unreachable' THEN 'not_reachable'
             WHEN a.stage = 'contacted' THEN 'contacted'
             ELSE 'new' END AS state) st
       WHERE ads AND a.deleted_at IS NULL AND a.anonymised_at IS NULL
       LIMIT 3000) r), '[]'));
END $$;

-- Today: overdue + today's calls and demos, and tomorrow's demos (a day early), for everyone who works leads.
CREATE OR REPLACE FUNCTION public.api_leads_today() RETURNS json
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE sales boolean := crm_private.is_sales_or_admin(); ads boolean := crm_private.ads_can_view();
        eod timestamptz := ((now() AT TIME ZONE 'Asia/Kolkata')::date + 1)::timestamp AT TIME ZONE 'Asia/Kolkata';
        sod timestamptz := ((now() AT TIME ZONE 'Asia/Kolkata')::date)::timestamp AT TIME ZONE 'Asia/Kolkata';
BEGIN
  PERFORM crm_private.require_employee();
  RETURN coalesce((SELECT json_agg(x ORDER BY x.at) FROM (
    SELECT 'call' AS type, f.id, CASE WHEN f.lead_id IS NOT NULL THEN 'lead' ELSE 'ads' END AS kind,
           coalesce(f.lead_id, f.ads_lead_id) AS lead_id, coalesce(l.name, a.name) AS name, coalesce(l.phone, a.phone_e164) AS phone,
           f.due_date AS at, f.has_time, f.reason AS detail, NULL::text AS mode, NULL::text AS meet_link,
           f.due_date < sod AS overdue, CASE WHEN f.due_date < sod THEN 'overdue' ELSE 'today' END AS section, NULL::timestamptz AS confirmed_at,
           e.name AS owner, CASE WHEN f.lead_id IS NOT NULL THEN coalesce(l.segment, 'aviation') WHEN a.pipeline = 'charter' THEN 'charter' ELSE 'aviation' END AS segment,
           CASE WHEN f.lead_id IS NOT NULL THEN CASE WHEN l.utm_source ILIKE 'justdial%' THEN 'JustDial' ELSE 'Website' END
                WHEN 'google' = ANY (crm_private.ads_lead_platforms(a)) AND NOT ('meta' = ANY (crm_private.ads_lead_platforms(a))) THEN 'Google' ELSE 'Meta' END AS source
      FROM public.followup f
 LEFT JOIN public.lead l ON l.id = f.lead_id
 LEFT JOIN public.ads_lead a ON a.id = f.ads_lead_id AND a.deleted_at IS NULL
 LEFT JOIN public.employee e ON e.id = coalesce(l.assigned_to, a.owner_employee_id)
     WHERE NOT coalesce(f.done, false) AND f.due_date < eod
       AND ((f.lead_id IS NOT NULL AND sales AND NOT coalesce(l.closed, false)) OR (a.id IS NOT NULL AND ads))
    UNION ALL
    SELECT 'demo', d.id, CASE WHEN d.lead_id IS NOT NULL THEN 'lead' ELSE 'ads' END, coalesce(d.lead_id, d.ads_lead_id),
           coalesce(l.name, a.name), coalesce(l.phone, a.phone_e164), d.scheduled_at, d.has_time,
           coalesce(d.place, d.note), d.mode, d.meet_link, d.scheduled_at < sod,
           CASE WHEN d.scheduled_at < sod THEN 'overdue' WHEN d.scheduled_at < eod THEN 'today' ELSE 'tomorrow' END, d.confirmed_at, e.name,
           CASE WHEN d.lead_id IS NOT NULL THEN coalesce(l.segment, 'aviation') WHEN a.pipeline = 'charter' THEN 'charter' ELSE 'aviation' END,
           CASE WHEN d.lead_id IS NOT NULL THEN CASE WHEN l.utm_source ILIKE 'justdial%' THEN 'JustDial' ELSE 'Website' END
                WHEN 'google' = ANY (crm_private.ads_lead_platforms(a)) AND NOT ('meta' = ANY (crm_private.ads_lead_platforms(a))) THEN 'Google' ELSE 'Meta' END
      FROM public.demo_class d
 LEFT JOIN public.lead l ON l.id = d.lead_id
 LEFT JOIN public.ads_lead a ON a.id = d.ads_lead_id AND a.deleted_at IS NULL
 LEFT JOIN public.employee e ON e.id = coalesce(l.assigned_to, a.owner_employee_id)
     WHERE d.status = 'scheduled' AND d.scheduled_at < eod + interval '1 day' AND d.scheduled_at >= sod - interval '7 days'
       AND ((d.lead_id IS NOT NULL AND sales) OR (a.id IS NOT NULL AND ads))) x), '[]');
END $$;

CREATE OR REPLACE FUNCTION public.api_demo_confirm(p_id uuid, p_confirmed boolean DEFAULT true) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE d record;
BEGIN
  SELECT * INTO d FROM public.demo_class WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Demo not found' USING ERRCODE = 'PT404'; END IF;
  PERFORM crm_private.lw_access(CASE WHEN d.lead_id IS NOT NULL THEN 'lead' ELSE 'ads' END, coalesce(d.lead_id, d.ads_lead_id), true);
  UPDATE public.demo_class SET confirmed_at = CASE WHEN p_confirmed THEN now() END, updated_at = now() WHERE id = p_id;
  INSERT INTO public.audit_log (actor, action, entity, payload)
  VALUES (crm_private.current_employee_id(), CASE WHEN p_confirmed THEN 'demo_confirmed' ELSE 'demo_unconfirmed' END, 'demo', jsonb_build_object('id', p_id));
  RETURN jsonb_build_object('id', p_id, 'confirmed', p_confirmed);
END $$;

REVOKE ALL ON FUNCTION public.api_leads_hub(), public.api_demo_confirm(uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.api_leads_hub(), public.api_demo_confirm(uuid, boolean) TO authenticated;
