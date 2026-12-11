-- 165: Aviation auctions (Tenders tab > "Aviation auctions"). Aircraft, helicopters, engines, APUs, landing gear, avionics
-- and aircraft parts offered by governments, courts / liquidators, customs, banks and auction houses worldwide.
--
--   browser                         only api_av_* (same people as Tenders: crm_private.td_can_view / td_can_manage)
--   aviation-auctions Edge Function only svc_av_*:
--     {action:"auto"}   pg_cron 06:15 IST: official sources (GSA Auctions feed, IBBI liquidation notices, Heritage Global)
--                       plus news leads (Google News; always "Unverified lead", followed up by the Mac web search).
--     sweep_claim/save  the Mac Mini helper (bridge token), once a day Mon-Sat 10:45-17:00 IST: Claude searches the web for
--                       new auctions worldwide. The Edge Function opens every link itself before an item can be "Verified".
--
-- Verified = the official page was reachable and its site is a government / court / IBBI / bank / recognised auction site.
-- Nothing is ever sent to anyone: "Draft inquiry" only stores a draft for a person to copy. Re-runnable; never drops data;
-- 165_aviation_auctions_down.sql removes only what this file adds.

-- =====================================================================================================================
-- 1. Tables
-- =====================================================================================================================
CREATE TABLE IF NOT EXISTS public.av_auction (
  id bigserial PRIMARY KEY,
  source text NOT NULL,                                    -- gsa | ibbi | hgp | news | web
  source_key text NOT NULL,                                -- lot / notice / post id, or the normalised URL
  dedup_key text,                                          -- aircraft serial (MSN) or registration, normalised
  duplicate_of bigint REFERENCES public.av_auction(id) ON DELETE SET NULL,
  title text NOT NULL,
  asset_type text NOT NULL DEFAULT 'parts',
  country text,                                            -- ISO 3166 alpha-2
  location text,
  seller text, seller_type text, platform text,
  opens_on date, closes_on date, deposit_deadline date,
  reserve_price numeric, currency text, price_text text, emd_text text,
  registration text,
  contact_name text, contact_email text, contact_phone text,
  official_url text NOT NULL,
  other_links jsonb NOT NULL DEFAULT '[]',
  image_url text,
  description text,
  verified boolean NOT NULL DEFAULT false,
  verify_note text,
  verified_at timestamptz,
  extra jsonb NOT NULL DEFAULT '{}',
  first_seen timestamptz NOT NULL DEFAULT now(),
  last_seen timestamptz NOT NULL DEFAULT now(),
  stage text NOT NULL DEFAULT 'new',
  skip_reason text, assignee_id uuid, notes text,
  viewed_by uuid[] NOT NULL DEFAULT '{}',
  task_id uuid,
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (source, source_key));
ALTER TABLE public.av_auction DROP CONSTRAINT IF EXISTS av_auction_stage_check;
ALTER TABLE public.av_auction ADD CONSTRAINT av_auction_stage_check
  CHECK (stage IN ('new', 'reviewing', 'interested', 'preparing_bid', 'submitted', 'won', 'lost', 'skipped'));
ALTER TABLE public.av_auction DROP CONSTRAINT IF EXISTS av_auction_type_check;
ALTER TABLE public.av_auction ADD CONSTRAINT av_auction_type_check
  CHECK (asset_type IN ('aircraft', 'helicopter', 'engine', 'apu', 'landing_gear', 'avionics', 'parts', 'ground_equipment', 'other'));
ALTER TABLE public.av_auction ADD COLUMN IF NOT EXISTS fts tsvector
  GENERATED ALWAYS AS (to_tsvector('simple', coalesce(title, '') || ' ' || coalesce(seller, '') || ' ' || coalesce(location, '')
                       || ' ' || coalesce(description, '') || ' ' || coalesce(dedup_key, ''))) STORED;
CREATE INDEX IF NOT EXISTS av_auction_closes ON public.av_auction (closes_on);
CREATE INDEX IF NOT EXISTS av_auction_first_seen ON public.av_auction (first_seen DESC);
CREATE INDEX IF NOT EXISTS av_auction_dedup ON public.av_auction (dedup_key) WHERE dedup_key IS NOT NULL;
CREATE INDEX IF NOT EXISTS av_auction_fts ON public.av_auction USING gin (fts);

CREATE TABLE IF NOT EXISTS public.av_history (
  id bigserial PRIMARY KEY,
  auction_id bigint NOT NULL REFERENCES public.av_auction(id) ON DELETE CASCADE,
  field text NOT NULL, old_value text, new_value text,
  actor uuid,                                              -- NULL = sync
  at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS av_history_auction ON public.av_history (auction_id, at DESC);

CREATE TABLE IF NOT EXISTS public.av_contact (             -- banks, departments, liquidators and auctioneers seen or contacted
  id bigserial PRIMARY KEY,
  org text NOT NULL,
  org_key text NOT NULL UNIQUE,                            -- lower(org) without punctuation
  org_type text, country text,
  person text, email text, phone text, website text,
  auctions int NOT NULL DEFAULT 0,
  last_auction_at timestamptz,
  last_draft_at timestamptz,
  notes text,
  updated_at timestamptz NOT NULL DEFAULT now());

CREATE TABLE IF NOT EXISTS public.av_draft (
  id bigserial PRIMARY KEY,
  auction_id bigint NOT NULL REFERENCES public.av_auction(id) ON DELETE CASCADE,
  to_email text, subject text NOT NULL, body text NOT NULL,
  created_by uuid, created_at timestamptz NOT NULL DEFAULT now());

CREATE TABLE IF NOT EXISTS public.av_run (
  id bigserial PRIMARY KEY,
  kind text NOT NULL,                                      -- official | manual | sweep
  started_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  status text NOT NULL DEFAULT 'running',
  new_count int NOT NULL DEFAULT 0,
  updated_count int NOT NULL DEFAULT 0,
  counts jsonb NOT NULL DEFAULT '{}',                      -- per source: {"gsa": {"read": 13, "new": 2}, ...}
  error text, started_by uuid);
ALTER TABLE public.av_run DROP CONSTRAINT IF EXISTS av_run_status_check;
ALTER TABLE public.av_run ADD CONSTRAINT av_run_status_check CHECK (status IN ('running', 'ok', 'partial', 'skipped', 'error'));
CREATE INDEX IF NOT EXISTS av_run_recent ON public.av_run (started_at DESC);

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['av_auction', 'av_history', 'av_contact', 'av_draft', 'av_run'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
    EXECUTE format('GRANT ALL ON public.%I TO service_role', t);
  END LOOP;
END $$;
REVOKE ALL ON SEQUENCE public.av_auction_id_seq, public.av_history_id_seq, public.av_contact_id_seq, public.av_draft_id_seq,
  public.av_run_id_seq FROM anon, authenticated;
GRANT USAGE, SELECT ON SEQUENCE public.av_auction_id_seq, public.av_history_id_seq, public.av_contact_id_seq, public.av_draft_id_seq,
  public.av_run_id_seq TO service_role;

-- =====================================================================================================================
-- 2. Helpers
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION crm_private.av_region(p_country text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT CASE
    WHEN p_country IS NULL THEN 'Other'
    WHEN upper(p_country) = 'IN' THEN 'India'
    WHEN upper(p_country) = 'US' THEN 'USA'
    WHEN upper(p_country) IN ('GB','IE','FR','DE','NL','BE','LU','ES','PT','IT','CH','AT','DK','SE','NO','FI','IS','PL','CZ','SK','HU',
                              'RO','BG','GR','HR','SI','EE','LV','LT','MT','CY','RS','UA','TR') THEN 'UK & Europe'
    WHEN upper(p_country) IN ('AE','SA','QA','KW','BH','OM','IL','JO','EG','IR','IQ','LB','PK','BD','LK','NP','CN','HK','JP','KR','TW','SG',
                              'MY','TH','ID','PH','VN','KZ','UZ','MN','MM','KH','AF') THEN 'Middle East & Asia'
    ELSE 'Other' END
$$;

CREATE OR REPLACE FUNCTION crm_private.av_org_key(p text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$ SELECT nullif(regexp_replace(lower(coalesce(p, '')), '[^a-z0-9]+', '', 'g'), '') $$;

-- Live while the closing date (IST) has not passed; no closing date: live while seen in the last 10 days.
CREATE OR REPLACE FUNCTION crm_private.av_is_live(a public.av_auction) RETURNS boolean
LANGUAGE sql STABLE SET search_path = '' AS $$
  SELECT CASE WHEN a.closes_on IS NOT NULL THEN a.closes_on >= crm_private.td_today()
              ELSE a.last_seen > now() - interval '10 days' END
$$;

CREATE OR REPLACE FUNCTION crm_private.av_row(a public.av_auction) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object(
    'id', a.id, 'source', a.source, 'title', a.title, 'asset_type', a.asset_type, 'country', a.country,
    'region', crm_private.av_region(a.country), 'location', a.location, 'seller', a.seller, 'seller_type', a.seller_type,
    'platform', a.platform, 'opens_on', a.opens_on, 'closes_on', a.closes_on, 'deposit_deadline', a.deposit_deadline,
    'days_left', CASE WHEN a.closes_on IS NULL THEN NULL ELSE a.closes_on - crm_private.td_today() END,
    'reserve_price', a.reserve_price, 'currency', a.currency, 'price_text', a.price_text, 'emd_text', a.emd_text,
    'official_url', a.official_url, 'image_url', a.image_url, 'verified', a.verified, 'verify_note', a.verify_note,
    'live', crm_private.av_is_live(a), 'stage', a.stage, 'assignee_id', a.assignee_id,
    'assignee', (SELECT e.name FROM public.employee e WHERE e.id = a.assignee_id), 'dedup_key', a.dedup_key,
    'also_listed', (SELECT count(*) FROM public.av_auction d WHERE d.duplicate_of = a.id),
    'contact_email', a.contact_email, 'first_seen', a.first_seen,
    'is_new', NOT (coalesce(crm_private.current_employee_id(), '00000000-0000-0000-0000-000000000000'::uuid) = ANY (a.viewed_by)))
$$;

-- Records the seller as a contact (one row per organisation).
CREATE OR REPLACE FUNCTION crm_private.av_contact_touch(a public.av_auction) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k text := crm_private.av_org_key(a.seller);
BEGIN
  IF k IS NULL THEN RETURN; END IF;
  INSERT INTO public.av_contact AS c (org, org_key, org_type, country, person, email, phone, website, auctions, last_auction_at)
  VALUES (left(a.seller, 200), k, a.seller_type, a.country, a.contact_name, a.contact_email, a.contact_phone,
          substring(a.official_url FROM '^(https?://[^/]+)'), 1, now())
  ON CONFLICT (org_key) DO UPDATE SET
    org_type = coalesce(c.org_type, EXCLUDED.org_type), country = coalesce(c.country, EXCLUDED.country),
    person = coalesce(EXCLUDED.person, c.person), email = coalesce(EXCLUDED.email, c.email), phone = coalesce(EXCLUDED.phone, c.phone),
    website = coalesce(c.website, EXCLUDED.website),
    auctions = (SELECT count(*) FROM public.av_auction x WHERE crm_private.av_org_key(x.seller) = k AND x.duplicate_of IS NULL),
    last_auction_at = now(), updated_at = now();
END $$;

-- =====================================================================================================================
-- 3. Browser functions (api_av_*)
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION public.api_av_list(p jsonb DEFAULT '{}') RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  today date := crm_private.td_today();
  q text := nullif(btrim(p->>'q'), '');
  lim int := least(greatest(coalesce((p->>'limit')::int, 50), 1), 200);
  off int := greatest(coalesce((p->>'offset')::int, 0), 0);
  status text := coalesce(nullif(p->>'status', ''), 'live');
  sort text := coalesce(nullif(p->>'sort', ''), 'closing');
  rows jsonb; total int;
BEGIN
  PERFORM crm_private.td_require();
  WITH f AS (
    SELECT a.* FROM public.av_auction a
     WHERE a.duplicate_of IS NULL
       AND (status = 'all' OR (status = 'live') = crm_private.av_is_live(a))
       AND (q IS NULL OR a.fts @@ plainto_tsquery('simple', q) OR a.title ILIKE '%' || q || '%')
       AND (nullif(p->>'region', '') IS NULL OR crm_private.av_region(a.country) = p->>'region')
       AND (nullif(p->>'country', '') IS NULL OR a.country = upper(p->>'country'))
       AND (nullif(p->>'asset_type', '') IS NULL OR a.asset_type = p->>'asset_type')
       AND (nullif(p->>'stage', '') IS NULL OR a.stage = p->>'stage')
       AND (nullif(p->>'source', '') IS NULL OR a.source = p->>'source')
       AND (coalesce((p->>'verified')::boolean, false) = false OR a.verified)
       AND (coalesce((p->>'new_today')::boolean, false) = false OR (a.first_seen AT TIME ZONE 'Asia/Kolkata')::date = today)
       AND (nullif(p->>'within', '') IS NULL OR (a.closes_on BETWEEN today AND today + (p->>'within')::int))
       AND (coalesce((p->>'open_only')::boolean, false) = false OR a.stage NOT IN ('skipped', 'lost', 'won', 'submitted'))
       AND (coalesce((p->>'show_skipped')::boolean, false) OR a.stage <> 'skipped' OR nullif(p->>'stage', '') = 'skipped')
  )
  SELECT (SELECT count(*) FROM f),
         coalesce((SELECT jsonb_agg(crm_private.av_row(x) ORDER BY
                     CASE WHEN sort = 'newest' THEN NULL ELSE coalesce(x.closes_on, today + 3650) END NULLS LAST,
                     CASE WHEN sort = 'price' THEN x.reserve_price END DESC NULLS LAST,
                     x.first_seen DESC, x.id DESC)
                     FROM (SELECT * FROM f ORDER BY
                             CASE WHEN sort = 'newest' THEN NULL ELSE coalesce(f.closes_on, today + 3650) END NULLS LAST,
                             CASE WHEN sort = 'price' THEN f.reserve_price END DESC NULLS LAST,
                             f.first_seen DESC, f.id DESC LIMIT lim OFFSET off) x), '[]')
    INTO total, rows;
  RETURN jsonb_build_object('rows', rows, 'total', total);
END $$;

CREATE OR REPLACE FUNCTION public.api_av_meta() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE today date := crm_private.td_today(); o jsonb;
BEGIN
  PERFORM crm_private.td_require();
  SELECT jsonb_build_object(
    'live', count(*) FILTER (WHERE l),
    'new_today', count(*) FILTER (WHERE (a.first_seen AT TIME ZONE 'Asia/Kolkata')::date = today),
    'closing_7', count(*) FILTER (WHERE a.closes_on BETWEEN today AND today + 7 AND a.stage NOT IN ('skipped', 'lost', 'won', 'submitted')),
    'verified', count(*) FILTER (WHERE l AND a.verified),
    'interested', count(*) FILTER (WHERE a.stage IN ('interested', 'preparing_bid')),
    'by_region', coalesce((SELECT jsonb_object_agg(r, n) FROM (SELECT crm_private.av_region(b.country) r, count(*) n FROM public.av_auction b
                   WHERE b.duplicate_of IS NULL AND crm_private.av_is_live(b) GROUP BY 1) s), '{}'),
    'by_type', coalesce((SELECT jsonb_object_agg(t, n) FROM (SELECT b.asset_type t, count(*) n FROM public.av_auction b
                   WHERE b.duplicate_of IS NULL AND crm_private.av_is_live(b) GROUP BY 1) s), '{}'))
    INTO o
    FROM (SELECT a.*, crm_private.av_is_live(a) l FROM public.av_auction a WHERE a.duplicate_of IS NULL) a;
  RETURN o || jsonb_build_object(
    'runs', coalesce((SELECT jsonb_agg(to_jsonb(r) - 'started_by' ORDER BY r.started_at DESC)
                        FROM (SELECT * FROM public.av_run ORDER BY started_at DESC LIMIT 10) r), '[]'),
    'last_official', (SELECT max(r.finished_at) FROM public.av_run r WHERE r.kind IN ('official', 'manual') AND r.status IN ('ok', 'partial')),
    'last_sweep', (SELECT max(r.finished_at) FROM public.av_run r WHERE r.kind = 'sweep' AND r.status IN ('ok', 'partial')),
    'can_manage', crm_private.td_can_manage());
END $$;

CREATE OR REPLACE FUNCTION public.api_av_summary() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE today date := crm_private.td_today();
BEGIN
  IF NOT crm_private.td_can_view() THEN RETURN NULL; END IF;
  RETURN (SELECT jsonb_build_object(
    'live', count(*) FILTER (WHERE crm_private.av_is_live(a)),
    'new_today', count(*) FILTER (WHERE (a.first_seen AT TIME ZONE 'Asia/Kolkata')::date = today),
    'closing_7', count(*) FILTER (WHERE a.closes_on BETWEEN today AND today + 7 AND a.stage NOT IN ('skipped', 'lost', 'won', 'submitted')))
    FROM public.av_auction a WHERE a.duplicate_of IS NULL);
END $$;

CREATE OR REPLACE FUNCTION public.api_av_get(p_id bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE a public.av_auction; me uuid := crm_private.current_employee_id();
BEGIN
  PERFORM crm_private.td_require();
  SELECT * INTO a FROM public.av_auction x WHERE x.id = p_id;
  IF a.id IS NULL THEN RAISE EXCEPTION 'Auction not found' USING ERRCODE = 'PT404'; END IF;
  IF me IS NOT NULL AND NOT (me = ANY (a.viewed_by)) THEN
    UPDATE public.av_auction x SET viewed_by = array_append(x.viewed_by, me) WHERE x.id = p_id;
  END IF;
  RETURN crm_private.av_row(a) || jsonb_build_object(
    'description', a.description, 'registration', a.registration, 'contact_name', a.contact_name, 'contact_phone', a.contact_phone,
    'other_links', a.other_links, 'notes', a.notes, 'skip_reason', a.skip_reason, 'task_id', a.task_id, 'updated_at', a.updated_at,
    'verified_at', a.verified_at, 'last_seen', a.last_seen, 'extra', a.extra,
    'duplicates', coalesce((SELECT jsonb_agg(jsonb_build_object('source', d.source, 'url', d.official_url, 'title', d.title))
                              FROM public.av_auction d WHERE d.duplicate_of = a.id), '[]'),
    'drafts', coalesce((SELECT jsonb_agg(jsonb_build_object('id', d.id, 'to_email', d.to_email, 'subject', d.subject, 'body', d.body,
                              'created_at', d.created_at, 'by', (SELECT e.name FROM public.employee e WHERE e.id = d.created_by)) ORDER BY d.created_at DESC)
                          FROM public.av_draft d WHERE d.auction_id = a.id), '[]'),
    'history', coalesce((SELECT jsonb_agg(jsonb_build_object('field', h.field, 'old', h.old_value, 'new', h.new_value, 'at', h.at,
                              'by', (SELECT e.name FROM public.employee e WHERE e.id = h.actor)) ORDER BY h.at DESC)
                          FROM (SELECT * FROM public.av_history h WHERE h.auction_id = a.id ORDER BY h.at DESC LIMIT 30) h), '[]'));
END $$;

CREATE OR REPLACE FUNCTION public.api_av_save(p_id bigint, p_patch jsonb, p_expected timestamptz DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  a public.av_auction; me uuid := crm_private.current_employee_id();
  n_stage text; n_reason text; n_asg uuid; n_notes text; due timestamptz; tid uuid; created boolean := false;
BEGIN
  PERFORM crm_private.td_require();
  SELECT * INTO a FROM public.av_auction x WHERE x.id = p_id FOR UPDATE;
  IF a.id IS NULL THEN RAISE EXCEPTION 'Auction not found' USING ERRCODE = 'PT404'; END IF;
  IF p_expected IS NOT NULL AND date_trunc('milliseconds', a.updated_at) <> date_trunc('milliseconds', p_expected) THEN
    RAISE EXCEPTION 'Someone else changed this auction just now. It has been reloaded.' USING ERRCODE = 'PT409';
  END IF;
  n_stage := CASE WHEN p_patch ? 'stage' THEN p_patch->>'stage' ELSE a.stage END;
  n_reason := CASE WHEN p_patch ? 'skip_reason' THEN nullif(btrim(p_patch->>'skip_reason'), '') ELSE a.skip_reason END;
  n_asg := CASE WHEN p_patch ? 'assignee_id' THEN nullif(p_patch->>'assignee_id', '')::uuid ELSE a.assignee_id END;
  n_notes := CASE WHEN p_patch ? 'notes' THEN left(p_patch->>'notes', 4000) ELSE a.notes END;
  IF n_stage NOT IN ('new', 'reviewing', 'interested', 'preparing_bid', 'submitted', 'won', 'lost', 'skipped') THEN
    RAISE EXCEPTION 'Unknown stage' USING ERRCODE = 'PT422';
  END IF;
  IF n_stage = 'skipped' AND n_reason IS NULL THEN RAISE EXCEPTION 'Add a reason for skipping' USING ERRCODE = 'PT422'; END IF;
  IF n_stage <> 'skipped' THEN n_reason := NULL; END IF;
  IF n_asg IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.employee e WHERE e.id = n_asg AND e.active) THEN
    RAISE EXCEPTION 'That person is not an active employee' USING ERRCODE = 'PT422';
  END IF;
  IF n_stage <> a.stage THEN
    INSERT INTO public.av_history (auction_id, field, old_value, new_value, actor) VALUES (p_id, 'stage', a.stage, n_stage, me);
  END IF;
  IF n_asg IS DISTINCT FROM a.assignee_id THEN
    INSERT INTO public.av_history (auction_id, field, old_value, new_value, actor)
    VALUES (p_id, 'assignee', (SELECT e.name FROM public.employee e WHERE e.id = a.assignee_id),
            (SELECT e.name FROM public.employee e WHERE e.id = n_asg), me);
  END IF;
  tid := a.task_id;
  IF n_stage IN ('interested', 'preparing_bid') AND tid IS NULL AND coalesce(a.deposit_deadline, a.closes_on) IS NOT NULL
     AND to_regclass('public.task') IS NOT NULL THEN
    due := greatest((coalesce(a.deposit_deadline, a.closes_on) - 3)::timestamp + time '10:00',
                    (crm_private.td_today())::timestamp + time '10:00') AT TIME ZONE 'Asia/Kolkata';
    EXECUTE 'INSERT INTO public.task (title, description, assigned_to, created_by, status, due_date)
             VALUES ($1, $2, $3, $4, ''pending'', $5) RETURNING id'
      INTO tid
      USING left(CASE WHEN a.deposit_deadline IS NOT NULL THEN 'Auction deposit due ' || to_char(a.deposit_deadline, 'DD Mon YYYY')
                      ELSE 'Auction closes ' || to_char(a.closes_on, 'DD Mon YYYY') END || ': ' || a.title, 200),
            coalesce(a.seller || E'\n', '') || a.official_url || E'\nOpen in the CRM: Tenders > Aviation auctions',
            coalesce(n_asg, me), me, due;
    created := tid IS NOT NULL;
  END IF;
  UPDATE public.av_auction x SET stage = n_stage, skip_reason = n_reason, assignee_id = n_asg, notes = n_notes,
         task_id = tid, updated_at = now()
   WHERE x.id = p_id RETURNING * INTO a;
  RETURN crm_private.av_row(a) || jsonb_build_object('notes', a.notes, 'skip_reason', a.skip_reason, 'task_id', a.task_id,
    'updated_at', a.updated_at, 'task_created', created);
END $$;

-- Stores an inquiry draft (nothing is sent) and marks the seller as contacted-in-draft.
CREATE OR REPLACE FUNCTION public.api_av_draft_save(p_id bigint, p_to text, p_subject text, p_body text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE a public.av_auction; d public.av_draft;
BEGIN
  PERFORM crm_private.td_require();
  SELECT * INTO a FROM public.av_auction x WHERE x.id = p_id;
  IF a.id IS NULL THEN RAISE EXCEPTION 'Auction not found' USING ERRCODE = 'PT404'; END IF;
  IF nullif(btrim(p_subject), '') IS NULL OR nullif(btrim(p_body), '') IS NULL THEN
    RAISE EXCEPTION 'Add a subject and a message' USING ERRCODE = 'PT422';
  END IF;
  IF nullif(btrim(p_to), '') IS NOT NULL AND btrim(p_to) !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
    RAISE EXCEPTION 'That email address does not look right' USING ERRCODE = 'PT422';
  END IF;
  INSERT INTO public.av_draft (auction_id, to_email, subject, body, created_by)
  VALUES (p_id, nullif(btrim(p_to), ''), left(btrim(p_subject), 300), left(p_body, 8000), crm_private.current_employee_id())
  RETURNING * INTO d;
  UPDATE public.av_contact c SET last_draft_at = now(), updated_at = now() WHERE c.org_key = crm_private.av_org_key(a.seller);
  INSERT INTO public.av_history (auction_id, field, old_value, new_value, actor)
  VALUES (p_id, 'draft', NULL, d.subject, crm_private.current_employee_id());
  RETURN jsonb_build_object('id', d.id, 'created_at', d.created_at);
END $$;

CREATE OR REPLACE FUNCTION public.api_av_contacts(p_q text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.td_require();
  RETURN coalesce((SELECT jsonb_agg(to_jsonb(c) - 'org_key' || jsonb_build_object('region', crm_private.av_region(c.country))
                     ORDER BY c.last_draft_at DESC NULLS LAST, c.last_auction_at DESC NULLS LAST)
                     FROM (SELECT * FROM public.av_contact c
                            WHERE nullif(btrim(p_q), '') IS NULL OR c.org ILIKE '%' || btrim(p_q) || '%' OR c.email ILIKE '%' || btrim(p_q) || '%'
                            ORDER BY c.last_draft_at DESC NULLS LAST, c.last_auction_at DESC NULLS LAST LIMIT 300) c), '[]');
END $$;

CREATE OR REPLACE FUNCTION public.api_av_contact_save(p_id bigint, p_patch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE c public.av_contact;
BEGIN
  PERFORM crm_private.td_require();
  IF p_patch ? 'email' AND nullif(btrim(p_patch->>'email'), '') IS NOT NULL AND btrim(p_patch->>'email') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
    RAISE EXCEPTION 'That email address does not look right' USING ERRCODE = 'PT422';
  END IF;
  UPDATE public.av_contact x SET
    person = CASE WHEN p_patch ? 'person' THEN nullif(btrim(p_patch->>'person'), '') ELSE x.person END,
    email = CASE WHEN p_patch ? 'email' THEN nullif(btrim(p_patch->>'email'), '') ELSE x.email END,
    phone = CASE WHEN p_patch ? 'phone' THEN nullif(btrim(p_patch->>'phone'), '') ELSE x.phone END,
    notes = CASE WHEN p_patch ? 'notes' THEN left(p_patch->>'notes', 2000) ELSE x.notes END,
    updated_at = now()
   WHERE x.id = p_id RETURNING * INTO c;
  IF c.id IS NULL THEN RAISE EXCEPTION 'Contact not found' USING ERRCODE = 'PT404'; END IF;
  RETURN to_jsonb(c) - 'org_key';
END $$;

-- "Check now": Admin / Tenders managers, at most once an hour.
CREATE OR REPLACE FUNCTION public.api_av_refresh_claim() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.td_require(true);
  IF EXISTS (SELECT 1 FROM public.av_run r WHERE r.kind IN ('official', 'manual') AND r.started_at > now() - interval '1 hour') THEN
    RAISE EXCEPTION 'Checked less than an hour ago. Try again later.' USING ERRCODE = 'PT429';
  END IF;
  RETURN jsonb_build_object('ok', true, 'employee_id', crm_private.current_employee_id());
END $$;

-- =====================================================================================================================
-- 4. Edge Function functions (svc_av_*)
-- =====================================================================================================================
-- official: once a day (manual always; a run already going = skip). sweep: Mon-Sat 10:45-17:00 IST, once per day.
CREATE OR REPLACE FUNCTION public.svc_av_run_begin(p_kind text, p_by uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r public.av_run; now_ist timestamp := now() AT TIME ZONE 'Asia/Kolkata'; today date := crm_private.td_today();
BEGIN
  IF p_kind NOT IN ('official', 'manual', 'sweep') THEN RAISE EXCEPTION 'unknown kind' USING ERRCODE = 'PT422'; END IF;
  -- a run older than 30 minutes that never finished is closed as an error
  UPDATE public.av_run x SET status = 'error', finished_at = now(), error = coalesce(x.error, 'did not finish')
   WHERE x.status = 'running' AND x.started_at < now() - interval '30 minutes';
  IF p_kind = 'sweep' THEN
    IF extract(isodow FROM now_ist) = 7 OR now_ist::time NOT BETWEEN time '10:45' AND time '17:00' THEN
      RETURN jsonb_build_object('skip', true, 'reason', 'outside the Mac window');
    END IF;
    IF EXISTS (SELECT 1 FROM public.av_run x WHERE x.kind = 'sweep' AND (x.started_at AT TIME ZONE 'Asia/Kolkata')::date = today
                AND (x.status IN ('running', 'ok', 'partial') OR (SELECT count(*) FROM public.av_run y WHERE y.kind = 'sweep'
                     AND (y.started_at AT TIME ZONE 'Asia/Kolkata')::date = today) >= 3)) THEN
      RETURN jsonb_build_object('skip', true, 'reason', 'already done today');
    END IF;
  ELSE
    IF EXISTS (SELECT 1 FROM public.av_run x WHERE x.kind IN ('official', 'manual') AND x.status = 'running') THEN
      RETURN jsonb_build_object('skip', true, 'reason', 'a check is already running');
    END IF;
    IF p_kind = 'official' AND EXISTS (SELECT 1 FROM public.av_run x WHERE x.kind IN ('official', 'manual')
         AND x.status IN ('ok', 'partial') AND (x.started_at AT TIME ZONE 'Asia/Kolkata')::date = today) THEN
      RETURN jsonb_build_object('skip', true, 'reason', 'already checked today');
    END IF;
  END IF;
  INSERT INTO public.av_run (kind, started_by) VALUES (p_kind, p_by) RETURNING * INTO r;
  RETURN jsonb_build_object('run_id', r.id, 'kind', r.kind,
    'known', CASE WHEN p_kind = 'sweep' THEN coalesce((SELECT jsonb_agg(jsonb_build_object('title', left(a.title, 120), 'url', a.official_url, 'closes_on', a.closes_on))
                    FROM (SELECT * FROM public.av_auction a WHERE a.duplicate_of IS NULL AND a.source <> 'news' AND crm_private.av_is_live(a)
                           ORDER BY a.first_seen DESC LIMIT 150) a), '[]') END,
    'leads', CASE WHEN p_kind = 'sweep' THEN coalesce((SELECT jsonb_agg(jsonb_build_object('title', left(a.title, 160), 'url', a.official_url, 'outlet', a.extra->>'outlet'))
                    FROM (SELECT * FROM public.av_auction a WHERE a.source = 'news' AND a.duplicate_of IS NULL AND a.stage <> 'skipped'
                           AND a.first_seen > now() - interval '7 days' ORDER BY a.first_seen DESC LIMIT 30) a), '[]') END);
END $$;

-- Upserts items from one source. Each item: {source_key, title, asset_type, country, location, seller, seller_type, platform,
-- opens_on, closes_on, deposit_deadline, reserve_price, currency, price_text, emd_text, registration, contact_name,
-- contact_email, contact_phone, official_url, other_links[], image_url, description, dedup_key, verified, verify_note, extra}
CREATE OR REPLACE FUNCTION public.svc_av_save(p_run bigint, p_source text, p_items jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  it jsonb; a public.av_auction; old public.av_auction; n_new int := 0; n_upd int := 0; dup bigint; k text; dk text;
  t text; new_ids bigint[] := '{}';
BEGIN
  IF p_source NOT IN ('gsa', 'ibbi', 'hgp', 'news', 'web') THEN RAISE EXCEPTION 'unknown source' USING ERRCODE = 'PT422'; END IF;
  FOR it IN SELECT * FROM jsonb_array_elements(coalesce(p_items, '[]')) LOOP
    k := left(nullif(btrim(it->>'source_key'), ''), 500);
    IF k IS NULL OR nullif(btrim(it->>'title'), '') IS NULL OR coalesce(it->>'official_url', '') !~ '^https?://' THEN CONTINUE; END IF;
    t := CASE WHEN it->>'asset_type' IN ('aircraft', 'helicopter', 'engine', 'apu', 'landing_gear', 'avionics', 'parts', 'ground_equipment', 'other')
              THEN it->>'asset_type' ELSE 'parts' END;
    dk := nullif(upper(regexp_replace(coalesce(it->>'dedup_key', ''), '[^A-Za-z0-9]', '', 'g')), '');
    SELECT * INTO old FROM public.av_auction x WHERE x.source = p_source AND x.source_key = k;
    IF old.id IS NULL THEN
      -- the same asset from another source (same serial / registration, closing within 3 days) = duplicate
      dup := NULL;
      IF dk IS NOT NULL AND length(dk) >= 4 THEN
        SELECT x.id INTO dup FROM public.av_auction x
         WHERE x.dedup_key = dk AND x.duplicate_of IS NULL AND x.source <> p_source
           AND (x.closes_on IS NULL OR nullif(it->>'closes_on', '') IS NULL OR abs(x.closes_on - (it->>'closes_on')::date) <= 3)
         ORDER BY x.verified DESC, x.id LIMIT 1;
      END IF;
      IF dup IS NULL THEN       -- same official link already known from another source
        SELECT x.id INTO dup FROM public.av_auction x
         WHERE x.official_url = it->>'official_url' AND x.source <> p_source AND x.duplicate_of IS NULL LIMIT 1;
      END IF;
      INSERT INTO public.av_auction (source, source_key, dedup_key, duplicate_of, title, asset_type, country, location, seller,
        seller_type, platform, opens_on, closes_on, deposit_deadline, reserve_price, currency, price_text, emd_text, registration,
        contact_name, contact_email, contact_phone, official_url, other_links, image_url, description, verified, verify_note,
        verified_at, extra)
      VALUES (p_source, k, dk, dup, left(btrim(it->>'title'), 400), t, nullif(upper(left(it->>'country', 2)), ''),
        left(it->>'location', 300), left(it->>'seller', 200), left(it->>'seller_type', 40), left(it->>'platform', 200),
        nullif(it->>'opens_on', '')::date, nullif(it->>'closes_on', '')::date, nullif(it->>'deposit_deadline', '')::date,
        nullif(it->>'reserve_price', '')::numeric, nullif(upper(left(it->>'currency', 3)), ''), left(it->>'price_text', 200),
        left(it->>'emd_text', 200), left(it->>'registration', 1500), left(it->>'contact_name', 200), left(it->>'contact_email', 200),
        left(it->>'contact_phone', 100), left(it->>'official_url', 1000), coalesce(it->'other_links', '[]'),
        left(it->>'image_url', 1000), left(it->>'description', 4000), coalesce((it->>'verified')::boolean, false),
        left(it->>'verify_note', 300), CASE WHEN coalesce((it->>'verified')::boolean, false) THEN now() END,
        coalesce(it->'extra', '{}'))
      RETURNING * INTO a;
      IF dup IS NULL THEN n_new := n_new + 1; new_ids := new_ids || a.id; END IF;
      -- the web search found the official notice behind a news lead: the lead now points to it
      IF dup IS NULL AND it->'extra' ? 'news_url' THEN
        UPDATE public.av_auction x SET duplicate_of = a.id
         WHERE x.source = 'news' AND x.official_url = it->'extra'->>'news_url' AND x.duplicate_of IS NULL;
      END IF;
      IF p_source <> 'news' THEN PERFORM crm_private.av_contact_touch(a); END IF;
    ELSE
      UPDATE public.av_auction x SET
        title = left(btrim(it->>'title'), 400), asset_type = t, last_seen = now(),
        closes_on = coalesce(nullif(it->>'closes_on', '')::date, x.closes_on),
        opens_on = coalesce(nullif(it->>'opens_on', '')::date, x.opens_on),
        deposit_deadline = coalesce(nullif(it->>'deposit_deadline', '')::date, x.deposit_deadline),
        reserve_price = coalesce(nullif(it->>'reserve_price', '')::numeric, x.reserve_price),
        price_text = coalesce(left(it->>'price_text', 200), x.price_text),
        contact_name = coalesce(left(it->>'contact_name', 200), x.contact_name),
        contact_email = coalesce(left(it->>'contact_email', 200), x.contact_email),
        contact_phone = coalesce(left(it->>'contact_phone', 100), x.contact_phone),
        image_url = coalesce(left(it->>'image_url', 1000), x.image_url),
        description = coalesce(left(it->>'description', 4000), x.description),
        verified = x.verified OR coalesce((it->>'verified')::boolean, false),
        verified_at = CASE WHEN NOT x.verified AND coalesce((it->>'verified')::boolean, false) THEN now() ELSE x.verified_at END,
        verify_note = coalesce(left(it->>'verify_note', 300), x.verify_note),
        dedup_key = coalesce(x.dedup_key, dk)
       WHERE x.id = old.id RETURNING * INTO a;
      IF a.closes_on IS DISTINCT FROM old.closes_on THEN
        INSERT INTO public.av_history (auction_id, field, old_value, new_value) VALUES (a.id, 'closes_on', old.closes_on::text, a.closes_on::text);
      END IF;
      IF a.reserve_price IS DISTINCT FROM old.reserve_price THEN
        INSERT INTO public.av_history (auction_id, field, old_value, new_value) VALUES (a.id, 'reserve_price', old.reserve_price::text, a.reserve_price::text);
      END IF;
      n_upd := n_upd + 1;
    END IF;
  END LOOP;
  UPDATE public.av_run r SET new_count = r.new_count + n_new, updated_count = r.updated_count + n_upd,
         counts = r.counts || jsonb_build_object(p_source, jsonb_build_object('read', jsonb_array_length(coalesce(p_items, '[]')), 'new', n_new))
   WHERE r.id = p_run;
  RETURN jsonb_build_object('new', n_new, 'updated', n_upd, 'new_ids', to_jsonb(new_ids));
END $$;

-- Finishes a run; returns the push for new verified auctions (one message per run).
CREATE OR REPLACE FUNCTION public.svc_av_run_finish(p_run bigint, p_status text, p_error text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r public.av_run; n int; top text; push jsonb := NULL;
BEGIN
  IF p_status NOT IN ('ok', 'partial', 'skipped', 'error') THEN p_status := 'error'; END IF;
  UPDATE public.av_run x SET status = p_status, finished_at = now(), error = left(p_error, 500) WHERE x.id = p_run RETURNING * INTO r;
  IF r.id IS NULL THEN RETURN jsonb_build_object('status', 'missing'); END IF;
  SELECT count(*), (array_agg(a.title ORDER BY a.closes_on NULLS LAST))[1] INTO n, top
    FROM public.av_auction a WHERE a.first_seen >= r.started_at AND a.duplicate_of IS NULL AND a.verified AND crm_private.av_is_live(a);
  IF n > 0 THEN
    IF to_regclass('public.amazon_push_subs') IS NOT NULL THEN
      EXECUTE $q$
        SELECT coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'endpoint', s.endpoint, 'keys', jsonb_build_object('p256dh', s.p256dh, 'auth', s.auth))), '[]')
          FROM public.amazon_push_subs s JOIN public.employee e ON e.id = s.employee_id
         WHERE e.active AND (e.department::text = 'Admin' OR EXISTS (SELECT 1 FROM public.td_access a WHERE a.employee_id = e.id)) $q$
        INTO push;
    END IF;
    push := jsonb_build_object(
      'title', CASE WHEN n = 1 THEN 'New aviation auction' ELSE n || ' new aviation auctions' END,
      'body', left(top, 120) || CASE WHEN n > 1 THEN ' and ' || (n - 1) || ' more' ELSE '' END || '. Tap to open.',
      'url', 'https://crm.weoneaviation.in/#/tenders?src=av&new=1', 'tag', 'av-' || r.id,
      'subs', coalesce(push, '[]'),
      'vapid_keys', (SELECT d.decrypted_secret FROM vault.decrypted_secrets d WHERE d.name = 'crm_vapid_keys' LIMIT 1));
  END IF;
  RETURN jsonb_build_object('status', r.status, 'new_verified', n, 'push', push);
END $$;

CREATE OR REPLACE FUNCTION public.svc_av_secrets() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('gsa_key', (SELECT d.decrypted_secret FROM vault.decrypted_secrets d WHERE d.name = 'crm_gsa_api_key' LIMIT 1))
$$;

-- =====================================================================================================================
-- 5. Vault page: optional GSA (api.data.gov) key next to the TenderDetail entry
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION public.api_av_gsa_key_save(p_key text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v text := btrim(coalesce(p_key, ''));
BEGIN
  IF NOT crm_private.is_admin() THEN RAISE EXCEPTION 'Only Admin can change keys' USING ERRCODE = 'PT403'; END IF;
  IF v !~ '^[A-Za-z0-9]{30,60}$' THEN RAISE EXCEPTION 'That does not look like an api.data.gov key' USING ERRCODE = 'PT422'; END IF;
  IF EXISTS (SELECT 1 FROM vault.secrets s WHERE s.name = 'crm_gsa_api_key') THEN
    PERFORM vault.update_secret((SELECT s.id FROM vault.secrets s WHERE s.name = 'crm_gsa_api_key'), v);
  ELSE
    PERFORM vault.create_secret(v, 'crm_gsa_api_key', 'GSA Auctions feed key (api.data.gov), used by Aviation auctions');
  END IF;
  RETURN jsonb_build_object('ok', true, 'last4', right(v, 4));
END $$;
CREATE OR REPLACE FUNCTION public.api_av_gsa_key_remove() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT crm_private.is_admin() THEN RAISE EXCEPTION 'Only Admin can change keys' USING ERRCODE = 'PT403'; END IF;
  DELETE FROM vault.secrets s WHERE s.name = 'crm_gsa_api_key';
END $$;

DO $$
BEGIN
  IF to_regprocedure('public.api_vault_overview_pre165()') IS NULL AND to_regprocedure('public.api_vault_overview()') IS NOT NULL THEN
    ALTER FUNCTION public.api_vault_overview() RENAME TO api_vault_overview_pre165;
  END IF;
END $$;
DO $$
BEGIN
  IF to_regprocedure('public.api_vault_overview_pre165()') IS NOT NULL THEN
    EXECUTE $f$
      CREATE OR REPLACE FUNCTION public.api_vault_overview() RETURNS jsonb
      LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $b$
      DECLARE o jsonb := public.api_vault_overview_pre165();
      BEGIN
        RETURN o || jsonb_build_object('aviation_auctions', jsonb_build_object('gsa_key', crm_private.vault_meta('crm_gsa_api_key')));
      END $b$;
      REVOKE ALL ON FUNCTION public.api_vault_overview() FROM PUBLIC, anon;
      GRANT EXECUTE ON FUNCTION public.api_vault_overview() TO authenticated;
      REVOKE ALL ON FUNCTION public.api_vault_overview_pre165() FROM PUBLIC, anon, authenticated;
    $f$;
  END IF;
END $$;

-- =====================================================================================================================
-- 6. Schedule: 06:15 IST (00:45 UTC), official sources. The Mac sweep is started by the Mac helper itself.
-- =====================================================================================================================
DO $$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL AND to_regnamespace('net') IS NOT NULL THEN
    PERFORM cron.schedule('crm-aviation-auctions', '45 0 * * *', $c$
      SELECT net.http_post(url := 'https://syytqcadmtgowckdnbqh.supabase.co/functions/v1/aviation-auctions',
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
            WHERE n.nspname = 'public' AND p.proname LIKE 'api\_av\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'public' AND p.proname LIKE 'svc\_av\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
  END LOOP;
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'crm_private' AND p.proname LIKE 'av\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
END $$;
