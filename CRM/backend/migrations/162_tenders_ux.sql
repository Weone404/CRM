-- 162: Tenders, cleaner screens + convenience (on top of 161). Re-runnable; changes only td_* objects.
--   * files open straight from tenderfiles.com (no TenderDetail login): each document gets a direct url and a kind
--     (image | pdf | sheet | doc | web | zip | other), so images show in the list and the panel
--   * "Changed" badge: closing date or value changed after you last opened the tender (td_seen per person)
--   * hide words (managers): tenders whose title has one of them stay out of the list and counts ("show hidden" brings them back)
--   * Auctions only filter
-- 162_tenders_ux_down.sql puts the 161 functions back (re-run 161 after it).

ALTER TABLE public.td_tender ADD COLUMN IF NOT EXISTS changed_at timestamptz;   -- last TenderDetail change of closing date / value

CREATE TABLE IF NOT EXISTS public.td_seen (
  employee_id uuid NOT NULL REFERENCES public.employee(id) ON DELETE CASCADE,
  tdr bigint NOT NULL REFERENCES public.td_tender(tdr) ON DELETE CASCADE,
  seen_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (employee_id, tdr));
ALTER TABLE public.td_seen ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.td_seen FROM anon, authenticated;
GRANT ALL ON public.td_seen TO service_role;
INSERT INTO public.td_seen (employee_id, tdr, seen_at)
SELECT DISTINCT u, t.tdr, t.updated_at FROM public.td_tender t, unnest(t.viewed_by) u
 WHERE EXISTS (SELECT 1 FROM public.employee e WHERE e.id = u)
ON CONFLICT DO NOTHING;

-- A TenderDetail change (history row without a person) marks the tender as changed.
CREATE OR REPLACE FUNCTION crm_private.td_history_changed() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NEW.actor IS NULL AND NEW.field IN ('closing_date', 'value') THEN
    UPDATE public.td_tender t SET changed_at = NEW.at WHERE t.tdr = NEW.tdr;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS td_history_changed ON public.td_tender_history;
CREATE TRIGGER td_history_changed AFTER INSERT ON public.td_tender_history FOR EACH ROW EXECUTE FUNCTION crm_private.td_history_changed();
UPDATE public.td_tender t SET changed_at = h.at
  FROM (SELECT tdr, max(at) at FROM public.td_tender_history WHERE actor IS NULL AND field IN ('closing_date', 'value') GROUP BY tdr) h
 WHERE h.tdr = t.tdr AND t.changed_at IS NULL;

-- %XX decoding for the filepath= part of TenderDetail download links.
CREATE OR REPLACE FUNCTION crm_private.td_url_decode(p text) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = '' AS $$
DECLARE out bytea := ''::bytea; i int := 1; n int := length(p); c text;
BEGIN
  IF p IS NULL THEN RETURN NULL; END IF;
  WHILE i <= n LOOP
    c := substr(p, i, 1);
    IF c = '%' AND i + 2 <= n AND substr(p, i + 1, 2) ~ '^[0-9A-Fa-f]{2}$' THEN
      out := out || decode(substr(p, i + 1, 2), 'hex'); i := i + 3;
    ELSE
      out := out || convert_to(CASE WHEN c = '+' THEN ' ' ELSE c END, 'UTF8'); i := i + 1;
    END IF;
  END LOOP;
  RETURN convert_from(out, 'UTF8');
EXCEPTION WHEN OTHERS THEN RETURN NULL;
END $$;

-- Documents for the screens: direct tenderfiles.com link (public, no TenderDetail login) and a kind.
CREATE OR REPLACE FUNCTION crm_private.td_docs(p_docs jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object(
           'name', d->>'name', 'description', d->>'description', 'url', u.url,
           'kind', CASE WHEN ext IN ('jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp') THEN 'image' WHEN ext = 'pdf' THEN 'pdf'
                        WHEN ext IN ('xls', 'xlsx', 'csv') THEN 'sheet' WHEN ext IN ('doc', 'docx', 'rtf', 'odt') THEN 'doc'
                        WHEN ext IN ('html', 'htm') THEN 'web' WHEN ext IN ('zip', 'rar', '7z') THEN 'zip' ELSE 'other' END)
           ORDER BY ord), '[]')
    FROM jsonb_array_elements(coalesce(p_docs, '[]')) WITH ORDINALITY AS x(d, ord)
   CROSS JOIN LATERAL (SELECT lower(substring(d->>'name' FROM '\.([A-Za-z0-9]+)$')) AS ext) e
   CROSS JOIN LATERAL (SELECT coalesce(
       nullif(crm_private.td_url_decode(substring(d->>'path' FROM 'filepath=([^&]+)')), ''),
       CASE WHEN d->>'path' LIKE '/%' THEN 'https://www.tenderdetail.com' || (d->>'path') END) AS url) u
   WHERE u.url IS NULL OR u.url ~ '^https://(www\.)?(tenderfiles|tenderdetail)\.com/'
$$;

CREATE OR REPLACE FUNCTION crm_private.td_mute_words() RETURNS text[]
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT coalesce((SELECT ARRAY(SELECT lower(btrim(w)) FROM jsonb_array_elements_text(s.value) w WHERE btrim(w) <> '')
                     FROM public.td_settings s WHERE s.key = 'mute_words'), '{}')
$$;
CREATE OR REPLACE FUNCTION crm_private.td_is_muted(p_title text, p_words text[]) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM unnest(p_words) w WHERE lower(coalesce(p_title, '')) LIKE '%' || w || '%')
$$;
CREATE OR REPLACE FUNCTION crm_private.td_is_auction(t public.td_tender) RETURNS boolean
LANGUAGE sql STABLE SET search_path = '' AS $$
  -- sale auctions only: a "Reverse Auction" is a purchase where sellers bid the price down
  SELECT (coalesce(t.bidding_type, '') ILIKE '%auction%' OR coalesce(t.tender_type, '') ILIKE '%auction%'
          OR coalesce(t.category, '') ILIKE '%sale%' OR t.title ~* '\m(e-?auction|auction|disposal)\M')
     AND coalesce(t.bidding_type, '') || ' ' || coalesce(t.tender_type, '') NOT ILIKE '%reverse%'
$$;

-- One tender for the list and cards.
CREATE OR REPLACE FUNCTION crm_private.td_row(t public.td_tender) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE me uuid := crm_private.current_employee_id(); seen timestamptz; docs jsonb := crm_private.td_docs(t.documents);
BEGIN
  SELECT s.seen_at INTO seen FROM public.td_seen s WHERE s.employee_id = me AND s.tdr = t.tdr;
  RETURN jsonb_build_object(
    'tdr', t.tdr, 'title', t.title, 'authority', t.authority, 'city', t.city, 'state', t.state, 'tender_no', t.tender_no,
    'corrigendum', t.corrigendum, 'value_inr', t.value_inr, 'value_text', t.value_text, 'emd', t.emd, 'closing_date', t.closing_date,
    'days_left', CASE WHEN t.closing_date IS NULL THEN NULL ELSE t.closing_date - crm_private.td_today() END,
    'live', crm_private.td_is_live(t.closing_date, t.last_live_at), 'stage', t.stage, 'assignee_id', t.assignee_id,
    'assignee', (SELECT e.name FROM public.employee e WHERE e.id = t.assignee_id), 'query_ids', t.query_ids,
    'is_new', seen IS NULL, 'changed', seen IS NOT NULL AND t.changed_at > seen,
    'first_seen', t.first_seen, 'category', t.category, 'bidding_type', t.bidding_type, 'auction', crm_private.td_is_auction(t),
    'has_detail', t.detail_fetched_at IS NOT NULL,
    'image', (SELECT d->>'url' FROM jsonb_array_elements(docs) d WHERE d->>'kind' = 'image' LIMIT 1),
    'doc_kinds', (SELECT coalesce(jsonb_object_agg(k, n), '{}') FROM (SELECT d->>'kind' k, count(*) n FROM jsonb_array_elements(docs) d GROUP BY 1) z));
END $$;

-- p: {q, query_id, states[], authority, value_min, value_max, within, stages[], assignee, status, new_only, auction, show_hidden, sort, limit, offset}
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

CREATE OR REPLACE FUNCTION public.api_td_meta() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE me uuid := crm_private.current_employee_id(); today date := crm_private.td_today(); words text[] := crm_private.td_mute_words();
BEGIN
  PERFORM crm_private.td_require();
  RETURN jsonb_build_object(
    'access', public.api_td_access(),
    'queries', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'live_count', q.live_count,
                  'renewal_date', q.renewal_date) ORDER BY q.name), '[]') FROM public.td_query q WHERE q.active),
    'states', (SELECT coalesce(jsonb_agg(s ORDER BY s), '[]') FROM (SELECT DISTINCT t.state s FROM public.td_tender t
                 WHERE t.state IS NOT NULL AND crm_private.td_is_live(t.closing_date, t.last_live_at)) z),
    'staff', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'name', e.name) ORDER BY e.name), '[]')
                FROM public.employee e WHERE e.active AND (e.department::text = 'Admin' OR EXISTS (SELECT 1 FROM public.td_access a WHERE a.employee_id = e.id))),
    'counts', (SELECT jsonb_build_object(
                 'live', count(*) FILTER (WHERE lv),
                 'new_today', count(*) FILTER (WHERE (t.first_seen AT TIME ZONE 'Asia/Kolkata')::date = today),
                 'unseen', count(*) FILTER (WHERE lv AND NOT EXISTS (SELECT 1 FROM public.td_seen s WHERE s.employee_id = me AND s.tdr = t.tdr)),
                 'closing_48h', count(*) FILTER (WHERE t.closing_date BETWEEN today AND today + 2 AND t.stage NOT IN ('skipped', 'lost', 'won', 'submitted')),
                 'in_progress', count(*) FILTER (WHERE t.stage IN ('reviewing', 'interested', 'preparing_bid') AND lv),
                 'auctions', count(*) FILTER (WHERE lv AND crm_private.td_is_auction(t)))
                 FROM public.td_tender t CROSS JOIN LATERAL (SELECT crm_private.td_is_live(t.closing_date, t.last_live_at) AS lv) l
                WHERE NOT crm_private.td_is_muted(t.title, words)),
    'last_run', (SELECT jsonb_build_object('id', r.id, 'status', r.status, 'started_at', r.started_at, 'finished_at', r.finished_at,
                   'new_count', r.new_count, 'error', r.error) FROM public.td_sync_run r WHERE r.status <> 'skipped'
                  ORDER BY r.started_at DESC LIMIT 1),
    'views', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'name', v.name, 'filters', v.filters) ORDER BY v.name), '[]')
                FROM public.td_view v WHERE v.employee_id = me),
    'mute_words', to_jsonb(words),
    'today', today, 'at', now());
END $$;

CREATE OR REPLACE FUNCTION public.api_td_tender(p_tdr bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE t public.td_tender; me uuid := crm_private.current_employee_id(); seen timestamptz; out jsonb;
BEGIN
  PERFORM crm_private.td_require();
  SELECT * INTO t FROM public.td_tender x WHERE x.tdr = p_tdr;
  IF t.tdr IS NULL THEN RAISE EXCEPTION 'Tender not found' USING ERRCODE = 'PT404'; END IF;
  SELECT s.seen_at INTO seen FROM public.td_seen s WHERE s.employee_id = me AND s.tdr = p_tdr;
  out := crm_private.td_row(t) || jsonb_build_object(
    'changed_since', CASE WHEN seen IS NOT NULL AND t.changed_at > seen THEN seen END,
    'brief', t.brief, 'doc_fee', t.doc_fee, 'tender_type', t.tender_type,
    'competition_type', t.competition_type, 'exemption', t.exemption, 'publish_date', t.publish_date, 'source_url', t.source_url,
    'documents', crm_private.td_docs(t.documents),
    'skip_reason', t.skip_reason, 'notes', t.notes, 'task_id', t.task_id, 'updated_at', t.updated_at,
    'detail_fetched_at', t.detail_fetched_at, 'last_seen', t.last_seen,
    'queries', (SELECT coalesce(jsonb_agg(q.name ORDER BY q.name), '[]') FROM public.td_query q WHERE q.id = ANY (t.query_ids)),
    'history', (SELECT coalesce(jsonb_agg(jsonb_build_object('field', h.field, 'old', h.old_value, 'new', h.new_value, 'at', h.at,
                  'by', (SELECT e.name FROM public.employee e WHERE e.id = h.actor)) ORDER BY h.at DESC), '[]')
                  FROM (SELECT * FROM public.td_tender_history h WHERE h.tdr = p_tdr ORDER BY h.at DESC LIMIT 50) h));
  IF me IS NOT NULL THEN
    INSERT INTO public.td_seen (employee_id, tdr, seen_at) VALUES (me, p_tdr, now())
    ON CONFLICT (employee_id, tdr) DO UPDATE SET seen_at = now();
    UPDATE public.td_tender x SET viewed_by = array_append(x.viewed_by, me) WHERE x.tdr = p_tdr AND NOT (me = ANY (x.viewed_by));
  END IF;
  RETURN out || jsonb_build_object('is_new', false);
END $$;

-- Hide words (Admin / managers). Up to 50 words or phrases, 2-40 characters each.
CREATE OR REPLACE FUNCTION public.api_td_mute_save(p_words text[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE w jsonb;
BEGIN
  PERFORM crm_private.td_require(true);
  SELECT coalesce(jsonb_agg(DISTINCT x ORDER BY x), '[]') INTO w
    FROM (SELECT lower(btrim(u)) x FROM unnest(coalesce(p_words, '{}')) u) z WHERE length(x) BETWEEN 2 AND 40;
  IF jsonb_array_length(w) > 50 THEN RAISE EXCEPTION 'Keep it to 50 hide words or fewer' USING ERRCODE = 'PT422'; END IF;
  INSERT INTO public.td_settings (key, value) VALUES ('mute_words', w)
  ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now();
  RETURN jsonb_build_object('mute_words', w);
END $$;

-- Grants (same rules as 161)
DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'public' AND p.proname LIKE 'api\_td\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'crm_private' AND p.proname LIKE 'td\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
END $$;
