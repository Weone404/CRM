-- 192 FlightBridge Inbox (plain-words version) for the Supabase browser backend (frontend/src/backend/flightbridge.js).
-- Raw rows only; the browser turns them into tags, snippets and bounce reasons (frontend/src/backend/flightbridgeInbox.js).
-- Needs 190 (seen_at / done_at). Safe to run more than once.

CREATE OR REPLACE FUNCTION public.api_fb_inbox_box(p_box text DEFAULT 'replies', p_risk text DEFAULT NULL,
                                                   p_unmatched boolean DEFAULT false, p_limit int DEFAULT 100)
RETURNS json LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE b text := CASE WHEN p_box IN ('replies', 'auto', 'bounces') THEN p_box ELSE 'replies' END;
BEGIN
  PERFORM crm_private.fb_member();
  RETURN coalesce((SELECT json_agg(x) FROM (
    SELECT m.id, m.thread_id, m.from_address, m.subject, left(m.body_text, 20000) AS body_text, m.occurred_at,
           m.match_method, m.is_bounce, m.is_auto_reply, m.is_unsubscribe, m.seen_at, m.done_at,
           k.intent, k.signals, k.injection, d.extracted_questions,
           o.id AS org_id, o.name AS org_name, o.country,
           a.id AS task_id, a.status AS task_status
      FROM flightbridge.email_message m
 LEFT JOIN flightbridge.ai_classification k ON k.message_id = m.id
 LEFT JOIN LATERAL (SELECT x.id, x.extracted_questions FROM flightbridge.ai_draft x
                     WHERE x.inbound_message_id = m.id ORDER BY x.created_at DESC LIMIT 1) d ON true
 LEFT JOIN LATERAL (SELECT t2.id, t2.status FROM flightbridge.approval_task t2
                     WHERE t2.draft_id = d.id ORDER BY t2.created_at DESC LIMIT 1) a ON true
      JOIN flightbridge.email_thread t ON t.id = m.thread_id
 LEFT JOIN flightbridge.organisation o ON o.id = t.org_id
     WHERE m.direction = 'inbound'
       AND CASE b WHEN 'replies' THEN NOT m.is_bounce AND NOT m.is_auto_reply
                  WHEN 'auto' THEN m.is_auto_reply AND NOT m.is_bounce
                  ELSE m.is_bounce END
       AND (p_risk IS NULL OR p_risk NOT IN ('GREEN', 'AMBER', 'RED') OR k.risk = p_risk)
       AND (NOT coalesce(p_unmatched, false) OR m.match_method = 'unmatched')
     ORDER BY CASE WHEN b = 'replies' THEN (m.done_at IS NOT NULL) END,
              CASE WHEN b = 'replies' THEN (m.seen_at IS NOT NULL) END,
              m.occurred_at DESC
     LIMIT greatest(1, least(coalesce(p_limit, 100), 300))) x), '[]');
END $$;

CREATE OR REPLACE FUNCTION public.api_fb_inbox_counts()
RETURNS json LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.fb_member();
  RETURN (SELECT json_build_object(
      'replies', count(*) FILTER (WHERE NOT is_bounce AND NOT is_auto_reply),
      'new',     count(*) FILTER (WHERE NOT is_bounce AND NOT is_auto_reply AND seen_at IS NULL AND done_at IS NULL),
      'auto',    count(*) FILTER (WHERE is_auto_reply AND NOT is_bounce),
      'bounces', count(*) FILTER (WHERE is_bounce))
    FROM flightbridge.email_message WHERE direction = 'inbound');
END $$;

-- One message plus the earlier messages of its conversation (oldest first, last 4). Opening it marks it as seen.
CREATE OR REPLACE FUNCTION public.api_fb_inbox_message(p_id text)
RETURNS json LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE eid uuid := crm_private.fb_member(); mid uuid; msg json; tid uuid; at timestamptz; was_seen boolean;
BEGIN
  BEGIN mid := p_id::uuid; EXCEPTION WHEN others THEN RAISE EXCEPTION 'Message not found' USING ERRCODE = 'PT404'; END;
  SELECT row_to_json(x), x.thread_id, x.occurred_at, x.seen_at IS NOT NULL INTO msg, tid, at, was_seen FROM (
    SELECT m.id, m.thread_id, m.from_address, m.subject, left(m.body_text, 20000) AS body_text, m.occurred_at,
           m.match_method, m.is_bounce, m.is_auto_reply, m.is_unsubscribe, m.seen_at, m.done_at,
           k.intent, k.signals, k.injection, d.extracted_questions,
           o.id AS org_id, o.name AS org_name, o.country,
           a.id AS task_id, a.status AS task_status
      FROM flightbridge.email_message m
 LEFT JOIN flightbridge.ai_classification k ON k.message_id = m.id
 LEFT JOIN LATERAL (SELECT x2.id, x2.extracted_questions FROM flightbridge.ai_draft x2
                     WHERE x2.inbound_message_id = m.id ORDER BY x2.created_at DESC LIMIT 1) d ON true
 LEFT JOIN LATERAL (SELECT t2.id, t2.status FROM flightbridge.approval_task t2
                     WHERE t2.draft_id = d.id ORDER BY t2.created_at DESC LIMIT 1) a ON true
      JOIN flightbridge.email_thread t ON t.id = m.thread_id
 LEFT JOIN flightbridge.organisation o ON o.id = t.org_id
     WHERE m.id = mid AND m.direction = 'inbound') x;
  IF msg IS NULL THEN RAISE EXCEPTION 'Message not found' USING ERRCODE = 'PT404'; END IF;
  IF NOT was_seen THEN
    UPDATE flightbridge.email_message SET seen_at = now(), seen_by = eid WHERE id = mid AND seen_at IS NULL;
  END IF;
  RETURN json_build_object('message', msg, 'was_seen', was_seen, 'earlier', coalesce((
    SELECT json_agg(e ORDER BY e.occurred_at) FROM (
      SELECT q.id, q.direction, q.from_address, q.subject, left(q.body_text, 20000) AS body_text, q.occurred_at
        FROM flightbridge.email_message q
       WHERE q.thread_id = tid AND q.occurred_at <= at AND q.id <> mid
       ORDER BY q.occurred_at DESC LIMIT 4) e), '[]'));
END $$;

CREATE OR REPLACE FUNCTION public.api_fb_inbox_done(p_id text, p_done boolean DEFAULT true)
RETURNS json LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE eid uuid := crm_private.fb_member(); mid uuid; d boolean := coalesce(p_done, true);
BEGIN
  BEGIN mid := p_id::uuid; EXCEPTION WHEN others THEN RAISE EXCEPTION 'Message not found' USING ERRCODE = 'PT404'; END;
  -- Done: mark done (and read). Move back to new: not done and unread again, so the Inbox badge counts it.
  UPDATE flightbridge.email_message
     SET done_at = CASE WHEN d THEN now() END, done_by = CASE WHEN d THEN eid END,
         seen_at = CASE WHEN d THEN coalesce(seen_at, now()) END,
         seen_by = CASE WHEN d THEN coalesce(seen_by, eid) END
   WHERE id = mid AND direction = 'inbound';
  IF NOT FOUND THEN RAISE EXCEPTION 'Message not found' USING ERRCODE = 'PT404'; END IF;
  PERFORM crm_private.fb_audit(eid, CASE WHEN d THEN 'inbox_done' ELSE 'inbox_reopen' END, 'email_message', mid::text, '{}'::jsonb);
  RETURN json_build_object('ok', true, 'done', d);
END $$;

REVOKE ALL ON FUNCTION public.api_fb_inbox_box(text, text, boolean, int) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.api_fb_inbox_counts() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.api_fb_inbox_message(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.api_fb_inbox_done(text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.api_fb_inbox_box(text, text, boolean, int) TO authenticated;
GRANT EXECUTE ON FUNCTION public.api_fb_inbox_counts() TO authenticated;
GRANT EXECUTE ON FUNCTION public.api_fb_inbox_message(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.api_fb_inbox_done(text, boolean) TO authenticated;
