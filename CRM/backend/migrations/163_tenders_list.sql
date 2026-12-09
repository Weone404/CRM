-- 163: Tenders list filters that match the tiles exactly (re-runnable, td_* only).
--   new_today  first seen today (IST)      = the "New today" tile
--   open_only  not skipped / lost / won / submitted = the "Closing in 48h" tile
-- Down: run 162_tenders_ux.sql again.

-- p: {q, query_id, states[], authority, value_min, value_max, within, stages[], assignee, status, new_only, new_today, open_only,
--     auction, show_hidden, sort, limit, offset}
CREATE OR REPLACE FUNCTION public.api_td_list(p jsonb DEFAULT '{}') RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  me uuid := crm_private.current_employee_id();
  today date := crm_private.td_today();
  q text := nullif(btrim(p->>'q'), '');
  st text := coalesce(nullif(p->>'status', ''), 'live');
  srt text := coalesce(nullif(p->>'sort', ''), 'closing');
  lim int := least(greatest(coalesce((p->>'limit')::int, 50), 1), 200);
  off int := greatest(coalesce((p->>'offset')::int, 0), 0);
  states text[] := CASE WHEN jsonb_typeof(p->'states') = 'array' THEN ARRAY(SELECT jsonb_array_elements_text(p->'states')) END;
  stages text[] := CASE WHEN jsonb_typeof(p->'stages') = 'array' THEN ARRAY(SELECT jsonb_array_elements_text(p->'stages')) END;
  asg text := nullif(p->>'assignee', '');
  words text[] := CASE WHEN coalesce((p->>'show_hidden')::boolean, false) OR q IS NOT NULL THEN '{}' ELSE crm_private.td_mute_words() END;
  total int; hidden int; rows jsonb;
BEGIN
  PERFORM crm_private.td_require();
  IF array_length(states, 1) IS NULL THEN states := NULL; END IF;
  IF array_length(stages, 1) IS NULL THEN stages := NULL; END IF;
  WITH f0 AS (
    SELECT t.* FROM public.td_tender t
     WHERE (st = 'all' OR (st = 'live') = crm_private.td_is_live(t.closing_date, t.last_live_at))
       AND (q IS NULL OR t.fts @@ websearch_to_tsquery('simple', q) OR t.title ILIKE '%' || q || '%'
            OR t.authority ILIKE '%' || q || '%' OR t.tdr::text = q OR t.tender_no ILIKE '%' || q || '%')
       AND (p->>'query_id' IS NULL OR nullif(p->>'query_id', '') IS NULL OR nullif(p->>'query_id', '')::bigint = ANY (t.query_ids))
       AND (states IS NULL OR t.state = ANY (states) OR t.city = ANY (states))
       AND (nullif(p->>'authority', '') IS NULL OR t.authority ILIKE '%' || (p->>'authority') || '%')
       AND (nullif(p->>'value_min', '') IS NULL OR t.value_inr >= (p->>'value_min')::numeric)
       AND (nullif(p->>'value_max', '') IS NULL OR t.value_inr <= (p->>'value_max')::numeric)
       AND (nullif(p->>'within', '') IS NULL OR (t.closing_date IS NOT NULL AND t.closing_date <= today + (p->>'within')::int))
       AND (stages IS NULL OR t.stage = ANY (stages))
       AND (asg IS NULL OR (asg = 'me' AND t.assignee_id = me) OR (asg = 'none' AND t.assignee_id IS NULL)
            OR (asg ~ '^[0-9a-f-]{36}$' AND t.assignee_id = asg::uuid))
       AND (coalesce((p->>'new_only')::boolean, false) = false
            OR NOT EXISTS (SELECT 1 FROM public.td_seen s WHERE s.employee_id = me AND s.tdr = t.tdr))
       AND (coalesce((p->>'auction')::boolean, false) = false OR crm_private.td_is_auction(t))
       AND (coalesce((p->>'new_today')::boolean, false) = false OR (t.first_seen AT TIME ZONE 'Asia/Kolkata')::date = today)
       AND (coalesce((p->>'open_only')::boolean, false) = false OR t.stage NOT IN ('skipped', 'lost', 'won', 'submitted'))
  ), f AS (SELECT * FROM f0 WHERE NOT crm_private.td_is_muted(f0.title, words))
  SELECT (SELECT count(*) FROM f), (SELECT count(*) FROM f0) - (SELECT count(*) FROM f),
         (SELECT coalesce(jsonb_agg(crm_private.td_row(t2) ORDER BY x.rn), '[]') FROM (
            SELECT f.tdr, row_number() OVER (ORDER BY
              CASE WHEN srt = 'closing' THEN f.closing_date END ASC NULLS LAST,
              CASE WHEN srt = 'value_desc' THEN f.value_inr END DESC NULLS LAST,
              CASE WHEN srt = 'value_asc' THEN f.value_inr END ASC NULLS LAST,
              CASE WHEN srt = 'newest' THEN f.first_seen END DESC,
              f.closing_date ASC NULLS LAST, f.tdr DESC) AS rn
              FROM f) x JOIN public.td_tender t2 ON t2.tdr = x.tdr WHERE x.rn > off AND x.rn <= off + lim)
    INTO total, hidden, rows;
  RETURN jsonb_build_object('rows', rows, 'total', total, 'hidden', hidden, 'at', now());
END $$;

REVOKE ALL ON FUNCTION public.api_td_list(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.api_td_list(jsonb) TO authenticated;
