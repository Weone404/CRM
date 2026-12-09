-- 161: Tenders (sidebar > Growth > Tenders, #/tenders). Live tenders from TenderDetail (tenderdetail.com), pulled once a
-- day into the CRM so nobody has to open the site.
--
--   browser                        only api_td_* (signed-in staff: Admin + people Admin grants, like Fleet / MEBAA)
--   tenderdetail-sync Edge Function only svc_td_*: signs in to TenderDetail once, reads the saved queries' Live lists and
--                                  the full notice of new tenders. Started by pg_cron at 06:07 / 06:17 / 06:27 IST (the later
--                                  two only finish notices still missing and stop at once when there are none), or by
--                                  "Refresh now" (Admin / managers, at most once an hour).
--   Login ID + password            Supabase Vault (crm_td_login_id, crm_td_password), shown on Setup > Connections & keys.
--
-- Live / Closed is worked out here from the closing date (IST), never from a fetch. Nothing in any other section changes:
-- the Vault page gets a TenderDetail entry by wrapping api_vault_overview (as 116 and 159 did); 161_tenders_down.sql removes
-- everything and puts the previous api_vault_overview back. Re-runnable. Never drops or overwrites data.

-- =====================================================================================================================
-- 1. Tables
-- =====================================================================================================================
CREATE TABLE IF NOT EXISTS public.td_query (
  id bigint PRIMARY KEY,                                   -- TenderDetail's query id (e.g. 243537)
  name text NOT NULL,
  renewal_date date,                                       -- subscription renewal shown next to the query
  active boolean NOT NULL DEFAULT true,
  live_count int,
  first_seen timestamptz NOT NULL DEFAULT now(),
  last_seen timestamptz NOT NULL DEFAULT now());

CREATE TABLE IF NOT EXISTS public.td_tender (
  tdr bigint PRIMARY KEY,                                  -- TenderDetail reference ("TDR : 58885457")
  query_ids bigint[] NOT NULL DEFAULT '{}',
  authority text, city text, state text,
  title text NOT NULL,
  tender_no text,
  corrigendum boolean NOT NULL DEFAULT false,
  value_inr numeric,                                       -- NULL when the value is "Ref. Document"
  value_text text,
  emd text, doc_fee text,
  tender_type text, category text, bidding_type text, competition_type text, exemption text,
  publish_date date,
  closing_date date,                                       -- last date of bid submission (IST)
  source_url text,
  documents jsonb NOT NULL DEFAULT '[]',
  brief text,
  detail_fetched_at timestamptz,
  detail_attempts int NOT NULL DEFAULT 0,
  detail_error text,
  list_pos jsonb,                                          -- {query, page, row, total} from the last list read
  first_seen timestamptz NOT NULL DEFAULT now(),
  last_seen timestamptz NOT NULL DEFAULT now(),
  last_live_at timestamptz NOT NULL DEFAULT now(),         -- last time it was in a Live list
  stage text NOT NULL DEFAULT 'new',
  skip_reason text,
  assignee_id uuid,
  notes text,
  viewed_by uuid[] NOT NULL DEFAULT '{}',
  task_id uuid,
  updated_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.td_tender DROP CONSTRAINT IF EXISTS td_tender_stage_check;
ALTER TABLE public.td_tender ADD CONSTRAINT td_tender_stage_check
  CHECK (stage IN ('new', 'reviewing', 'interested', 'preparing_bid', 'submitted', 'won', 'lost', 'skipped'));
ALTER TABLE public.td_tender ADD COLUMN IF NOT EXISTS fts tsvector
  GENERATED ALWAYS AS (to_tsvector('simple', coalesce(title, '') || ' ' || coalesce(authority, '') || ' ' || coalesce(tender_no, '')
                       || ' ' || coalesce(city, '') || ' ' || coalesce(state, ''))) STORED;
CREATE INDEX IF NOT EXISTS td_tender_closing ON public.td_tender (closing_date);
CREATE INDEX IF NOT EXISTS td_tender_state ON public.td_tender (state);
CREATE INDEX IF NOT EXISTS td_tender_stage ON public.td_tender (stage);
CREATE INDEX IF NOT EXISTS td_tender_first_seen ON public.td_tender (first_seen DESC);
CREATE INDEX IF NOT EXISTS td_tender_fts ON public.td_tender USING gin (fts);
CREATE INDEX IF NOT EXISTS td_tender_queries ON public.td_tender USING gin (query_ids);

CREATE TABLE IF NOT EXISTS public.td_tender_history (
  id bigserial PRIMARY KEY,
  tdr bigint NOT NULL REFERENCES public.td_tender(tdr) ON DELETE CASCADE,
  field text NOT NULL,
  old_value text, new_value text,
  actor uuid,                                              -- NULL = TenderDetail sync
  at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS td_tender_history_tdr ON public.td_tender_history (tdr, at DESC);

CREATE TABLE IF NOT EXISTS public.td_sync_run (
  id bigserial PRIMARY KEY,
  kind text NOT NULL,                                      -- daily | continue | manual
  started_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  status text NOT NULL DEFAULT 'running',
  pages int NOT NULL DEFAULT 0,
  live_total int,
  new_count int NOT NULL DEFAULT 0,
  updated_count int NOT NULL DEFAULT 0,
  details int NOT NULL DEFAULT 0,
  details_pending int,
  counts jsonb,                                            -- live count per query
  error text,
  started_by uuid);
ALTER TABLE public.td_sync_run DROP CONSTRAINT IF EXISTS td_sync_run_status_check;
ALTER TABLE public.td_sync_run ADD CONSTRAINT td_sync_run_status_check
  CHECK (status IN ('running', 'ok', 'partial', 'skipped', 'parser_error', 'login_failed', 'blocked', 'error'));
CREATE INDEX IF NOT EXISTS td_sync_run_recent ON public.td_sync_run (started_at DESC);

CREATE TABLE IF NOT EXISTS public.td_access (
  employee_id uuid PRIMARY KEY REFERENCES public.employee(id) ON DELETE CASCADE,
  can_manage boolean NOT NULL DEFAULT false,               -- Refresh now, who can open Tenders
  added_by uuid, created_at timestamptz NOT NULL DEFAULT now());

CREATE TABLE IF NOT EXISTS public.td_view (                -- saved filter views, per person
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL REFERENCES public.employee(id) ON DELETE CASCADE,
  name text NOT NULL,
  filters jsonb NOT NULL DEFAULT '{}',
  created_at timestamptz NOT NULL DEFAULT now());

CREATE TABLE IF NOT EXISTS public.td_settings (
  key text PRIMARY KEY,
  value jsonb NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now());

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['td_query', 'td_tender', 'td_tender_history', 'td_sync_run', 'td_access', 'td_view', 'td_settings'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
    EXECUTE format('GRANT ALL ON public.%I TO service_role', t);
  END LOOP;
END $$;
REVOKE ALL ON SEQUENCE public.td_tender_history_id_seq, public.td_sync_run_id_seq FROM anon, authenticated;
GRANT USAGE, SELECT ON SEQUENCE public.td_tender_history_id_seq, public.td_sync_run_id_seq TO service_role;

-- =====================================================================================================================
-- 2. Helpers
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION crm_private.td_today() RETURNS date
LANGUAGE sql STABLE SET search_path = '' AS $$ SELECT (now() AT TIME ZONE 'Asia/Kolkata')::date $$;

CREATE OR REPLACE FUNCTION crm_private.td_can_view() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT crm_private.is_admin() OR EXISTS (SELECT 1 FROM public.td_access a WHERE a.employee_id = crm_private.current_employee_id())
$$;
CREATE OR REPLACE FUNCTION crm_private.td_can_manage() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT crm_private.is_admin() OR EXISTS (SELECT 1 FROM public.td_access a WHERE a.employee_id = crm_private.current_employee_id() AND a.can_manage)
$$;
CREATE OR REPLACE FUNCTION crm_private.td_require(p_manage boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT crm_private.td_can_view() THEN RAISE EXCEPTION 'You do not have access to Tenders' USING ERRCODE = 'PT403'; END IF;
  IF p_manage AND NOT crm_private.td_can_manage() THEN RAISE EXCEPTION 'Only Admin or a Tenders manager can do this' USING ERRCODE = 'PT403'; END IF;
END $$;

-- Live while the closing date (IST) has not passed. No closing date ("Ref Doc."): live while it is still in a Live list.
CREATE OR REPLACE FUNCTION crm_private.td_is_live(p_closing date, p_last_live timestamptz) RETURNS boolean
LANGUAGE sql STABLE SET search_path = '' AS $$
  SELECT CASE WHEN p_closing IS NOT NULL THEN p_closing >= crm_private.td_today()
              ELSE p_last_live > now() - interval '3 days' END
$$;

-- One tender as the screens use it.
CREATE OR REPLACE FUNCTION crm_private.td_row(t public.td_tender) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object(
    'tdr', t.tdr, 'title', t.title, 'authority', t.authority, 'city', t.city, 'state', t.state, 'tender_no', t.tender_no,
    'corrigendum', t.corrigendum, 'value_inr', t.value_inr, 'value_text', t.value_text, 'closing_date', t.closing_date,
    'days_left', CASE WHEN t.closing_date IS NULL THEN NULL ELSE t.closing_date - crm_private.td_today() END,
    'live', crm_private.td_is_live(t.closing_date, t.last_live_at), 'stage', t.stage, 'assignee_id', t.assignee_id,
    'assignee', (SELECT e.name FROM public.employee e WHERE e.id = t.assignee_id), 'query_ids', t.query_ids,
    'is_new', NOT (coalesce(crm_private.current_employee_id(), '00000000-0000-0000-0000-000000000000'::uuid) = ANY (t.viewed_by)),
    'first_seen', t.first_seen, 'category', t.category, 'emd', t.emd, 'has_detail', t.detail_fetched_at IS NOT NULL)
$$;

-- =====================================================================================================================
-- 3. Browser functions (api_td_*)
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION public.api_td_access() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('can_view', crm_private.td_can_view(), 'can_manage', crm_private.td_can_manage(),
    'is_admin', crm_private.is_admin(), 'employee_id', crm_private.current_employee_id())
$$;

-- List with filters, sort and paging. p: {q, query_id, states[], authority, value_min, value_max, within, stages[],
-- assignee ('me' | 'none' | uuid), status ('live' default | 'closed' | 'all'), new_only, sort, limit, offset}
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
  total int; rows jsonb;
BEGIN
  PERFORM crm_private.td_require();
  IF array_length(states, 1) IS NULL THEN states := NULL; END IF;
  IF array_length(stages, 1) IS NULL THEN stages := NULL; END IF;
  WITH f AS (
    SELECT t.* FROM public.td_tender t
     WHERE (st = 'all' OR (st = 'live') = crm_private.td_is_live(t.closing_date, t.last_live_at))
       AND (q IS NULL OR t.fts @@ websearch_to_tsquery('simple', q) OR t.title ILIKE '%' || q || '%'
            OR t.authority ILIKE '%' || q || '%' OR t.tdr::text = q OR t.tender_no ILIKE '%' || q || '%')
       AND (p->>'query_id' IS NULL OR nullif(p->>'query_id', '')::bigint = ANY (t.query_ids))
       AND (states IS NULL OR t.state = ANY (states) OR t.city = ANY (states))
       AND (nullif(p->>'authority', '') IS NULL OR t.authority ILIKE '%' || (p->>'authority') || '%')
       AND (nullif(p->>'value_min', '') IS NULL OR t.value_inr >= (p->>'value_min')::numeric)
       AND (nullif(p->>'value_max', '') IS NULL OR t.value_inr <= (p->>'value_max')::numeric)
       AND (nullif(p->>'within', '') IS NULL OR (t.closing_date IS NOT NULL AND t.closing_date <= today + (p->>'within')::int))
       AND (stages IS NULL OR t.stage = ANY (stages))
       AND (asg IS NULL OR (asg = 'me' AND t.assignee_id = me) OR (asg = 'none' AND t.assignee_id IS NULL)
            OR (asg ~ '^[0-9a-f-]{36}$' AND t.assignee_id = asg::uuid))
       AND (coalesce((p->>'new_only')::boolean, false) = false OR NOT (coalesce(me, '00000000-0000-0000-0000-000000000000'::uuid) = ANY (t.viewed_by)))
  )
  SELECT (SELECT count(*) FROM f),
         (SELECT coalesce(jsonb_agg(crm_private.td_row(t2) ORDER BY x.rn), '[]') FROM (
            SELECT f.tdr, row_number() OVER (ORDER BY
              CASE WHEN srt = 'closing' THEN f.closing_date END ASC NULLS LAST,
              CASE WHEN srt = 'value_desc' THEN f.value_inr END DESC NULLS LAST,
              CASE WHEN srt = 'value_asc' THEN f.value_inr END ASC NULLS LAST,
              CASE WHEN srt = 'newest' THEN f.first_seen END DESC,
              f.closing_date ASC NULLS LAST, f.tdr DESC) AS rn
              FROM f) x JOIN public.td_tender t2 ON t2.tdr = x.tdr WHERE x.rn > off AND x.rn <= off + lim)
    INTO total, rows;
  RETURN jsonb_build_object('rows', rows, 'total', total, 'at', now());
END $$;

-- Everything the screens need around the list: queries, filter choices, staff, counts, last sync, saved views.
CREATE OR REPLACE FUNCTION public.api_td_meta() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE me uuid := crm_private.current_employee_id(); today date := crm_private.td_today();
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
                 'live', count(*) FILTER (WHERE crm_private.td_is_live(t.closing_date, t.last_live_at)),
                 'new_today', count(*) FILTER (WHERE (t.first_seen AT TIME ZONE 'Asia/Kolkata')::date = today),
                 'unseen', count(*) FILTER (WHERE crm_private.td_is_live(t.closing_date, t.last_live_at)
                                            AND NOT (coalesce(me, '00000000-0000-0000-0000-000000000000'::uuid) = ANY (t.viewed_by))),
                 'closing_48h', count(*) FILTER (WHERE t.closing_date BETWEEN today AND today + 2 AND t.stage NOT IN ('skipped', 'lost', 'won', 'submitted')),
                 'in_progress', count(*) FILTER (WHERE t.stage IN ('reviewing', 'interested', 'preparing_bid') AND crm_private.td_is_live(t.closing_date, t.last_live_at)))
                 FROM public.td_tender t),
    'last_run', (SELECT jsonb_build_object('id', r.id, 'status', r.status, 'started_at', r.started_at, 'finished_at', r.finished_at,
                   'new_count', r.new_count, 'error', r.error) FROM public.td_sync_run r WHERE r.status <> 'skipped'
                  ORDER BY r.started_at DESC LIMIT 1),
    'views', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'name', v.name, 'filters', v.filters) ORDER BY v.name), '[]')
                FROM public.td_view v WHERE v.employee_id = me),
    'today', today, 'at', now());
END $$;

-- Home card (never raises: people without access get can_view = false and nothing else).
CREATE OR REPLACE FUNCTION public.api_td_summary() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE m jsonb;
BEGIN
  IF NOT crm_private.td_can_view() THEN RETURN jsonb_build_object('can_view', false); END IF;
  m := public.api_td_meta();
  RETURN jsonb_build_object('can_view', true, 'counts', m->'counts', 'last_run', m->'last_run');
END $$;

-- One tender (full detail + history). Opening it clears its "New" badge for this person.
CREATE OR REPLACE FUNCTION public.api_td_tender(p_tdr bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE t public.td_tender; me uuid := crm_private.current_employee_id();
BEGIN
  PERFORM crm_private.td_require();
  UPDATE public.td_tender x SET viewed_by = array_append(x.viewed_by, me)
   WHERE x.tdr = p_tdr AND me IS NOT NULL AND NOT (me = ANY (x.viewed_by));
  SELECT * INTO t FROM public.td_tender x WHERE x.tdr = p_tdr;
  IF t.tdr IS NULL THEN RAISE EXCEPTION 'Tender not found' USING ERRCODE = 'PT404'; END IF;
  RETURN crm_private.td_row(t) || jsonb_build_object(
    'is_new', false, 'brief', t.brief, 'doc_fee', t.doc_fee, 'tender_type', t.tender_type, 'bidding_type', t.bidding_type,
    'competition_type', t.competition_type, 'exemption', t.exemption, 'publish_date', t.publish_date, 'source_url', t.source_url,
    'documents', (SELECT coalesce(jsonb_agg(d - 'path' || jsonb_build_object('url',
                    CASE WHEN d->>'path' LIKE '/%' THEN 'https://www.tenderdetail.com' || (d->>'path') END)), '[]')
                    FROM jsonb_array_elements(t.documents) d),
    'skip_reason', t.skip_reason, 'notes', t.notes, 'task_id', t.task_id, 'updated_at', t.updated_at,
    'detail_fetched_at', t.detail_fetched_at, 'last_seen', t.last_seen,
    'queries', (SELECT coalesce(jsonb_agg(q.name ORDER BY q.name), '[]') FROM public.td_query q WHERE q.id = ANY (t.query_ids)),
    'history', (SELECT coalesce(jsonb_agg(jsonb_build_object('field', h.field, 'old', h.old_value, 'new', h.new_value, 'at', h.at,
                  'by', (SELECT e.name FROM public.employee e WHERE e.id = h.actor)) ORDER BY h.at DESC), '[]')
                  FROM (SELECT * FROM public.td_tender_history h WHERE h.tdr = p_tdr ORDER BY h.at DESC LIMIT 50) h));
END $$;

-- Stage / assignee / notes. Skipped needs a reason. Interested or Preparing bid creates one reminder task
-- (3 days before closing, 10:00 IST) in the existing Tasks list.
CREATE OR REPLACE FUNCTION public.api_td_save(p_tdr bigint, p_patch jsonb, p_expected timestamptz DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  t public.td_tender; me uuid := crm_private.current_employee_id();
  n_stage text; n_reason text; n_asg uuid; n_notes text; due timestamptz; tid uuid; created boolean := false;
BEGIN
  PERFORM crm_private.td_require();
  SELECT * INTO t FROM public.td_tender x WHERE x.tdr = p_tdr FOR UPDATE;
  IF t.tdr IS NULL THEN RAISE EXCEPTION 'Tender not found' USING ERRCODE = 'PT404'; END IF;
  IF p_expected IS NOT NULL AND date_trunc('milliseconds', t.updated_at) <> date_trunc('milliseconds', p_expected) THEN
    RAISE EXCEPTION 'Someone else changed this tender just now. It has been reloaded.' USING ERRCODE = 'PT409';
  END IF;
  n_stage := CASE WHEN p_patch ? 'stage' THEN p_patch->>'stage' ELSE t.stage END;
  n_reason := CASE WHEN p_patch ? 'skip_reason' THEN nullif(btrim(p_patch->>'skip_reason'), '') ELSE t.skip_reason END;
  n_asg := CASE WHEN p_patch ? 'assignee_id' THEN nullif(p_patch->>'assignee_id', '')::uuid ELSE t.assignee_id END;
  n_notes := CASE WHEN p_patch ? 'notes' THEN left(p_patch->>'notes', 4000) ELSE t.notes END;
  IF n_stage NOT IN ('new', 'reviewing', 'interested', 'preparing_bid', 'submitted', 'won', 'lost', 'skipped') THEN
    RAISE EXCEPTION 'Unknown stage' USING ERRCODE = 'PT422';
  END IF;
  IF n_stage = 'skipped' AND n_reason IS NULL THEN RAISE EXCEPTION 'Add a reason for skipping' USING ERRCODE = 'PT422'; END IF;
  IF n_stage <> 'skipped' THEN n_reason := NULL; END IF;
  IF n_asg IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.employee e WHERE e.id = n_asg AND e.active) THEN
    RAISE EXCEPTION 'That person is not an active employee' USING ERRCODE = 'PT422';
  END IF;

  IF n_stage <> t.stage THEN
    INSERT INTO public.td_tender_history (tdr, field, old_value, new_value, actor) VALUES (p_tdr, 'stage', t.stage, n_stage, me);
  END IF;
  IF n_asg IS DISTINCT FROM t.assignee_id THEN
    INSERT INTO public.td_tender_history (tdr, field, old_value, new_value, actor)
    VALUES (p_tdr, 'assignee', (SELECT e.name FROM public.employee e WHERE e.id = t.assignee_id),
            (SELECT e.name FROM public.employee e WHERE e.id = n_asg), me);
  END IF;

  tid := t.task_id;
  IF n_stage IN ('interested', 'preparing_bid') AND tid IS NULL AND t.closing_date IS NOT NULL AND to_regclass('public.task') IS NOT NULL THEN
    due := greatest((t.closing_date - 3)::timestamp + time '10:00', (crm_private.td_today())::timestamp + time '10:00') AT TIME ZONE 'Asia/Kolkata';
    EXECUTE 'INSERT INTO public.task (title, description, assigned_to, created_by, status, due_date)
             VALUES ($1, $2, $3, $4, ''pending'', $5) RETURNING id'
      INTO tid
      USING left('Tender closes ' || to_char(t.closing_date, 'DD Mon YYYY') || ': ' || t.title, 200),
            'TenderDetail TDR ' || t.tdr || coalesce(' · ' || t.authority, '') || coalesce(' · ' || t.tender_no, '')
              || E'\nOpen in the CRM: Tenders > ' || t.tdr,
            coalesce(n_asg, me), me, due;
    created := tid IS NOT NULL;
  END IF;

  UPDATE public.td_tender x SET stage = n_stage, skip_reason = n_reason, assignee_id = n_asg, notes = n_notes,
         task_id = tid, updated_at = now()
   WHERE x.tdr = p_tdr RETURNING * INTO t;
  RETURN crm_private.td_row(t) || jsonb_build_object('notes', t.notes, 'skip_reason', t.skip_reason, 'task_id', t.task_id,
    'updated_at', t.updated_at, 'task_created', created);
END $$;

CREATE OR REPLACE FUNCTION public.api_td_view_save(p_name text, p_filters jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE me uuid := crm_private.current_employee_id(); vid uuid;
BEGIN
  PERFORM crm_private.td_require();
  IF nullif(btrim(p_name), '') IS NULL THEN RAISE EXCEPTION 'Give the view a name' USING ERRCODE = 'PT422'; END IF;
  IF (SELECT count(*) FROM public.td_view v WHERE v.employee_id = me) >= 20 THEN
    RAISE EXCEPTION 'You can keep up to 20 saved views' USING ERRCODE = 'PT422';
  END IF;
  INSERT INTO public.td_view (employee_id, name, filters) VALUES (me, left(btrim(p_name), 60), coalesce(p_filters, '{}')) RETURNING id INTO vid;
  RETURN jsonb_build_object('id', vid);
END $$;
CREATE OR REPLACE FUNCTION public.api_td_view_delete(p_id uuid) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  DELETE FROM public.td_view v WHERE v.id = p_id AND v.employee_id = crm_private.current_employee_id()
$$;

-- Tenders > Settings: sync health, credentials status, renewal, who can open Tenders.
CREATE OR REPLACE FUNCTION public.api_td_overview() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE ren date;
BEGIN
  PERFORM crm_private.td_require();
  SELECT min(q.renewal_date) INTO ren FROM public.td_query q WHERE q.active;
  RETURN jsonb_build_object(
    'access', public.api_td_access(),
    'runs', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'kind', r.kind, 'status', r.status, 'started_at', r.started_at,
               'finished_at', r.finished_at, 'pages', r.pages, 'live_total', r.live_total, 'new_count', r.new_count,
               'updated_count', r.updated_count, 'details', r.details, 'details_pending', r.details_pending, 'counts', r.counts,
               'error', r.error) ORDER BY r.started_at DESC), '[]')
               FROM (SELECT * FROM public.td_sync_run r WHERE r.status <> 'skipped' ORDER BY r.started_at DESC LIMIT 15) r),
    'queries', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'live_count', q.live_count,
                  'renewal_date', q.renewal_date, 'active', q.active, 'last_seen', q.last_seen) ORDER BY q.name), '[]') FROM public.td_query q),
    'credentials', jsonb_build_object(
       'login_id', (SELECT jsonb_build_object('set', true, 'value', d.decrypted_secret, 'updated_at', d.updated_at)
                      FROM vault.decrypted_secrets d WHERE d.name = 'crm_td_login_id' AND crm_private.is_admin() LIMIT 1),
       'login_set', EXISTS (SELECT 1 FROM vault.secrets s WHERE s.name = 'crm_td_login_id'),
       'password_set', EXISTS (SELECT 1 FROM vault.secrets s WHERE s.name = 'crm_td_password'),
       'updated_at', (SELECT max(s.updated_at) FROM vault.secrets s WHERE s.name IN ('crm_td_login_id', 'crm_td_password'))),
    'renewal_date', ren,
    'renewal_days', CASE WHEN ren IS NULL THEN NULL ELSE ren - crm_private.td_today() END,
    'pending_details', (SELECT count(*) FROM public.td_tender t WHERE t.detail_fetched_at IS NULL AND t.detail_attempts < 3
                          AND crm_private.td_is_live(t.closing_date, t.last_live_at)),
    'schedule', '06:07 IST daily (06:17 and 06:27 only finish missing notices)',
    'at', now());
END $$;

CREATE OR REPLACE FUNCTION public.api_td_access_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT crm_private.is_admin() THEN RAISE EXCEPTION 'Only Admin can change who has access' USING ERRCODE = 'PT403'; END IF;
  RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('employee_id', e.id, 'name', e.name, 'department', e.department::text,
            'has_access', a.employee_id IS NOT NULL, 'can_manage', coalesce(a.can_manage, false)) ORDER BY a.employee_id IS NULL, e.name), '[]')
            FROM public.employee e LEFT JOIN public.td_access a ON a.employee_id = e.id
           WHERE e.active AND coalesce(e.department::text, '') <> 'Admin');
END $$;
CREATE OR REPLACE FUNCTION public.api_td_access_set(p_employee uuid, p_has boolean, p_manage boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT crm_private.is_admin() THEN RAISE EXCEPTION 'Only Admin can change who has access' USING ERRCODE = 'PT403'; END IF;
  IF p_has THEN
    INSERT INTO public.td_access (employee_id, can_manage, added_by) VALUES (p_employee, coalesce(p_manage, false), crm_private.current_employee_id())
    ON CONFLICT (employee_id) DO UPDATE SET can_manage = EXCLUDED.can_manage;
  ELSE
    DELETE FROM public.td_access a WHERE a.employee_id = p_employee;
  END IF;
END $$;

-- TenderDetail sign-in, kept in Supabase Vault. The password is never returned.
CREATE OR REPLACE FUNCTION public.api_td_credentials_save(p_login_id text, p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE sid uuid;
BEGIN
  IF NOT crm_private.is_admin() THEN RAISE EXCEPTION 'Only Admin can save the TenderDetail sign-in' USING ERRCODE = 'PT403'; END IF;
  IF nullif(btrim(p_login_id), '') IS NOT NULL THEN
    SELECT id INTO sid FROM vault.secrets WHERE name = 'crm_td_login_id';
    IF sid IS NULL THEN PERFORM vault.create_secret(btrim(p_login_id), 'crm_td_login_id', 'Tenders: TenderDetail Login ID');
    ELSE PERFORM vault.update_secret(sid, btrim(p_login_id)); END IF;
  END IF;
  IF nullif(p_password, '') IS NOT NULL THEN
    SELECT id INTO sid FROM vault.secrets WHERE name = 'crm_td_password';
    IF sid IS NULL THEN PERFORM vault.create_secret(p_password, 'crm_td_password', 'Tenders: TenderDetail password');
    ELSE PERFORM vault.update_secret(sid, p_password); END IF;
  END IF;
  RETURN jsonb_build_object('login_set', EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'crm_td_login_id'),
                            'password_set', EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'crm_td_password'));
END $$;
-- p_which: login_id | password | both
CREATE OR REPLACE FUNCTION public.api_td_credentials_remove(p_which text DEFAULT 'both') RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT crm_private.is_admin() THEN RAISE EXCEPTION 'Only Admin can remove the TenderDetail sign-in' USING ERRCODE = 'PT403'; END IF;
  DELETE FROM vault.secrets WHERE name IN (
    SELECT 'crm_td_' || w FROM unnest(CASE WHEN p_which IN ('login_id', 'password') THEN ARRAY[p_which] ELSE ARRAY['login_id', 'password'] END) w);
END $$;

-- "Refresh now": Admin / managers, at most once an hour, never while a run is going.
CREATE OR REPLACE FUNCTION public.api_td_refresh_claim() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE last timestamptz;
BEGIN
  PERFORM crm_private.td_require(true);
  IF EXISTS (SELECT 1 FROM public.td_sync_run r WHERE r.status = 'running' AND r.started_at > now() - interval '10 minutes') THEN
    RAISE EXCEPTION 'A sync is already running. Try again in a few minutes.' USING ERRCODE = 'PT409';
  END IF;
  SELECT max(r.started_at) INTO last FROM public.td_sync_run r WHERE r.kind = 'manual' AND r.status <> 'skipped';
  IF last > now() - interval '1 hour' THEN
    RAISE EXCEPTION 'Refresh now can run once an hour. Next at %.', to_char((last + interval '1 hour') AT TIME ZONE 'Asia/Kolkata', 'HH24:MI') USING ERRCODE = 'PT429';
  END IF;
  RETURN jsonb_build_object('ok', true, 'employee_id', crm_private.current_employee_id());
END $$;

-- =====================================================================================================================
-- 4. Edge Function functions (svc_td_*, service role only)
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION public.svc_td_secrets() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object(
    'login_id', (SELECT d.decrypted_secret FROM vault.decrypted_secrets d WHERE d.name = 'crm_td_login_id' LIMIT 1),
    'password', (SELECT d.decrypted_secret FROM vault.decrypted_secrets d WHERE d.name = 'crm_td_password' LIMIT 1))
$$;

-- Starts a run. p_kind: auto (cron) | manual. Auto = the day's full run, or, once that has worked today, only the notices
-- still missing (and nothing at all when none are missing: no TenderDetail request is made).
CREATE OR REPLACE FUNCTION public.svc_td_run_begin(p_kind text, p_by uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE kind text := p_kind; rid bigint; pending int; today date := crm_private.td_today();
BEGIN
  UPDATE public.td_sync_run r SET status = 'error', finished_at = now(), error = coalesce(r.error, 'Stopped before finishing (time limit)')
   WHERE r.status = 'running' AND r.started_at < now() - interval '10 minutes';
  IF EXISTS (SELECT 1 FROM public.td_sync_run r WHERE r.status = 'running') THEN
    RETURN jsonb_build_object('skip', true, 'reason', 'another run is in progress');
  END IF;
  IF kind = 'auto' THEN
    IF EXISTS (SELECT 1 FROM public.td_sync_run r WHERE r.status IN ('ok', 'partial') AND r.kind IN ('daily', 'manual', 'continue')
                AND (r.started_at AT TIME ZONE 'Asia/Kolkata')::date = today) THEN
      SELECT count(*) INTO pending FROM public.td_tender t WHERE t.detail_fetched_at IS NULL AND t.detail_attempts < 3
         AND crm_private.td_is_live(t.closing_date, t.last_live_at);
      IF pending = 0 THEN RETURN jsonb_build_object('skip', true, 'reason', 'today''s sync is complete'); END IF;
      kind := 'continue';
    ELSE
      kind := 'daily';
    END IF;
  END IF;
  INSERT INTO public.td_sync_run (kind, started_by) VALUES (kind, p_by) RETURNING id INTO rid;
  RETURN jsonb_build_object('run_id', rid, 'kind', kind);
END $$;

CREATE OR REPLACE FUNCTION public.svc_td_queries_save(p_queries jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF jsonb_array_length(coalesce(p_queries, '[]')) = 0 THEN RETURN; END IF;   -- never deactivate everything on a bad read
  INSERT INTO public.td_query (id, name, renewal_date, active, last_seen)
  SELECT (q->>'id')::bigint, q->>'name', nullif(q->>'renewal', '')::date, true, now() FROM jsonb_array_elements(p_queries) q
  ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name, renewal_date = coalesce(EXCLUDED.renewal_date, public.td_query.renewal_date),
    active = true, last_seen = now();
  UPDATE public.td_query q SET active = false
   WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p_queries) x WHERE (x->>'id')::bigint = q.id);
END $$;

-- Saves the Live lists. p_rows: [{query, page, tdr, rownumber, ...list fields}], p_totals: {query_id: live total}.
-- Safety: 0 tenders read while the last good run had some = parser_error, nothing changes.
-- Returns {new, updated, guard, pending: [tdr...]} (tenders whose notice is still missing).
CREATE OR REPLACE FUNCTION public.svc_td_lists_save(p_run bigint, p_rows jsonb, p_totals jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE n_new int := 0; n_upd int := 0; last_total int; got int := jsonb_array_length(coalesce(p_rows, '[]'));
BEGIN
  SELECT r.live_total INTO last_total FROM public.td_sync_run r
   WHERE r.status IN ('ok', 'partial') AND r.live_total IS NOT NULL ORDER BY r.started_at DESC LIMIT 1;
  IF got = 0 AND coalesce(last_total, 0) > 0 THEN
    UPDATE public.td_sync_run r SET status = 'parser_error', finished_at = now(), live_total = 0,
           error = 'Read 0 tenders from TenderDetail while the last good run had ' || last_total || '. Nothing was changed. The page layout may have changed.'
     WHERE r.id = p_run;
    RETURN jsonb_build_object('guard', true);
  END IF;

  CREATE TEMP TABLE IF NOT EXISTS pg_temp.td_in (tdr bigint, query bigint, page int, rownumber int, total int, authority text, city text,
    state text, title text, tender_no text, corrigendum boolean, value_inr numeric, value_text text, closing_date date) ON COMMIT DROP;
  TRUNCATE pg_temp.td_in;
  INSERT INTO pg_temp.td_in SELECT (r->>'tdr')::bigint, (r->>'query')::bigint, (r->>'page')::int, (r->>'rownumber')::int,
    (p_totals->>(r->>'query'))::int, r->>'authority', r->>'city', r->>'state', coalesce(nullif(r->>'title', ''), '(no title)'),
    r->>'tender_no', coalesce((r->>'corrigendum')::boolean, false), nullif(r->>'value_inr', '')::numeric, r->>'value_text',
    nullif(r->>'closing_date', '')::date
    FROM jsonb_array_elements(p_rows) r WHERE (r->>'tdr') ~ '^\d+$';

  -- History for corrigenda (closing date or value changed on TenderDetail).
  INSERT INTO public.td_tender_history (tdr, field, old_value, new_value)
  SELECT DISTINCT ON (t.tdr, f.field) t.tdr, f.field, f.o, f.n FROM pg_temp.td_in i JOIN public.td_tender t ON t.tdr = i.tdr
   CROSS JOIN LATERAL (VALUES ('closing_date', t.closing_date::text, i.closing_date::text),
                              ('value', t.value_text, i.value_text)) f(field, o, n)
   WHERE f.n IS NOT NULL AND f.o IS NOT NULL AND f.o <> f.n;

  WITH agg AS (
    SELECT DISTINCT ON (i.tdr) i.*, (SELECT array_agg(DISTINCT j.query) FROM pg_temp.td_in j WHERE j.tdr = i.tdr) AS qs
      FROM pg_temp.td_in i ORDER BY i.tdr, i.query
  ), ins AS (
    INSERT INTO public.td_tender AS t (tdr, query_ids, authority, city, state, title, tender_no, corrigendum, value_inr, value_text,
                                       closing_date, list_pos)
    SELECT a.tdr, a.qs, a.authority, a.city, a.state, a.title, a.tender_no, a.corrigendum, a.value_inr, a.value_text, a.closing_date,
           jsonb_build_object('query', a.query, 'page', a.page, 'row', a.rownumber, 'total', a.total)
      FROM agg a
    ON CONFLICT (tdr) DO UPDATE SET
      query_ids = ARRAY(SELECT DISTINCT unnest(t.query_ids || EXCLUDED.query_ids)),
      authority = coalesce(EXCLUDED.authority, t.authority), city = coalesce(EXCLUDED.city, t.city),
      state = coalesce(EXCLUDED.state, t.state), title = EXCLUDED.title, tender_no = coalesce(EXCLUDED.tender_no, t.tender_no),
      corrigendum = t.corrigendum OR EXCLUDED.corrigendum,
      value_inr = coalesce(EXCLUDED.value_inr, t.value_inr), value_text = coalesce(EXCLUDED.value_text, t.value_text),
      closing_date = coalesce(EXCLUDED.closing_date, t.closing_date), list_pos = EXCLUDED.list_pos,
      -- a corrigendum may change dates in the notice too: fetch the notice again
      detail_fetched_at = CASE WHEN EXCLUDED.corrigendum AND NOT t.corrigendum THEN NULL ELSE t.detail_fetched_at END,
      detail_attempts = CASE WHEN EXCLUDED.corrigendum AND NOT t.corrigendum THEN 0 ELSE t.detail_attempts END,
      last_seen = now(), last_live_at = now()
    RETURNING (xmax = 0) AS inserted
  )
  SELECT count(*) FILTER (WHERE inserted), count(*) FILTER (WHERE NOT inserted) INTO n_new, n_upd FROM ins;

  UPDATE public.td_query q SET live_count = (p_totals->>(q.id::text))::int WHERE p_totals ? q.id::text;
  UPDATE public.td_sync_run r SET live_total = got, new_count = n_new, updated_count = n_upd, counts = p_totals,
         pages = (SELECT count(DISTINCT (i.query, i.page)) FROM pg_temp.td_in i)
   WHERE r.id = p_run;
  RETURN jsonb_build_object('new', n_new, 'updated', n_upd, 'guard', false,
    'pending', (SELECT coalesce(jsonb_agg(t.tdr ORDER BY t.closing_date NULLS LAST), '[]') FROM public.td_tender t
                 WHERE t.tdr IN (SELECT i.tdr FROM pg_temp.td_in i) AND t.detail_fetched_at IS NULL AND t.detail_attempts < 3));
END $$;

CREATE OR REPLACE FUNCTION public.svc_td_detail_save(p_tdr bigint, p_d jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE t public.td_tender; nc date := nullif(p_d->>'closing_date', '')::date;
BEGIN
  SELECT * INTO t FROM public.td_tender x WHERE x.tdr = p_tdr FOR UPDATE;
  IF t.tdr IS NULL THEN RETURN; END IF;
  IF nc IS NOT NULL AND t.closing_date IS NOT NULL AND nc <> t.closing_date THEN
    INSERT INTO public.td_tender_history (tdr, field, old_value, new_value) VALUES (p_tdr, 'closing_date', t.closing_date::text, nc::text);
  END IF;
  UPDATE public.td_tender x SET
    authority = coalesce(nullif(p_d->>'authority', ''), x.authority), tender_no = coalesce(nullif(p_d->>'tender_no', ''), x.tender_no),
    brief = nullif(p_d->>'brief', ''), city = coalesce(nullif(p_d->>'city', ''), x.city), state = coalesce(nullif(p_d->>'state', ''), x.state),
    doc_fee = nullif(p_d->>'doc_fee', ''), emd = nullif(p_d->>'emd', ''),
    value_text = coalesce(nullif(p_d->>'value_text', ''), x.value_text), value_inr = coalesce(nullif(p_d->>'value_inr', '')::numeric, x.value_inr),
    tender_type = nullif(p_d->>'tender_type', ''), bidding_type = nullif(p_d->>'bidding_type', ''), category = nullif(p_d->>'category', ''),
    competition_type = nullif(p_d->>'competition_type', ''), exemption = nullif(p_d->>'exemption', ''),
    publish_date = nullif(p_d->>'publish_date', '')::date, closing_date = coalesce(nc, x.closing_date),
    source_url = nullif(p_d->>'source_url', ''), documents = coalesce(p_d->'documents', '[]'),
    detail_fetched_at = now(), detail_error = NULL
   WHERE x.tdr = p_tdr;
END $$;

CREATE OR REPLACE FUNCTION public.svc_td_detail_fail(p_tdr bigint, p_error text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  UPDATE public.td_tender x SET detail_attempts = x.detail_attempts + 1, detail_error = left(p_error, 300) WHERE x.tdr = p_tdr
$$;

-- Ends a run. After the first good run of the day it returns the morning phone notification (sent once a day) for
-- everyone who can open Tenders and has turned on phone notifications.
CREATE OR REPLACE FUNCTION public.svc_td_run_finish(p_run bigint, p_status text, p_stats jsonb DEFAULT '{}', p_error text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r public.td_sync_run; today date := crm_private.td_today(); n_new int; n_close int; push jsonb := NULL;
BEGIN
  UPDATE public.td_sync_run x SET status = CASE WHEN x.status = 'parser_error' THEN x.status ELSE p_status END,
         finished_at = now(), details = x.details + coalesce((p_stats->>'details')::int, 0),
         details_pending = (SELECT count(*) FROM public.td_tender t WHERE t.detail_fetched_at IS NULL AND t.detail_attempts < 3
                              AND crm_private.td_is_live(t.closing_date, t.last_live_at)),
         error = coalesce(left(p_error, 500), x.error)
   WHERE x.id = p_run RETURNING * INTO r;
  IF r.status IN ('ok', 'partial') AND r.kind IN ('daily', 'manual')
     AND coalesce((SELECT s.value #>> '{}' FROM public.td_settings s WHERE s.key = 'last_push_date'), '') <> today::text
     AND (r.started_at AT TIME ZONE 'Asia/Kolkata')::time < time '12:00' THEN
    SELECT count(*) FILTER (WHERE (t.first_seen AT TIME ZONE 'Asia/Kolkata')::date = today),
           count(*) FILTER (WHERE t.closing_date BETWEEN today AND today + 2 AND t.stage NOT IN ('skipped', 'lost', 'won', 'submitted'))
      INTO n_new, n_close FROM public.td_tender t;
    INSERT INTO public.td_settings (key, value) VALUES ('last_push_date', to_jsonb(today::text))
    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now();
    IF to_regclass('public.amazon_push_subs') IS NOT NULL THEN
      EXECUTE $q$
        SELECT coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'endpoint', s.endpoint, 'keys', jsonb_build_object('p256dh', s.p256dh, 'auth', s.auth))), '[]')
          FROM public.amazon_push_subs s JOIN public.employee e ON e.id = s.employee_id
         WHERE e.active AND (e.department::text = 'Admin' OR EXISTS (SELECT 1 FROM public.td_access a WHERE a.employee_id = e.id)) $q$
        INTO push;
    END IF;
    push := jsonb_build_object(
      'title', n_new || ' new tender' || CASE WHEN n_new = 1 THEN '' ELSE 's' END || ', ' || n_close || ' closing in 48h',
      'body', 'TenderDetail morning update. Tap to open Tenders.',
      'url', 'https://crm.weoneaviation.in/#/tenders', 'tag', 'tenders-' || today,
      'subs', coalesce(push, '[]'),
      'vapid_keys', (SELECT d.decrypted_secret FROM vault.decrypted_secrets d WHERE d.name = 'crm_vapid_keys' LIMIT 1));
  END IF;
  RETURN jsonb_build_object('status', r.status, 'push', push);
END $$;

-- =====================================================================================================================
-- 5. Vault page: TenderDetail entry (wraps the current api_vault_overview; the down migration restores it)
-- =====================================================================================================================
DO $$
BEGIN
  IF to_regprocedure('public.api_vault_overview_pre161()') IS NULL AND to_regprocedure('public.api_vault_overview()') IS NOT NULL THEN
    ALTER FUNCTION public.api_vault_overview() RENAME TO api_vault_overview_pre161;
  END IF;
END $$;
DO $$
BEGIN
  IF to_regprocedure('public.api_vault_overview_pre161()') IS NOT NULL THEN
    EXECUTE $f$
      CREATE OR REPLACE FUNCTION public.api_vault_overview() RETURNS jsonb
      LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $b$
      DECLARE o jsonb := public.api_vault_overview_pre161();
      BEGIN
        RETURN o || jsonb_build_object('tenderdetail', jsonb_build_object(
          'login_id', crm_private.vault_meta('crm_td_login_id', true),
          'password', crm_private.vault_meta('crm_td_password')));
      END $b$;
      REVOKE ALL ON FUNCTION public.api_vault_overview() FROM PUBLIC, anon;
      GRANT EXECUTE ON FUNCTION public.api_vault_overview() TO authenticated;
      REVOKE ALL ON FUNCTION public.api_vault_overview_pre161() FROM PUBLIC, anon, authenticated;
    $f$;
  END IF;
END $$;

-- =====================================================================================================================
-- 6. Schedule: 06:07, 06:17, 06:27 IST (00:37/47/57 UTC). Only the first does the full sync; the others finish missing
--    notices or stop at once. Uses the CRM cron token, like every other CRM job.
-- =====================================================================================================================
DO $$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL AND to_regnamespace('net') IS NOT NULL THEN
    PERFORM cron.schedule('crm-tenders-sync', '37,47,57 0 * * *', $c$
      SELECT net.http_post(url := 'https://syytqcadmtgowckdnbqh.supabase.co/functions/v1/tenderdetail-sync',
        headers := jsonb_build_object('Content-Type', 'application/json',
          'x-cron-token', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'crm_cron_token')),
        body := '{"action": "auto"}'::jsonb, timeout_milliseconds := 5000)
    $c$);
  END IF;
END $$;

-- =====================================================================================================================
-- 7. Grants
-- =====================================================================================================================
DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'public' AND p.proname LIKE 'api\_td\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'public' AND p.proname LIKE 'svc\_td\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
  END LOOP;
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'crm_private' AND p.proname LIKE 'td\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
END $$;
