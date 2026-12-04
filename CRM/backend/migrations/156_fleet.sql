-- 156: Fleet (sidebar > Growth > Fleet). The charter desk's private view of India's non-scheduled fleet: where every aircraft
-- on the DGCA NSOP list is now, where it usually stays, who to call, and the desk's own memory of every operator.
-- Internal only: nothing here is shown to customers.
--
--   DGCA NSOP list (seed 156b)  ->  fleet_operator + fleet_aircraft
--   pg_cron once a day, 05:30 IST (or the Refresh button)  ->  crm-fleet Edge Function  ->  svc_fleet_plan (due? budget left?)
--     ->  adsb.lol /v2/point (free, ODbL, 10 circles of 250 nm cover 97 % of India)  ->  svc_fleet_ingest (VT- aircraft only)
--     ->  takeoff / landing events in fleet_flight, live position + short trail on fleet_aircraft
--   svc_fleet_settle: an aircraft that goes quiet near an airport has landed there; elsewhere it is "out of coverage"
--   svc_fleet_rebuild_homes (after each full check): usual base learned from where each aircraft spends its nights
--   Light on the free tiers: 1 Edge Function call + 10 adsb.lol calls a day, no polling from the browser.
--   The desk adds what no radio can: "Operator confirmed" status, notes, quotes, won / lost
--
-- Nothing in Leads, Academy, ADS, Amazon or WhatsApp is changed. Re-runnable: safe to paste into the SQL Editor again.
-- Rollback: 156_fleet_down.sql.

CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA extensions;

-- =====================================================================================================================
-- 1. Tables
-- =====================================================================================================================
CREATE TABLE IF NOT EXISTS public.fleet_access (
  employee_id uuid PRIMARY KEY REFERENCES public.employee(id) ON DELETE CASCADE,
  can_manage boolean NOT NULL DEFAULT false,            -- settings, edit operators and places (otherwise: view, call, notes, status)
  added_by uuid, created_at timestamptz NOT NULL DEFAULT now());

CREATE TABLE IF NOT EXISTS public.fleet_settings (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  enabled boolean NOT NULL DEFAULT true,
  source_url text NOT NULL DEFAULT 'https://api.adsb.lol',          -- or the office receiver / a proxy later (same /v2 API)
  sweep_minutes int NOT NULL DEFAULT 30 CHECK (sweep_minutes BETWEEN 10 AND 240),
  active_from time NOT NULL DEFAULT '05:30', active_to time NOT NULL DEFAULT '23:30',     -- Asia/Kolkata
  daily_calls int NOT NULL DEFAULT 100 CHECK (daily_calls BETWEEN 10 AND 100000),        -- adsb.lol: 500 a day without a key
  stale_minutes int NOT NULL DEFAULT 20 CHECK (stale_minutes BETWEEN 5 AND 180),
  circles jsonb NOT NULL DEFAULT '[[26.5,76.5],[23.5,84.0],[18.5,77.5],[33.5,76.5],[12.0,77.0],[24.0,72.5],[27.0,92.5],[20.0,81.0],[27.5,78.5],[23.0,89.0]]',
  min_runway jsonb NOT NULL DEFAULT '{"jet": 4500, "turboprop": 2500, "piston": 1800}',   -- desk rule of thumb, feet
  cruise_kmh jsonb NOT NULL DEFAULT '{"jet": 750, "turboprop": 450, "piston": 250, "helicopter": 220, "balloon": 0}',
  calls_day date, calls_today int NOT NULL DEFAULT 0,
  last_sweep_at timestamptz, last_ok_at timestamptz, last_error text, last_error_at timestamptz,
  last_seen int, last_matched int, last_ms int, sweep_pending_since timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now(), updated_by uuid);
INSERT INTO public.fleet_settings (id) VALUES (true) ON CONFLICT (id) DO NOTHING;
ALTER TABLE public.fleet_settings ADD COLUMN IF NOT EXISTS tracking_since timestamptz;   -- first good check: "not seen for 60 days" means something only after that

CREATE TABLE IF NOT EXISTS public.fleet_list_import (
  id int PRIMARY KEY,
  list_date date NOT NULL, source_name text NOT NULL,
  operators int, aircraft int, diff jsonb,
  applied_at timestamptz, created_by uuid, created_at timestamptz NOT NULL DEFAULT now());

CREATE TABLE IF NOT EXISTS public.fleet_place (
  id serial PRIMARY KEY,
  ident text NOT NULL UNIQUE, code text NOT NULL, iata text, name text NOT NULL, city text,
  kind text NOT NULL CHECK (kind IN ('airport', 'airstrip', 'heliport')),
  lat double precision NOT NULL, lon double precision NOT NULL,
  runway_ft int, major boolean NOT NULL DEFAULT false,
  approx boolean NOT NULL DEFAULT false,                -- position not from a published source: the desk can correct it
  edited boolean NOT NULL DEFAULT false, source text,
  created_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.fleet_place ADD COLUMN IF NOT EXISTS state text;      -- ISO 3166-2 (IN-DL, IN-MM, ...) for the Region filter
CREATE INDEX IF NOT EXISTS fleet_place_latlon_idx ON public.fleet_place (lat, lon);
CREATE INDEX IF NOT EXISTS fleet_place_search_idx ON public.fleet_place USING gin ((lower(name || ' ' || coalesce(city, '') || ' ' || code || ' ' || coalesce(iata, ''))) extensions.gin_trgm_ops);

CREATE TABLE IF NOT EXISTS public.fleet_operator (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  name_key text GENERATED ALWAYS AS (lower(regexp_replace(name, '[^A-Za-z0-9]+', '', 'g'))) STORED UNIQUE,
  dgca_sno int, address text, city text,
  phones text[] NOT NULL DEFAULT '{}', emails text[] NOT NULL DEFAULT '{}',
  aop_no text, aop_valid_until date,
  on_dgca_list boolean NOT NULL DEFAULT true, list_import_id int,
  desk_contact text, desk_phone text, desk_whatsapp text,  -- the person the desk actually reaches (added by the desk)
  partner boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());

CREATE TABLE IF NOT EXISTS public.fleet_aircraft (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reg text NOT NULL UNIQUE CHECK (reg ~ '^VT-[A-Z0-9]{2,4}$'),
  operator_id uuid NOT NULL REFERENCES public.fleet_operator(id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('FW', 'RW', 'B')),
  model text NOT NULL,
  class text NOT NULL CHECK (class IN ('jet', 'turboprop', 'piston', 'helicopter', 'balloon')),
  seats int, seats_note text CHECK (seats_note IN ('cargo', 'aerial')),
  on_dgca_list boolean NOT NULL DEFAULT true, list_import_id int,
  hex text UNIQUE,                                       -- 24-bit ICAO address, learned from the first sighting
  icao_type text,
  -- live (from ADS-B)
  state text NOT NULL DEFAULT 'unseen' CHECK (state IN ('unseen', 'air', 'ground', 'lost')),
  lat double precision, lon double precision, alt_ft int, gs_kt int, track int, callsign text,
  seen_at timestamptz,                                   -- last ADS-B message
  place_id int REFERENCES public.fleet_place(id),        -- where it is parked (ground) / probably near (lost)
  place_since timestamptz,
  trail jsonb NOT NULL DEFAULT '[]',                     -- current flight: [[lon, lat, alt_ft, epoch], ...] (max 60)
  -- learned / desk
  home_place_id int REFERENCES public.fleet_place(id), home_source text CHECK (home_source IN ('learned', 'operator_city', 'desk')),
  home_nights int NOT NULL DEFAULT 0,
  desk_state text CHECK (desk_state IN ('available', 'busy', 'maintenance')),
  desk_place_id int REFERENCES public.fleet_place(id), desk_note text, desk_at timestamptz, desk_by uuid,
  hidden boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS fleet_aircraft_operator_idx ON public.fleet_aircraft (operator_id);

CREATE TABLE IF NOT EXISTS public.fleet_flight (
  id bigserial PRIMARY KEY,
  aircraft_id uuid NOT NULL REFERENCES public.fleet_aircraft(id) ON DELETE CASCADE,
  from_place_id int REFERENCES public.fleet_place(id), to_place_id int REFERENCES public.fleet_place(id),
  off_at timestamptz NOT NULL, on_at timestamptz,
  max_alt_ft int, callsign text,
  ended text CHECK (ended IN ('landed', 'lost')));
CREATE INDEX IF NOT EXISTS fleet_flight_aircraft_idx ON public.fleet_flight (aircraft_id, off_at DESC);
CREATE INDEX IF NOT EXISTS fleet_flight_recent_idx ON public.fleet_flight (on_at DESC) WHERE on_at IS NOT NULL;

-- One row per aircraft per day it was seen parked: with one check a day this is what teaches the usual base.
CREATE TABLE IF NOT EXISTS public.fleet_sighting (
  aircraft_id uuid NOT NULL REFERENCES public.fleet_aircraft(id) ON DELETE CASCADE,
  day date NOT NULL, place_id int NOT NULL REFERENCES public.fleet_place(id),
  PRIMARY KEY (aircraft_id, day));

CREATE TABLE IF NOT EXISTS public.fleet_note (
  id bigserial PRIMARY KEY,
  operator_id uuid NOT NULL REFERENCES public.fleet_operator(id) ON DELETE CASCADE,
  aircraft_id uuid REFERENCES public.fleet_aircraft(id) ON DELETE SET NULL,
  lead_id uuid,                                          -- plain id: Leads stays untouched
  kind text NOT NULL DEFAULT 'note' CHECK (kind IN ('note', 'call', 'no_answer', 'quote', 'won', 'lost')),
  body text CHECK (body IS NULL OR length(body) <= 2000),
  amount numeric(12, 0) CHECK (amount IS NULL OR amount >= 0),          -- rupees, as the operator quoted
  route text CHECK (route IS NULL OR length(route) <= 120),
  created_by uuid, created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS fleet_note_operator_idx ON public.fleet_note (operator_id, created_at DESC);
ALTER TABLE public.fleet_note ADD COLUMN IF NOT EXISTS from_place_id int REFERENCES public.fleet_place(id);
ALTER TABLE public.fleet_note ADD COLUMN IF NOT EXISTS to_place_id int REFERENCES public.fleet_place(id);
ALTER TABLE public.fleet_note ADD COLUMN IF NOT EXISTS km int;          -- great-circle distance of the quoted trip (quote memory)
ALTER TABLE public.fleet_note ADD COLUMN IF NOT EXISTS size text;       -- light / midsize / supermid / heavy / airliner / single / twin (from the screen)
CREATE INDEX IF NOT EXISTS fleet_note_lead_idx ON public.fleet_note (lead_id) WHERE lead_id IS NOT NULL;

-- Aircraft considered for a Book My Charter lead: shortlisted -> asked -> quoted -> won / lost. Leads itself is never changed.
CREATE TABLE IF NOT EXISTS public.fleet_pick (
  lead_id uuid NOT NULL,
  aircraft_id uuid NOT NULL REFERENCES public.fleet_aircraft(id) ON DELETE CASCADE,
  state text NOT NULL DEFAULT 'shortlisted' CHECK (state IN ('shortlisted', 'asked', 'quoted', 'won', 'lost')),
  amount numeric(12, 0) CHECK (amount IS NULL OR amount >= 0),
  created_by uuid, created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (lead_id, aircraft_id));

-- Empty-leg offers: draft (desk) -> confirmed (operator said yes) -> published (may be shown on bookmycharter.in). Never public before.
CREATE TABLE IF NOT EXISTS public.fleet_offer (
  id bigserial PRIMARY KEY,
  aircraft_id uuid NOT NULL REFERENCES public.fleet_aircraft(id) ON DELETE CASCADE,
  from_place_id int NOT NULL REFERENCES public.fleet_place(id), to_place_id int NOT NULL REFERENCES public.fleet_place(id),
  date_from date NOT NULL, date_to date NOT NULL CHECK (date_to >= date_from),
  seats int CHECK (seats IS NULL OR seats BETWEEN 1 AND 400),
  price numeric(12, 0) CHECK (price IS NULL OR price >= 0),                 -- what the customer pays, if set
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'confirmed', 'published', 'sold', 'cancelled')),
  note text CHECK (note IS NULL OR length(note) <= 500),
  created_by uuid, created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS fleet_offer_status_idx ON public.fleet_offer (status, date_to);

-- Airport weather (METAR from aviationweather.gov), cached 30 minutes so the desk never hammers the source.
CREATE TABLE IF NOT EXISTS public.fleet_metar (icao text PRIMARY KEY, data jsonb, fetched_at timestamptz NOT NULL DEFAULT now());
-- India's areas and towns (Kamla Nagar, Andheri, Phata) from GeoNames (CC BY 4.0), loaded once with CRM/tools/fleet/geonames_areas.py
-- and Table Editor > Import CSV. Searched inside the database: no outside service at run time.
CREATE TABLE IF NOT EXISTS public.fleet_area (
  id int PRIMARY KEY, name text NOT NULL, alt text, district text, state text, kind text, pop int,
  lat double precision NOT NULL, lon double precision NOT NULL);
-- GeoNames writes Indian names with accents and joined words ("Kamlānagar", "Kedārnāth"); people type "kamla nagar".
-- Search keys: accents folded (IAST letters), lower case, letters and digits only. Filled by the database, also on CSV import.
CREATE OR REPLACE FUNCTION public.fleet_fold(t text) RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path = '' AS $f$
  SELECT translate(t, 'āīūēōṛṝṅñṭḍṇśṣḥṃĀĪŪĒŌṚṄÑṬḌṆŚṢḤṂ', 'aiueorrnntdnsshmAIUEORNNTDNSSHM')
$f$;
ALTER TABLE public.fleet_area ADD COLUMN IF NOT EXISTS k text GENERATED ALWAYS AS (regexp_replace(lower(public.fleet_fold(name)), '[^a-z0-9]', '', 'g')) STORED;
ALTER TABLE public.fleet_area ADD COLUMN IF NOT EXISTS kalt text GENERATED ALWAYS AS (regexp_replace(lower(public.fleet_fold(coalesce(alt, ''))), '[^a-z0-9,]', '', 'g')) STORED;
DROP INDEX IF EXISTS public.fleet_area_name_idx;
DROP INDEX IF EXISTS public.fleet_area_alt_idx;
CREATE INDEX IF NOT EXISTS fleet_area_k_idx ON public.fleet_area USING gin (k extensions.gin_trgm_ops);
CREATE INDEX IF NOT EXISTS fleet_area_kalt_idx ON public.fleet_area USING gin (kalt extensions.gin_trgm_ops);
DROP TABLE IF EXISTS public.fleet_geo;                  -- earlier try (Photon refuses the Edge network)
DROP FUNCTION IF EXISTS public.svc_fleet_geo_get(text);
DROP FUNCTION IF EXISTS public.svc_fleet_geo_put(text, jsonb);
-- Callback reminders: a note with a time to call the operator back; done when the desk ticks it.
ALTER TABLE public.fleet_note ADD COLUMN IF NOT EXISTS remind_at timestamptz;
ALTER TABLE public.fleet_note ADD COLUMN IF NOT EXISTS done_at timestamptz;
CREATE INDEX IF NOT EXISTS fleet_note_remind_idx ON public.fleet_note (remind_at) WHERE remind_at IS NOT NULL AND done_at IS NULL;
CREATE INDEX IF NOT EXISTS fleet_note_route_idx ON public.fleet_note (from_place_id, to_place_id, created_at DESC) WHERE from_place_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS fleet_flight_off_idx ON public.fleet_flight (off_at DESC);

CREATE TABLE IF NOT EXISTS public.fleet_sweep_log (
  id bigserial PRIMARY KEY, at timestamptz NOT NULL DEFAULT now(),
  calls int NOT NULL DEFAULT 0, seen int, matched int, ok boolean NOT NULL, error text, ms int);

-- Locked down: the browser only uses the api_fleet_* functions below, the Edge Function the svc_fleet_* ones.
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['fleet_access', 'fleet_settings', 'fleet_list_import', 'fleet_place', 'fleet_operator', 'fleet_aircraft',
    'fleet_flight', 'fleet_note', 'fleet_sweep_log', 'fleet_sighting', 'fleet_pick', 'fleet_offer', 'fleet_metar', 'fleet_area'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
    EXECUTE format('GRANT ALL ON public.%I TO service_role', t);
  END LOOP;
END $$;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO service_role;

-- =====================================================================================================================
-- 2. Helpers
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION crm_private.fleet_can_view() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT crm_private.is_admin() OR EXISTS (SELECT 1 FROM public.fleet_access a WHERE a.employee_id = crm_private.current_employee_id())
$$;
CREATE OR REPLACE FUNCTION crm_private.fleet_can_manage() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT crm_private.is_admin() OR EXISTS (SELECT 1 FROM public.fleet_access a WHERE a.employee_id = crm_private.current_employee_id() AND a.can_manage)
$$;
CREATE OR REPLACE FUNCTION crm_private.fleet_require(p_manage boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF p_manage AND NOT crm_private.fleet_can_manage() THEN
    RAISE EXCEPTION 'You do not have permission to change Fleet settings' USING ERRCODE = 'PT403';
  END IF;
  IF NOT crm_private.fleet_can_view() THEN
    RAISE EXCEPTION 'You do not have access to Fleet' USING ERRCODE = 'PT403';
  END IF;
END $$;

-- Great-circle distance in km.
CREATE OR REPLACE FUNCTION crm_private.fleet_km(lat1 double precision, lon1 double precision, lat2 double precision, lon2 double precision)
RETURNS double precision LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path = '' AS $$
  SELECT 12742 * asin(least(1, sqrt(power(sin(radians(lat2 - lat1) / 2), 2)
       + cos(radians(lat1)) * cos(radians(lat2)) * power(sin(radians(lon2 - lon1) / 2), 2))))
$$;

-- Not seen for 60+ days (once tracking has run that long): often grounded, in maintenance or sold. Ranked down, never hidden.
CREATE OR REPLACE FUNCTION crm_private.fleet_inactive(p_seen timestamptz) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT coalesce(p_seen < now() - interval '60 days', false)
      OR (p_seen IS NULL AND coalesce((SELECT tracking_since FROM public.fleet_settings WHERE id) < now() - interval '60 days', false))
$$;

-- Nearest airport / heliport within p_km (bounding box first, so it stays fast).
CREATE OR REPLACE FUNCTION crm_private.fleet_nearest_place(p_lat double precision, p_lon double precision, p_km double precision,
  p_heli_ok boolean DEFAULT true) RETURNS int
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT p.id FROM public.fleet_place p
   WHERE p_lat IS NOT NULL AND p.lat BETWEEN p_lat - p_km / 111.0 AND p_lat + p_km / 111.0
     AND p.lon BETWEEN p_lon - p_km / (111.0 * greatest(cos(radians(p_lat)), 0.2)) AND p_lon + p_km / (111.0 * greatest(cos(radians(p_lat)), 0.2))
     AND (p_heli_ok OR p.kind <> 'heliport')
     AND crm_private.fleet_km(p_lat, p_lon, p.lat, p.lon) <= p_km
   ORDER BY crm_private.fleet_km(p_lat, p_lon, p.lat, p.lon) + CASE WHEN p.major THEN 0 ELSE 1.5 END
   LIMIT 1
$$;

-- Main airport for an operator's city (fallback base when nothing has been learned yet).
CREATE OR REPLACE FUNCTION crm_private.fleet_city_place(p_city text) RETURNS int
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  WITH c AS (SELECT CASE lower(coalesce(p_city, ''))
      WHEN 'new delhi' THEN 'VIDP' WHEN 'gurugram' THEN 'VIDP' WHEN 'noida' THEN 'VIDP' WHEN 'jhajjar' THEN 'VIDP'
      WHEN 'mumbai' THEN 'VABB' WHEN 'thane' THEN 'VABB' WHEN 'pune' THEN 'VAPO' WHEN 'bengaluru' THEN 'VOBL'
      WHEN 'chennai' THEN 'VOMM' WHEN 'kolkata' THEN 'VECC' WHEN 'north 24 parganas' THEN 'VECC' WHEN 'hyderabad' THEN 'VOHS'
      WHEN 'ahmedabad' THEN 'VAAH' WHEN 'gandhinagar' THEN 'VAAH' WHEN 'jaipur' THEN 'VIJP' WHEN 'surat' THEN 'VASU'
      WHEN 'kochi' THEN 'VOCI' WHEN 'thrissur' THEN 'VOCI' WHEN 'coimbatore' THEN 'VOCB' WHEN 'lucknow' THEN 'VILK'
      WHEN 'kanpur' THEN 'VIKA' WHEN 'chandigarh' THEN 'VICG' WHEN 'ludhiana' THEN 'VILD' WHEN 'jalandhar' THEN 'VIAX'
      WHEN 'jodhpur' THEN 'VIJO' WHEN 'jamnagar' THEN 'VAJM' WHEN 'hubballi' THEN 'VOHB' WHEN 'bhubaneswar' THEN 'VEBS' WHEN 'angul' THEN 'VEBS'
      WHEN 'kolhapur' THEN 'VAKP' WHEN 'jaysingpur' THEN 'VAKP' WHEN 'thiruvananthapuram' THEN 'VOTV' WHEN 'dehradun' THEN 'VIDN'
      WHEN 'pauri' THEN 'VIDN' WHEN 'tiruppur' THEN 'VOCB' ELSE NULL END AS code)
  SELECT p.id FROM public.fleet_place p, c WHERE p.code = c.code
  UNION ALL
  SELECT p.id FROM public.fleet_place p WHERE p.major AND lower(p.city) = lower(p_city)
  LIMIT 1
$$;

-- Where an aircraft most likely is right now, for matching: desk status (48 h) > live > parked > out of coverage > base.
-- Returns lat, lon, place, source ('desk' | 'live' | 'parked' | 'lost' | 'base' | 'none') and how old it is.
CREATE OR REPLACE FUNCTION crm_private.fleet_where(a public.fleet_aircraft, OUT lat double precision, OUT lon double precision,
  OUT place_id int, OUT source text, OUT since timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE p public.fleet_place;
BEGIN
  IF a.desk_place_id IS NOT NULL AND a.desk_at > now() - interval '48 hours' THEN
    SELECT * INTO p FROM public.fleet_place WHERE id = a.desk_place_id;
    lat := p.lat; lon := p.lon; place_id := p.id; source := 'desk'; since := a.desk_at; RETURN;
  END IF;
  IF a.state = 'air' AND a.lat IS NOT NULL THEN
    lat := a.lat; lon := a.lon; since := a.seen_at;
    IF a.seen_at > now() - interval '30 minutes' THEN place_id := NULL; source := 'live';
    ELSE place_id := crm_private.fleet_nearest_place(a.lat, a.lon, 60); source := 'lost'; END IF;   -- old "in the air": last seen, not live
    RETURN;
  END IF;
  IF a.state = 'ground' AND a.place_id IS NOT NULL THEN
    SELECT * INTO p FROM public.fleet_place WHERE id = a.place_id;
    lat := p.lat; lon := p.lon; place_id := p.id; source := 'parked'; since := a.place_since; RETURN;
  END IF;
  IF a.state IN ('ground', 'lost') AND a.lat IS NOT NULL THEN
    lat := a.lat; lon := a.lon; place_id := a.place_id; source := CASE WHEN a.state = 'ground' THEN 'parked' ELSE 'lost' END; since := a.seen_at; RETURN;
  END IF;
  IF a.home_place_id IS NOT NULL THEN
    SELECT * INTO p FROM public.fleet_place WHERE id = a.home_place_id;
    lat := p.lat; lon := p.lon; place_id := p.id; source := 'base'; since := NULL; RETURN;
  END IF;
  source := 'none';
END $$;

-- =====================================================================================================================
-- 3. Service functions (crm-fleet Edge Function, pg_cron)
-- =====================================================================================================================

-- Is a sweep due? The morning job runs once a day (skipped only if a check ran in the last 2 h); Refresh runs now. Both within the daily call budget.
-- p_calls: a one-off check of a few calls ("check this area now"): budget only, no schedule.
-- p_retry: the 06:30 IST job; runs only when today's morning check did not succeed.
DROP FUNCTION IF EXISTS public.svc_fleet_plan(boolean);
DROP FUNCTION IF EXISTS public.svc_fleet_plan(boolean, int);
CREATE OR REPLACE FUNCTION public.svc_fleet_plan(p_force boolean DEFAULT false, p_calls int DEFAULT NULL, p_retry boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.fleet_settings; ist timestamp := now() AT TIME ZONE 'Asia/Kolkata'; n int; left_ int; reason text;
BEGIN
  SELECT * INTO s FROM public.fleet_settings WHERE id FOR UPDATE;
  IF s.calls_day IS DISTINCT FROM ist::date THEN
    UPDATE public.fleet_settings SET calls_day = ist::date, calls_today = 0 WHERE id; s.calls_today := 0;
  END IF;
  n := coalesce(p_calls, jsonb_array_length(s.circles)); left_ := s.daily_calls - s.calls_today;
  reason := CASE
    WHEN p_calls IS NOT NULL THEN CASE WHEN NOT s.enabled THEN 'paused' WHEN left_ < n THEN 'daily budget used' END
    WHEN NOT s.enabled THEN 'paused'
    WHEN p_retry AND s.last_ok_at >= date_trunc('day', ist) AT TIME ZONE 'Asia/Kolkata' THEN 'morning check already succeeded'
    WHEN left_ < n THEN 'daily budget used'
    WHEN NOT p_force AND NOT p_retry AND s.last_sweep_at > now() - interval '2 hours' THEN 'checked in the last 2 hours'
    WHEN s.sweep_pending_since > now() - interval '3 minutes' THEN 'sweep running'
    ELSE NULL END;
  IF reason IS NULL AND p_calls IS NULL THEN UPDATE public.fleet_settings SET sweep_pending_since = now() WHERE id; END IF;
  RETURN jsonb_build_object('due', reason IS NULL, 'reason', reason, 'circles', s.circles, 'source_url', rtrim(s.source_url, '/'),
    'api_key', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'fleet_adsb_key'), 'budget_left', left_);
END $$;

-- One sweep's sightings. p_ac: adsb.lol aircraft objects (only VT- ones are kept), deduplicated by the caller.
DROP FUNCTION IF EXISTS public.svc_fleet_ingest(jsonb, int, boolean, text, int);
CREATE OR REPLACE FUNCTION public.svc_fleet_ingest(p_ac jsonb, p_calls int, p_ok boolean, p_error text DEFAULT NULL, p_ms int DEFAULT NULL,
  p_area boolean DEFAULT false)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE it jsonb; a public.fleet_aircraft; v_reg text; hx text; plat double precision; plon double precision; alt int; gs int;
  on_ground boolean; new_state text; seen timestamptz; near int; matched int := 0; seen_n int := 0; fl bigint; last jsonb;
BEGIN
  FOR it IN SELECT * FROM jsonb_array_elements(coalesce(p_ac, '[]')) LOOP
    v_reg := upper(nullif(btrim(it ->> 'r'), '')); hx := lower(nullif(btrim(it ->> 'hex'), ''));
    CONTINUE WHEN v_reg IS NULL OR v_reg NOT LIKE 'VT-%';
    seen_n := seen_n + 1;
    SELECT * INTO a FROM public.fleet_aircraft x WHERE x.reg = v_reg OR (hx IS NOT NULL AND x.hex = hx) ORDER BY x.reg = v_reg DESC LIMIT 1 FOR UPDATE;
    CONTINUE WHEN NOT FOUND;
    matched := matched + 1;
    plat := (it ->> 'lat')::double precision; plon := (it ->> 'lon')::double precision;
    CONTINUE WHEN plat IS NULL OR plon IS NULL;
    alt := CASE WHEN it ->> 'alt_baro' = 'ground' THEN 0 WHEN (it ->> 'alt_baro') ~ '^-?[0-9.]+$' THEN round((it ->> 'alt_baro')::numeric)::int END;
    gs := CASE WHEN (it ->> 'gs') ~ '^[0-9.]+$' THEN round((it ->> 'gs')::numeric)::int END;
    seen := now() - make_interval(secs => coalesce(nullif(it ->> 'seen_pos', '')::double precision, nullif(it ->> 'seen', '')::double precision, 0));
    CONTINUE WHEN a.seen_at IS NOT NULL AND seen <= a.seen_at;
    on_ground := it ->> 'alt_baro' = 'ground'
      OR (a.class <> 'helicopter' AND coalesce(gs, 999) < 40 AND coalesce(alt, 99999) < 1500)
      OR (a.class = 'helicopter' AND coalesce(gs, 999) < 8);
    new_state := CASE WHEN on_ground THEN 'ground' ELSE 'air' END;

    IF new_state = 'air' AND a.state <> 'air' THEN                                     -- took off
      INSERT INTO public.fleet_flight (aircraft_id, from_place_id, off_at, max_alt_ft, callsign)
      VALUES (a.id, coalesce(CASE WHEN a.state = 'ground' THEN a.place_id END,
                             crm_private.fleet_nearest_place(plat, plon, CASE WHEN a.class = 'helicopter' THEN 15 ELSE 25 END)),
              seen, alt, nullif(btrim(it ->> 'flight'), ''));
      a.trail := '[]';
      a.place_id := NULL; a.place_since := NULL;
    ELSIF new_state = 'ground' AND a.state = 'air' THEN                                -- landed
      near := crm_private.fleet_nearest_place(plat, plon, CASE WHEN a.class = 'helicopter' THEN 4 ELSE 8 END);
      SELECT id INTO fl FROM public.fleet_flight WHERE aircraft_id = a.id AND on_at IS NULL ORDER BY off_at DESC LIMIT 1;
      UPDATE public.fleet_flight SET on_at = seen, to_place_id = near, ended = 'landed' WHERE id = fl;
      a.place_id := near; a.place_since := seen;
    ELSIF new_state = 'ground' AND (a.state <> 'ground' OR a.place_id IS NULL) THEN    -- first seen on the ground
      a.place_id := crm_private.fleet_nearest_place(plat, plon, CASE WHEN a.class = 'helicopter' THEN 4 ELSE 8 END);
      a.place_since := seen;
    END IF;

    IF new_state = 'air' THEN                                                          -- trail point every ~3 km
      last := a.trail -> -1;
      IF last IS NULL OR crm_private.fleet_km((last ->> 1)::float8, (last ->> 0)::float8, plat, plon) > 3 THEN
        a.trail := (CASE WHEN jsonb_array_length(a.trail) >= 60 THEN a.trail - 0 ELSE a.trail END)
                   || jsonb_build_array(jsonb_build_array(round(plon::numeric, 4), round(plat::numeric, 4), alt, extract(epoch FROM seen)::bigint));
      END IF;
      UPDATE public.fleet_flight SET max_alt_ft = greatest(coalesce(max_alt_ft, 0), coalesce(alt, 0)),
             callsign = coalesce(callsign, nullif(btrim(it ->> 'flight'), ''))
       WHERE id = (SELECT id FROM public.fleet_flight WHERE aircraft_id = a.id AND on_at IS NULL ORDER BY off_at DESC LIMIT 1);
    END IF;

    IF new_state = 'ground' AND a.place_id IS NOT NULL THEN
      INSERT INTO public.fleet_sighting (aircraft_id, day, place_id) VALUES (a.id, (seen AT TIME ZONE 'Asia/Kolkata')::date, a.place_id)
      ON CONFLICT (aircraft_id, day) DO UPDATE SET place_id = EXCLUDED.place_id;
    END IF;

    UPDATE public.fleet_aircraft SET state = new_state, lat = plat, lon = plon, alt_ft = alt, gs_kt = gs,
      track = CASE WHEN (it ->> 'track') ~ '^[0-9.]+$' THEN round((it ->> 'track')::numeric)::int END,
      callsign = nullif(btrim(it ->> 'flight'), ''), seen_at = seen, place_id = a.place_id, place_since = a.place_since,
      trail = CASE WHEN new_state = 'air' THEN a.trail ELSE '[]' END,
      hex = coalesce(fleet_aircraft.hex, CASE WHEN hx ~ '^[0-9a-f]{6}$' AND NOT EXISTS (SELECT 1 FROM public.fleet_aircraft x WHERE x.hex = hx) THEN hx END),
      icao_type = coalesce(nullif(it ->> 't', ''), fleet_aircraft.icao_type), updated_at = now()
     WHERE id = a.id;
  END LOOP;

  PERFORM public.svc_fleet_settle();
  IF NOT p_area THEN PERFORM public.svc_fleet_rebuild_homes(); END IF;
  UPDATE public.fleet_settings SET calls_today = calls_today + coalesce(p_calls, 0),
    last_sweep_at = CASE WHEN p_area THEN last_sweep_at ELSE now() END, sweep_pending_since = CASE WHEN p_area THEN sweep_pending_since END,
    last_ok_at = CASE WHEN p_ok THEN now() ELSE last_ok_at END,
    tracking_since = CASE WHEN p_ok AND NOT p_area THEN coalesce(tracking_since, now()) ELSE tracking_since END,
    last_error = CASE WHEN p_ok THEN last_error ELSE left(p_error, 300) END, last_error_at = CASE WHEN p_ok THEN last_error_at ELSE now() END,
    last_seen = CASE WHEN p_area THEN last_seen ELSE seen_n END, last_matched = CASE WHEN p_area THEN last_matched ELSE matched END,
    last_ms = CASE WHEN p_area THEN last_ms ELSE p_ms END WHERE id;
  INSERT INTO public.fleet_sweep_log (calls, seen, matched, ok, error, ms) VALUES (coalesce(p_calls, 0), seen_n, matched, p_ok, left(p_error, 300), p_ms);
  RETURN jsonb_build_object('seen', seen_n, 'matched', matched);
END $$;

-- Aircraft that went quiet: near an airport and low -> landed there; otherwise "out of coverage" near the last position.
CREATE OR REPLACE FUNCTION public.svc_fleet_settle() RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE a public.fleet_aircraft; stale interval; near int; n int := 0;
BEGIN
  SELECT make_interval(mins => stale_minutes) INTO stale FROM public.fleet_settings WHERE id;
  FOR a IN SELECT * FROM public.fleet_aircraft WHERE state = 'air' AND seen_at < now() - stale FOR UPDATE LOOP
    near := CASE WHEN a.class = 'helicopter' THEN crm_private.fleet_nearest_place(a.lat, a.lon, 6)
                 WHEN coalesce(a.alt_ft, 99999) <= 4500 THEN crm_private.fleet_nearest_place(a.lat, a.lon, 15) END;
    IF near IS NOT NULL THEN
      UPDATE public.fleet_flight SET on_at = a.seen_at, to_place_id = near, ended = 'landed'
       WHERE id = (SELECT id FROM public.fleet_flight WHERE aircraft_id = a.id AND on_at IS NULL ORDER BY off_at DESC LIMIT 1);
      UPDATE public.fleet_aircraft SET state = 'ground', place_id = near, place_since = a.seen_at, trail = '[]', updated_at = now() WHERE id = a.id;
    ELSE
      UPDATE public.fleet_flight SET on_at = a.seen_at, to_place_id = crm_private.fleet_nearest_place(a.lat, a.lon, 60), ended = 'lost'
       WHERE id = (SELECT id FROM public.fleet_flight WHERE aircraft_id = a.id AND on_at IS NULL ORDER BY off_at DESC LIMIT 1);
      UPDATE public.fleet_aircraft SET state = 'lost', place_id = crm_private.fleet_nearest_place(a.lat, a.lon, 60), place_since = a.seen_at,
        updated_at = now() WHERE id = a.id;
    END IF;
    n := n + 1;
  END LOOP;
  RETURN n;
END $$;

-- Usual base: where the aircraft spent most nights (a stay of 8 h or more) in the last 120 days. Nightly, and after a list import.
CREATE OR REPLACE FUNCTION public.svc_fleet_rebuild_homes() RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE n int;
BEGIN
  WITH stays AS (
    SELECT f.aircraft_id, f.to_place_id AS place_id,
           coalesce(lead(f.off_at) OVER (PARTITION BY f.aircraft_id ORDER BY f.off_at), now()) - f.on_at AS stay
      FROM public.fleet_flight f WHERE f.on_at > now() - interval '120 days' AND f.ended = 'landed' AND f.to_place_id IS NOT NULL),
  votes AS (                                   -- a night after a landing, or a day it was seen parked there, is one vote
    SELECT aircraft_id, place_id, 1 AS v FROM stays WHERE stay >= interval '8 hours'
    UNION ALL
    SELECT aircraft_id, place_id, 1 FROM public.fleet_sighting WHERE day > current_date - 120),
  best AS (
    SELECT DISTINCT ON (aircraft_id) aircraft_id, place_id, nights FROM (
      SELECT aircraft_id, place_id, sum(v)::int AS nights FROM votes GROUP BY 1, 2) x
     WHERE nights >= 2 ORDER BY aircraft_id, nights DESC)
  UPDATE public.fleet_aircraft a SET home_place_id = b.place_id, home_source = 'learned', home_nights = b.nights
    FROM best b WHERE a.id = b.aircraft_id AND coalesce(a.home_source, '') <> 'desk';
  -- nothing learned yet: the main airport of the operator's city
  UPDATE public.fleet_aircraft a SET home_place_id = crm_private.fleet_city_place(o.city), home_source = 'operator_city', home_nights = 0
    FROM public.fleet_operator o
   WHERE o.id = a.operator_id AND (a.home_source IS NULL OR (a.home_source = 'operator_city'));
  GET DIAGNOSTICS n = ROW_COUNT;
  DELETE FROM public.fleet_sweep_log WHERE at < now() - interval '14 days';
  RETURN n;
END $$;

-- =====================================================================================================================
-- 4. CRM functions (signed-in staff)
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION public.api_fleet_access() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('can_view', crm_private.fleet_can_view(), 'can_manage', crm_private.fleet_can_manage(), 'is_admin', crm_private.is_admin())
$$;

-- Everything the Fleet screen needs in one call: aircraft (compact), operators, data health and alerts.
CREATE OR REPLACE FUNCTION public.api_fleet_board() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.fleet_settings; li public.fleet_list_import;
BEGIN
  PERFORM crm_private.fleet_require();
  SELECT * INTO s FROM public.fleet_settings WHERE id;
  SELECT * INTO li FROM public.fleet_list_import ORDER BY list_date DESC, id DESC LIMIT 1;
  RETURN jsonb_build_object(
    'now', extract(epoch FROM now())::bigint,
    -- compact: nulls dropped, airports sent once in 'places' and referred to by code
    'aircraft', coalesce((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
        'id', a.id, 'reg', a.reg, 'op', a.operator_id, 'cls', a.class, 'model', a.model, 'seats', a.seats, 'sn', a.seats_note,
        'st', a.state, 'lat', round(a.lat::numeric, 4), 'lon', round(a.lon::numeric, 4), 'alt', a.alt_ft, 'gs', a.gs_kt, 'trk', a.track, 'cs', a.callsign,
        'seen', extract(epoch FROM a.seen_at)::bigint,
        'pl', p.code, 'since', extract(epoch FROM a.place_since)::bigint,
        'home', h.code, 'hsrc', a.home_source,
        'desk', CASE WHEN a.desk_state IS NOT NULL OR a.desk_place_id IS NOT NULL THEN jsonb_strip_nulls(jsonb_build_object('st', a.desk_state, 'at', extract(epoch FROM a.desk_at)::bigint,
                  'pl', (SELECT d.code FROM public.fleet_place d WHERE d.id = a.desk_place_id))) END,
        'trail', CASE WHEN a.state = 'air' AND jsonb_array_length(a.trail) > 0 THEN a.trail END,
        'hid', CASE WHEN a.hidden THEN true END, 'gone', CASE WHEN NOT a.on_dgca_list THEN true END,
        'inact', CASE WHEN crm_private.fleet_inactive(a.seen_at) AND (a.desk_at IS NULL OR a.desk_at < now() - interval '60 days') THEN true END,
        'f30', nullif(ff.n, 0))) ORDER BY a.reg)
      FROM public.fleet_aircraft a
      LEFT JOIN (SELECT aircraft_id, count(*) AS n FROM public.fleet_flight WHERE off_at > now() - interval '30 days' GROUP BY aircraft_id) ff ON ff.aircraft_id = a.id
      LEFT JOIN public.fleet_place p ON p.id = a.place_id
      LEFT JOIN public.fleet_place h ON h.id = a.home_place_id), '[]'),
    'places', coalesce((SELECT jsonb_object_agg(x.code, jsonb_strip_nulls(jsonb_build_object('n', x.name, 'city', x.city, 'lat', round(x.lat::numeric, 4), 'lon', round(x.lon::numeric, 4), 'k', x.kind, 'st', x.state)))
      FROM public.fleet_place x WHERE x.id IN (SELECT place_id FROM public.fleet_aircraft UNION SELECT home_place_id FROM public.fleet_aircraft UNION SELECT desk_place_id FROM public.fleet_aircraft
                                            UNION SELECT crm_private.fleet_city_place(city) FROM public.fleet_operator)), '{}'),
    'operators', coalesce((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
        'id', o.id, 'name', o.name, 'city', o.city, 'partner', CASE WHEN o.partner THEN true END,
        'ph', coalesce(nullif(o.desk_phone, ''), o.phones[1]), 'wa', nullif(o.desk_whatsapp, ''),
        'base', (SELECT p.code FROM public.fleet_place p WHERE p.id = crm_private.fleet_city_place(o.city)),
        'won', nullif((SELECT count(*) FROM public.fleet_note n WHERE n.operator_id = o.id AND n.kind = 'won'), 0))) ORDER BY o.name)
      FROM public.fleet_operator o), '[]'),
    'health', jsonb_build_object('enabled', s.enabled, 'last_sweep_at', s.last_sweep_at, 'last_ok_at', s.last_ok_at,
      'last_error', s.last_error, 'last_error_at', s.last_error_at, 'seen', s.last_seen, 'matched', s.last_matched,
      'calls_today', CASE WHEN s.calls_day = (now() AT TIME ZONE 'Asia/Kolkata')::date THEN s.calls_today ELSE 0 END,
      'daily_calls', s.daily_calls, 'sweep_minutes', s.sweep_minutes, 'active_from', s.active_from, 'active_to', s.active_to,
      'source', s.source_url, 'stale_minutes', s.stale_minutes),
    'list', CASE WHEN li.id IS NOT NULL THEN jsonb_build_object('date', li.list_date, 'name', li.source_name, 'operators', li.operators, 'aircraft', li.aircraft) END,
    'alerts', coalesce((SELECT jsonb_agg(x ORDER BY x.prio, x.at DESC NULLS LAST) FROM (
        -- permits expiring in 120 days, or expired
        SELECT 1 AS prio, 'aop' AS kind, o.id AS operator_id, NULL::uuid AS aircraft_id, o.aop_valid_until::timestamptz AS at,
               jsonb_build_object('name', o.name, 'aop', o.aop_no, 'until', o.aop_valid_until, 'expired', o.aop_valid_until < current_date) AS d
          FROM public.fleet_operator o WHERE o.aop_valid_until < current_date + 120
        UNION ALL
        -- seen parked far from its learned base in the last 18 h: likely to fly back empty
        SELECT 0, 'empty_leg', a.operator_id, a.id, a.seen_at,
               jsonb_build_object('reg', a.reg, 'model', a.model, 'cls', a.class, 'seats', a.seats, 'at', tp.name, 'at_city', tp.city,
                 'home', hp.name, 'home_city', hp.city, 'km', round(crm_private.fleet_km(tp.lat, tp.lon, hp.lat, hp.lon)))
          FROM public.fleet_aircraft a
          JOIN public.fleet_place tp ON tp.id = a.place_id JOIN public.fleet_place hp ON hp.id = a.home_place_id
         WHERE a.state = 'ground' AND a.seen_at > now() - interval '18 hours' AND a.home_source IN ('learned', 'desk')
           AND crm_private.fleet_km(tp.lat, tp.lon, hp.lat, hp.lon) > 150 AND a.seats_note IS NULL
      ) x), '[]'),
    'can_manage', crm_private.fleet_can_manage());
END $$;

-- One aircraft: card details, last flights, desk notes for it and its operator.
CREATE OR REPLACE FUNCTION public.api_fleet_aircraft(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE a public.fleet_aircraft; o public.fleet_operator;
BEGIN
  PERFORM crm_private.fleet_require();
  SELECT * INTO a FROM public.fleet_aircraft WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Aircraft not found' USING ERRCODE = 'PT404'; END IF;
  SELECT * INTO o FROM public.fleet_operator WHERE id = a.operator_id;
  RETURN jsonb_build_object(
    'id', a.id, 'reg', a.reg, 'model', a.model, 'cls', a.class, 'kind', a.kind, 'seats', a.seats, 'sn', a.seats_note, 'hex', a.hex,
    'icao_type', a.icao_type, 'hidden', a.hidden, 'dgca', a.on_dgca_list, 'home_source', a.home_source, 'home_nights', a.home_nights,
    'desk_note', a.desk_note, 'desk_by', (SELECT e.name FROM public.employee e WHERE e.id = a.desk_by),
    'operator', jsonb_build_object('id', o.id, 'name', o.name, 'city', o.city, 'address', o.address, 'phones', o.phones, 'emails', o.emails,
      'aop', o.aop_no, 'aop_until', o.aop_valid_until, 'desk_contact', o.desk_contact, 'desk_phone', o.desk_phone, 'desk_whatsapp', o.desk_whatsapp,
      'partner', o.partner, 'fleet', (SELECT count(*) FROM public.fleet_aircraft x WHERE x.operator_id = o.id)),
    'flights', coalesce((SELECT jsonb_agg(jsonb_build_object('off', f.off_at, 'on', f.on_at, 'ended', f.ended, 'alt', f.max_alt_ft,
        'from', (SELECT jsonb_build_object('n', p.name, 'c', p.code, 'city', p.city) FROM public.fleet_place p WHERE p.id = f.from_place_id),
        'to', (SELECT jsonb_build_object('n', p.name, 'c', p.code, 'city', p.city) FROM public.fleet_place p WHERE p.id = f.to_place_id)) ORDER BY f.off_at DESC)
      FROM (SELECT * FROM public.fleet_flight WHERE aircraft_id = a.id ORDER BY off_at DESC LIMIT 8) f), '[]'),
    'flights_30d', (SELECT count(*) FROM public.fleet_flight WHERE aircraft_id = a.id AND off_at > now() - interval '30 days'),
    'notes', coalesce((SELECT jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'body', n.body, 'amount', n.amount, 'route', n.route,
        'reg', (SELECT x.reg FROM public.fleet_aircraft x WHERE x.id = n.aircraft_id), 'at', n.created_at, 'remind', n.remind_at, 'done', n.done_at,
        'by', (SELECT e.name FROM public.employee e WHERE e.id = n.created_by)) ORDER BY n.created_at DESC)
      FROM (SELECT * FROM public.fleet_note WHERE operator_id = o.id ORDER BY created_at DESC LIMIT 25) n), '[]'),
    'score', (SELECT jsonb_build_object('calls', count(*) FILTER (WHERE kind IN ('call', 'no_answer', 'quote', 'won', 'lost')),
        'no_answer', count(*) FILTER (WHERE kind = 'no_answer'), 'quotes', count(*) FILTER (WHERE kind = 'quote'),
        'won', count(*) FILTER (WHERE kind = 'won'), 'lost', count(*) FILTER (WHERE kind = 'lost'))
      FROM public.fleet_note WHERE operator_id = o.id));
END $$;

-- Desk status: what the operator said on the phone. p_state: available | busy | maintenance | clear.
CREATE OR REPLACE FUNCTION public.api_fleet_status_set(p_id uuid, p_state text, p_place text DEFAULT NULL, p_note text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE pl int;
BEGIN
  PERFORM crm_private.fleet_require();
  IF p_state NOT IN ('available', 'busy', 'maintenance', 'clear') THEN RAISE EXCEPTION 'Unknown status' USING ERRCODE = 'PT400'; END IF;
  IF nullif(p_place, '') IS NOT NULL THEN
    SELECT id INTO pl FROM public.fleet_place WHERE ident = p_place OR code = p_place ORDER BY major DESC LIMIT 1;
    IF pl IS NULL THEN RAISE EXCEPTION 'Unknown airport' USING ERRCODE = 'PT400'; END IF;
  END IF;
  UPDATE public.fleet_aircraft SET
    desk_state = CASE WHEN p_state = 'clear' THEN NULL ELSE p_state END,
    desk_place_id = CASE WHEN p_state = 'clear' THEN NULL ELSE pl END,
    desk_note = CASE WHEN p_state = 'clear' THEN NULL ELSE left(nullif(btrim(p_note), ''), 300) END,
    desk_at = CASE WHEN p_state = 'clear' THEN NULL ELSE now() END,
    desk_by = crm_private.current_employee_id(), updated_at = now()
   WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Aircraft not found' USING ERRCODE = 'PT404'; END IF;
END $$;

-- Desk memory: a call, a quote, won / lost, or a plain note, against an operator (and optionally one aircraft and a lead).
-- p_from / p_to (airport idents or codes): the trip, so quotes feed the quote memory with their distance.
DROP FUNCTION IF EXISTS public.api_fleet_note_add(uuid, text, text, uuid, numeric, text, uuid);
CREATE OR REPLACE FUNCTION public.api_fleet_note_add(p_operator uuid, p_kind text, p_body text DEFAULT NULL, p_aircraft uuid DEFAULT NULL,
  p_amount numeric DEFAULT NULL, p_route text DEFAULT NULL, p_lead uuid DEFAULT NULL, p_from text DEFAULT NULL, p_to text DEFAULT NULL,
  p_size text DEFAULT NULL) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE nid bigint; f public.fleet_place; t public.fleet_place;
BEGIN
  PERFORM crm_private.fleet_require();
  IF p_kind NOT IN ('note', 'call', 'no_answer', 'quote', 'won', 'lost') THEN RAISE EXCEPTION 'Unknown note type' USING ERRCODE = 'PT400'; END IF;
  IF p_kind = 'note' AND nullif(btrim(p_body), '') IS NULL THEN RAISE EXCEPTION 'Write the note first' USING ERRCODE = 'PT400'; END IF;
  IF p_kind = 'quote' AND p_amount IS NULL THEN RAISE EXCEPTION 'Add the quoted amount' USING ERRCODE = 'PT400'; END IF;
  IF p_amount IS NOT NULL AND (p_amount < 0 OR p_amount > 1000000000) THEN RAISE EXCEPTION 'That amount looks wrong' USING ERRCODE = 'PT400'; END IF;
  IF p_aircraft IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.fleet_aircraft WHERE id = p_aircraft AND operator_id = p_operator) THEN
    RAISE EXCEPTION 'That aircraft is not with this operator' USING ERRCODE = 'PT400';
  END IF;
  IF nullif(p_from, '') IS NOT NULL THEN SELECT * INTO f FROM public.fleet_place WHERE ident = p_from OR code = p_from OR iata = p_from ORDER BY major DESC LIMIT 1; END IF;
  IF nullif(p_to, '') IS NOT NULL THEN SELECT * INTO t FROM public.fleet_place WHERE ident = p_to OR code = p_to OR iata = p_to ORDER BY major DESC LIMIT 1; END IF;
  INSERT INTO public.fleet_note (operator_id, aircraft_id, lead_id, kind, body, amount, route, created_by, from_place_id, to_place_id, km, size)
  VALUES (p_operator, p_aircraft, p_lead, p_kind, nullif(btrim(left(p_body, 2000)), ''), p_amount,
          coalesce(nullif(btrim(left(p_route, 120)), ''), CASE WHEN f.id IS NOT NULL AND t.id IS NOT NULL THEN coalesce(f.iata, f.code) || '-' || coalesce(t.iata, t.code) END),
          crm_private.current_employee_id(), f.id, t.id,
          CASE WHEN f.id IS NOT NULL AND t.id IS NOT NULL THEN round(crm_private.fleet_km(f.lat, f.lon, t.lat, t.lon))::int END,
          CASE WHEN p_size IN ('light', 'midsize', 'supermid', 'heavy', 'airliner', 'single', 'twin') THEN p_size END)
  RETURNING id INTO nid;
  -- the lead's pick follows the call outcome
  -- a later call never moves it backwards (quoted stays quoted after another call; won stays won) unless the desk says lost/won
  IF p_lead IS NOT NULL AND p_aircraft IS NOT NULL AND p_kind IN ('call', 'no_answer', 'quote', 'won', 'lost') THEN
    INSERT INTO public.fleet_pick (lead_id, aircraft_id, state, amount, created_by)
    VALUES (p_lead, p_aircraft, CASE p_kind WHEN 'call' THEN 'asked' WHEN 'no_answer' THEN 'asked' WHEN 'quote' THEN 'quoted' ELSE p_kind END, p_amount, crm_private.current_employee_id())
    ON CONFLICT (lead_id, aircraft_id) DO UPDATE SET
      state = CASE WHEN fleet_pick.state = 'won' AND EXCLUDED.state IN ('asked', 'quoted') THEN fleet_pick.state
                   WHEN fleet_pick.state = 'quoted' AND EXCLUDED.state = 'asked' THEN fleet_pick.state ELSE EXCLUDED.state END,
      amount = coalesce(EXCLUDED.amount, fleet_pick.amount), updated_at = now();
  END IF;
  RETURN nid;
END $$;

CREATE OR REPLACE FUNCTION public.api_fleet_note_delete(p_id bigint) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.fleet_require();
  DELETE FROM public.fleet_note WHERE id = p_id AND (created_by = crm_private.current_employee_id() OR crm_private.fleet_can_manage());
  IF NOT FOUND THEN RAISE EXCEPTION 'Only the person who wrote it (or a Fleet manager) can delete this note' USING ERRCODE = 'PT403'; END IF;
END $$;

-- Desk details for an operator (who actually answers), partner flag. Anyone with Fleet access.
CREATE OR REPLACE FUNCTION public.api_fleet_operator_save(p_id uuid, p_patch jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.fleet_require();
  UPDATE public.fleet_operator SET
    desk_contact = CASE WHEN p_patch ? 'desk_contact' THEN left(nullif(btrim(p_patch ->> 'desk_contact'), ''), 120) ELSE desk_contact END,
    desk_phone = CASE WHEN p_patch ? 'desk_phone' THEN left(nullif(btrim(p_patch ->> 'desk_phone'), ''), 30) ELSE desk_phone END,
    desk_whatsapp = CASE WHEN p_patch ? 'desk_whatsapp' THEN left(nullif(btrim(p_patch ->> 'desk_whatsapp'), ''), 30) ELSE desk_whatsapp END,
    partner = CASE WHEN p_patch ? 'partner' THEN coalesce((p_patch ->> 'partner')::boolean, false) ELSE partner END,
    updated_at = now()
   WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Operator not found' USING ERRCODE = 'PT404'; END IF;
END $$;

-- Hide an aircraft from the map, or set its base by hand. Fleet managers.
CREATE OR REPLACE FUNCTION public.api_fleet_aircraft_save(p_id uuid, p_patch jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE pl int;
BEGIN
  PERFORM crm_private.fleet_require(true);
  IF p_patch ? 'home' AND nullif(p_patch ->> 'home', '') IS NOT NULL THEN
    SELECT id INTO pl FROM public.fleet_place WHERE ident = p_patch ->> 'home' OR code = p_patch ->> 'home' ORDER BY major DESC LIMIT 1;
    IF pl IS NULL THEN RAISE EXCEPTION 'Unknown airport' USING ERRCODE = 'PT400'; END IF;
  END IF;
  UPDATE public.fleet_aircraft SET
    hidden = CASE WHEN p_patch ? 'hidden' THEN coalesce((p_patch ->> 'hidden')::boolean, false) ELSE hidden END,
    home_place_id = CASE WHEN p_patch ? 'home' THEN coalesce(pl, crm_private.fleet_city_place((SELECT city FROM public.fleet_operator WHERE id = operator_id))) ELSE home_place_id END,
    home_source = CASE WHEN p_patch ? 'home' THEN CASE WHEN pl IS NULL THEN 'operator_city' ELSE 'desk' END ELSE home_source END,
    updated_at = now()
   WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Aircraft not found' USING ERRCODE = 'PT404'; END IF;
END $$;

-- Airport / heliport / city search for the pickers (best match first, main airports before strips).
CREATE OR REPLACE FUNCTION public.api_fleet_place_search(p_q text, p_limit int DEFAULT 8) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE q text := lower(btrim(coalesce(p_q, '')));
BEGIN
  PERFORM crm_private.fleet_require();
  IF length(q) < 2 THEN RETURN '[]'; END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('ident', ident, 'code', code, 'iata', iata, 'name', name, 'city', city, 'kind', kind,
      'lat', lat, 'lon', lon, 'runway_ft', runway_ft, 'approx', approx) ORDER BY rk, major DESC, runway_ft DESC NULLS LAST)
    FROM (SELECT p.*, CASE WHEN lower(p.code) = q OR lower(coalesce(p.iata, '')) = q THEN 0
                          WHEN lower(coalesce(p.city, '')) = q THEN 1
                          WHEN lower(coalesce(p.city, '')) LIKE q || '%' OR lower(p.name) LIKE q || '%' THEN 2
                          ELSE 3 END AS rk
            FROM public.fleet_place p
           WHERE lower(p.name || ' ' || coalesce(p.city, '') || ' ' || p.code || ' ' || coalesce(p.iata, '')) LIKE '%' || q || '%'
           ORDER BY rk, p.major DESC, p.runway_ft DESC NULLS LAST LIMIT greatest(1, least(coalesce(p_limit, 8), 20))) x), '[]');
END $$;

-- Find aircraft for a trip. p_from / p_to: airport ident, code, IATA or a city name (best match is used).
-- Ranked by how far the aircraft is from the pickup now, with freshness and the desk's history as tie-breakers.
CREATE OR REPLACE FUNCTION public.api_fleet_match(p_from text, p_to text DEFAULT NULL, p_pax int DEFAULT NULL, p_classes text[] DEFAULT NULL,
  p_limit int DEFAULT 8, p_special boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE f public.fleet_place; t public.fleet_place; s public.fleet_settings; fj jsonb; tj jsonb;
BEGIN
  PERFORM crm_private.fleet_require();
  SELECT * INTO s FROM public.fleet_settings WHERE id;
  fj := public.api_fleet_place_search(p_from, 1) -> 0;
  IF fj IS NULL THEN RAISE EXCEPTION 'Pickup airport or city not found: %', p_from USING ERRCODE = 'PT400'; END IF;
  SELECT * INTO f FROM public.fleet_place WHERE ident = fj ->> 'ident';
  IF nullif(btrim(coalesce(p_to, '')), '') IS NOT NULL THEN
    tj := public.api_fleet_place_search(p_to, 1) -> 0;
    IF tj IS NOT NULL THEN SELECT * INTO t FROM public.fleet_place WHERE ident = tj ->> 'ident'; END IF;
  END IF;
  RETURN jsonb_build_object(
    'from', fj, 'to', tj,
    'results', coalesce((SELECT jsonb_agg(r ORDER BY r.score) FROM (
      SELECT a.id, a.reg, a.model, a.class AS cls, a.seats, a.operator_id AS op, o.name AS operator, coalesce(nullif(o.desk_phone, ''), o.phones[1]) AS phone,
             o.desk_whatsapp AS whatsapp, o.partner, w.source, extract(epoch FROM w.since)::bigint AS since, a.desk_state,
             (SELECT jsonb_build_object('n', p.name, 'c', p.code, 'city', p.city) FROM public.fleet_place p WHERE p.id = w.place_id) AS at,
             round(crm_private.fleet_km(w.lat, w.lon, f.lat, f.lon)) AS km,
             CASE WHEN (s.cruise_kmh ->> a.class)::int > 0
                  THEN round(crm_private.fleet_km(w.lat, w.lon, f.lat, f.lon) / (s.cruise_kmh ->> a.class)::int * 60 + 20) END AS ferry_min,
             CASE WHEN t.id IS NULL THEN NULL
                  WHEN t.kind = 'heliport' AND a.class <> 'helicopter' THEN 'no'
                  WHEN a.class = 'helicopter' THEN 'yes'
                  WHEN t.runway_ft IS NULL THEN 'unknown'
                  WHEN t.runway_ft >= coalesce((s.min_runway ->> a.class)::int, 0) THEN 'yes' ELSE 'short' END AS fits,
             (SELECT count(*) FROM public.fleet_note n WHERE n.operator_id = o.id AND n.kind = 'won') AS won,
             crm_private.fleet_inactive(a.seen_at) AND (a.desk_at IS NULL OR a.desk_at < now() - interval '60 days') AS inactive,
             (SELECT count(*) FROM public.fleet_flight fl WHERE fl.aircraft_id = a.id AND fl.off_at > now() - interval '30 days') AS f30,
             crm_private.fleet_km(w.lat, w.lon, f.lat, f.lon)
               + CASE w.source WHEN 'desk' THEN 0 WHEN 'live' THEN 0 WHEN 'parked' THEN 25 WHEN 'lost' THEN 120
                   WHEN 'base' THEN CASE a.home_source WHEN 'operator_city' THEN 350 ELSE 200 END ELSE 400 END
               + CASE WHEN w.since < now() - interval '7 days' THEN 150 ELSE 0 END
               + CASE WHEN crm_private.fleet_inactive(a.seen_at) AND (a.desk_at IS NULL OR a.desk_at < now() - interval '60 days') THEN 300 ELSE 0 END
               + CASE a.desk_state WHEN 'available' THEN -150 WHEN 'busy' THEN 600 WHEN 'maintenance' THEN 5000 ELSE 0 END
               - CASE WHEN o.partner THEN 100 ELSE 0 END
               - least(5, (SELECT count(*) FROM public.fleet_note n WHERE n.operator_id = o.id AND n.kind = 'won')) * 30 AS score
        FROM public.fleet_aircraft a JOIN public.fleet_operator o ON o.id = a.operator_id
        CROSS JOIN LATERAL crm_private.fleet_where(a) w
       WHERE NOT a.hidden AND w.lat IS NOT NULL
         AND (p_classes IS NULL OR cardinality(p_classes) = 0 OR a.class = ANY (p_classes))
         AND (p_pax IS NULL OR a.seats IS NULL OR a.seats >= p_pax)
         AND (p_special OR (a.seats_note IS NULL AND a.class <> 'balloon'))
         AND (t.id IS NULL OR NOT (t.kind = 'heliport' AND a.class <> 'helicopter'))
       ORDER BY score LIMIT greatest(1, least(coalesce(p_limit, 8), 30))) r), '[]'));
END $$;

-- Settings (Fleet managers). The adsb.lol key, when there is one, is write-only in Vault as fleet_adsb_key.
CREATE OR REPLACE FUNCTION public.api_fleet_settings() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.fleet_settings;
BEGIN
  PERFORM crm_private.fleet_require(true);
  SELECT * INTO s FROM public.fleet_settings WHERE id;
  RETURN jsonb_build_object('enabled', s.enabled, 'source_url', s.source_url, 'sweep_minutes', s.sweep_minutes,
    'active_from', to_char(s.active_from, 'HH24:MI'), 'active_to', to_char(s.active_to, 'HH24:MI'), 'daily_calls', s.daily_calls,
    'stale_minutes', s.stale_minutes, 'min_runway', s.min_runway, 'circles', jsonb_array_length(s.circles),
    'has_key', EXISTS (SELECT 1 FROM vault.decrypted_secrets WHERE name = 'fleet_adsb_key' AND coalesce(decrypted_secret, '') <> ''),
    'log', coalesce((SELECT jsonb_agg(jsonb_build_object('at', l.at, 'calls', l.calls, 'seen', l.seen, 'matched', l.matched, 'ok', l.ok, 'error', l.error, 'ms', l.ms) ORDER BY l.at DESC)
      FROM (SELECT * FROM public.fleet_sweep_log ORDER BY at DESC LIMIT 12) l), '[]'),
    'counts', (SELECT jsonb_build_object('aircraft', count(*), 'with_hex', count(hex), 'seen_7d', count(*) FILTER (WHERE seen_at > now() - interval '7 days'),
      'learned_base', count(*) FILTER (WHERE home_source = 'learned')) FROM public.fleet_aircraft));
END $$;

CREATE OR REPLACE FUNCTION public.api_fleet_settings_save(p jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE sid uuid;
BEGIN
  PERFORM crm_private.fleet_require(true);
  IF p ? 'source_url' AND coalesce(p ->> 'source_url', '') !~ '^https://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9._~/-]*)?$' THEN
    RAISE EXCEPTION 'Use an https:// address' USING ERRCODE = 'PT400';
  END IF;
  UPDATE public.fleet_settings SET
    enabled = coalesce((p ->> 'enabled')::boolean, enabled),
    source_url = coalesce(nullif(p ->> 'source_url', ''), source_url),
    sweep_minutes = coalesce((p ->> 'sweep_minutes')::int, sweep_minutes),
    active_from = coalesce((p ->> 'active_from')::time, active_from), active_to = coalesce((p ->> 'active_to')::time, active_to),
    daily_calls = coalesce((p ->> 'daily_calls')::int, daily_calls),
    stale_minutes = coalesce((p ->> 'stale_minutes')::int, stale_minutes),
    min_runway = CASE WHEN jsonb_typeof(p -> 'min_runway') = 'object' THEN min_runway || (p -> 'min_runway') ELSE min_runway END,
    updated_at = now(), updated_by = crm_private.current_employee_id()
   WHERE id;
  IF p ? 'api_key' THEN
    SELECT id INTO sid FROM vault.secrets WHERE name = 'fleet_adsb_key';
    IF sid IS NULL THEN PERFORM vault.create_secret(coalesce(btrim(p ->> 'api_key'), ''), 'fleet_adsb_key', 'Fleet: adsb.lol API key');
    ELSE PERFORM vault.update_secret(sid, coalesce(btrim(p ->> 'api_key'), '')); END IF;
  END IF;
END $$;

-- Who can open Fleet (Admin always can).
CREATE OR REPLACE FUNCTION public.api_fleet_access_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT crm_private.is_admin() THEN RAISE EXCEPTION 'Only Admin can change who has access' USING ERRCODE = 'PT403'; END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', e.id, 'name', e.name, 'department', e.department,
           'has_access', a.employee_id IS NOT NULL, 'can_manage', coalesce(a.can_manage, false)) ORDER BY a.employee_id IS NULL, e.name)
    FROM public.employee e LEFT JOIN public.fleet_access a ON a.employee_id = e.id
   WHERE e.active AND coalesce(e.department, '') <> 'Admin'), '[]');
END $$;

CREATE OR REPLACE FUNCTION public.api_fleet_access_set(p_employee uuid, p_on boolean, p_manage boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT crm_private.is_admin() THEN RAISE EXCEPTION 'Only Admin can change who has access' USING ERRCODE = 'PT403'; END IF;
  IF p_on THEN
    INSERT INTO public.fleet_access (employee_id, can_manage, added_by) VALUES (p_employee, coalesce(p_manage, false), crm_private.current_employee_id())
    ON CONFLICT (employee_id) DO UPDATE SET can_manage = EXCLUDED.can_manage;
  ELSE
    DELETE FROM public.fleet_access WHERE employee_id = p_employee;
  END IF;
END $$;

-- New DGCA list (rows from tools/fleet/dgca_list.py): preview what changes, then apply. Desk notes, status and history are kept;
-- operators and aircraft that left the list are marked "not on the DGCA list", never deleted.
-- p_rows: [{sno, name, address, city, phones[], emails[], aop, valid, aircraft: [{reg, kind, model, class, seats, seats_note}]}]
CREATE OR REPLACE FUNCTION public.api_fleet_import_preview(p_rows jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.fleet_require(true);
  RETURN (WITH ac AS (SELECT upper(x ->> 'reg') AS reg, o ->> 'name' AS op FROM jsonb_array_elements(p_rows) o, jsonb_array_elements(o -> 'aircraft') x)
    SELECT jsonb_build_object(
      'operators', jsonb_array_length(p_rows), 'aircraft', (SELECT count(*) FROM ac),
      'new_aircraft', coalesce((SELECT jsonb_agg(ac.reg || ' · ' || ac.op) FROM ac WHERE NOT EXISTS (SELECT 1 FROM public.fleet_aircraft a WHERE a.reg = ac.reg)), '[]'),
      'gone_aircraft', coalesce((SELECT jsonb_agg(a.reg) FROM public.fleet_aircraft a WHERE a.on_dgca_list AND NOT EXISTS (SELECT 1 FROM ac WHERE ac.reg = a.reg)), '[]'),
      'moved_aircraft', coalesce((SELECT jsonb_agg(ac.reg || ' → ' || ac.op) FROM ac JOIN public.fleet_aircraft a ON a.reg = ac.reg
         JOIN public.fleet_operator o ON o.id = a.operator_id WHERE o.name_key <> lower(regexp_replace(ac.op, '[^A-Za-z0-9]+', '', 'g'))), '[]'),
      'new_operators', coalesce((SELECT jsonb_agg(r ->> 'name') FROM jsonb_array_elements(p_rows) r
         WHERE NOT EXISTS (SELECT 1 FROM public.fleet_operator o WHERE o.name_key = lower(regexp_replace(r ->> 'name', '[^A-Za-z0-9]+', '', 'g')))), '[]'),
      'gone_operators', coalesce((SELECT jsonb_agg(o.name) FROM public.fleet_operator o WHERE o.on_dgca_list AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p_rows) r
         WHERE lower(regexp_replace(r ->> 'name', '[^A-Za-z0-9]+', '', 'g')) = o.name_key)), '[]')));
END $$;

CREATE OR REPLACE FUNCTION public.api_fleet_import_apply(p_rows jsonb, p_list_date date, p_source text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE iid int; r jsonb; x jsonb; oid_ uuid; diff jsonb; n_ac int := 0;
BEGIN
  PERFORM crm_private.fleet_require(true);
  IF jsonb_typeof(p_rows) <> 'array' OR jsonb_array_length(p_rows) < 10 THEN RAISE EXCEPTION 'That list looks incomplete' USING ERRCODE = 'PT400'; END IF;
  diff := public.api_fleet_import_preview(p_rows);
  SELECT coalesce(max(id), 0) + 1 INTO iid FROM public.fleet_list_import;
  INSERT INTO public.fleet_list_import (id, list_date, source_name, operators, aircraft, diff, applied_at, created_by)
  VALUES (iid, p_list_date, left(coalesce(p_source, 'DGCA NSOP list'), 200), jsonb_array_length(p_rows), (diff ->> 'aircraft')::int, diff, now(),
          crm_private.current_employee_id());
  UPDATE public.fleet_operator SET on_dgca_list = false; UPDATE public.fleet_aircraft SET on_dgca_list = false;
  FOR r IN SELECT * FROM jsonb_array_elements(p_rows) LOOP
    INSERT INTO public.fleet_operator (dgca_sno, name, address, city, phones, emails, aop_no, aop_valid_until, on_dgca_list, list_import_id)
    VALUES ((r ->> 'sno')::int, r ->> 'name', r ->> 'address', r ->> 'city',
            coalesce((SELECT array_agg(v) FROM jsonb_array_elements_text(r -> 'phones') v), '{}'),
            coalesce((SELECT array_agg(v) FROM jsonb_array_elements_text(r -> 'emails') v), '{}'),
            r ->> 'aop', (r ->> 'valid')::date, true, iid)
    ON CONFLICT (name_key) DO UPDATE SET dgca_sno = EXCLUDED.dgca_sno, address = EXCLUDED.address, city = coalesce(EXCLUDED.city, fleet_operator.city),
      phones = EXCLUDED.phones, emails = EXCLUDED.emails, aop_no = EXCLUDED.aop_no, aop_valid_until = EXCLUDED.aop_valid_until,
      on_dgca_list = true, list_import_id = iid, updated_at = now()
    RETURNING id INTO oid_;
    FOR x IN SELECT * FROM jsonb_array_elements(r -> 'aircraft') LOOP
      INSERT INTO public.fleet_aircraft (reg, operator_id, kind, model, class, seats, seats_note, on_dgca_list, list_import_id)
      VALUES (upper(x ->> 'reg'), oid_, x ->> 'kind', x ->> 'model', x ->> 'class', (x ->> 'seats')::int, x ->> 'seats_note', true, iid)
      ON CONFLICT (reg) DO UPDATE SET operator_id = EXCLUDED.operator_id, kind = EXCLUDED.kind, model = EXCLUDED.model, class = EXCLUDED.class,
        seats = EXCLUDED.seats, seats_note = EXCLUDED.seats_note, on_dgca_list = true, list_import_id = iid, updated_at = now();
      n_ac := n_ac + 1;
    END LOOP;
  END LOOP;
  PERFORM public.svc_fleet_rebuild_homes();
  RETURN diff || jsonb_build_object('import_id', iid, 'applied_aircraft', n_ac);
END $$;

-- ---------------------------------------------------------------------------------------------------------------- lead loop
-- Shortlist an aircraft for a lead, or take it off (p_state 'remove'). Other states follow the call log (api_fleet_note_add).
CREATE OR REPLACE FUNCTION public.api_fleet_pick_set(p_lead uuid, p_aircraft uuid, p_state text DEFAULT 'shortlisted') RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.fleet_require();
  IF p_lead IS NULL OR p_aircraft IS NULL THEN RAISE EXCEPTION 'Lead and aircraft are needed' USING ERRCODE = 'PT400'; END IF;
  IF p_state = 'remove' THEN DELETE FROM public.fleet_pick WHERE lead_id = p_lead AND aircraft_id = p_aircraft; RETURN; END IF;
  IF p_state NOT IN ('shortlisted', 'asked', 'quoted', 'won', 'lost') THEN RAISE EXCEPTION 'Unknown state' USING ERRCODE = 'PT400'; END IF;
  INSERT INTO public.fleet_pick (lead_id, aircraft_id, state, created_by) VALUES (p_lead, p_aircraft, p_state, crm_private.current_employee_id())
  ON CONFLICT (lead_id, aircraft_id) DO UPDATE SET
    state = CASE WHEN p_state = 'shortlisted' AND fleet_pick.state <> 'shortlisted' THEN fleet_pick.state ELSE p_state END, updated_at = now();
END $$;

-- Everything Fleet knows about one lead: the aircraft considered and what happened with each.
CREATE OR REPLACE FUNCTION public.api_fleet_lead(p_lead uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.fleet_require();
  RETURN jsonb_build_object(
    'picks', coalesce((SELECT jsonb_agg(jsonb_build_object('aircraft_id', a.id, 'reg', a.reg, 'model', a.model, 'cls', a.class, 'seats', a.seats,
        'operator', o.name, 'operator_id', o.id, 'phone', coalesce(nullif(o.desk_phone, ''), o.phones[1]), 'whatsapp', o.desk_whatsapp,
        'state', k.state, 'amount', k.amount, 'at', k.updated_at) ORDER BY CASE k.state WHEN 'won' THEN 0 WHEN 'quoted' THEN 1 WHEN 'asked' THEN 2 WHEN 'shortlisted' THEN 3 ELSE 4 END, k.updated_at DESC)
      FROM public.fleet_pick k JOIN public.fleet_aircraft a ON a.id = k.aircraft_id JOIN public.fleet_operator o ON o.id = a.operator_id
     WHERE k.lead_id = p_lead), '[]'),
    'notes', (SELECT count(*) FROM public.fleet_note WHERE lead_id = p_lead));
END $$;

-- ---------------------------------------------------------------------------------------------------------------- quote memory
-- What the desk was quoted for similar trips: same size class (else same type), distance within ±35 %, last 18 months.
CREATE OR REPLACE FUNCTION public.api_fleet_rates(p_cls text, p_size text DEFAULT NULL, p_km int DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE r jsonb; basis text;
BEGIN
  PERFORM crm_private.fleet_require();
  FOR basis IN SELECT unnest(ARRAY['size', 'class']) LOOP
    SELECT jsonb_build_object('n', count(*), 'min', min(n.amount), 'max', max(n.amount),
        'p25', percentile_disc(0.25) WITHIN GROUP (ORDER BY n.amount), 'median', percentile_disc(0.5) WITHIN GROUP (ORDER BY n.amount),
        'p75', percentile_disc(0.75) WITHIN GROUP (ORDER BY n.amount),
        'per_km', round(percentile_cont(0.5) WITHIN GROUP (ORDER BY n.amount / nullif(n.km, 0))::numeric), 'basis', basis,
        'recent', (SELECT jsonb_agg(jsonb_build_object('route', x.route, 'amount', x.amount, 'km', x.km, 'at', x.created_at, 'model', x.model) ORDER BY x.created_at DESC)
                   FROM (SELECT n2.route, n2.amount, n2.km, n2.created_at, a2.model FROM public.fleet_note n2 LEFT JOIN public.fleet_aircraft a2 ON a2.id = n2.aircraft_id
                          WHERE n2.kind IN ('quote', 'won') AND n2.amount IS NOT NULL AND n2.created_at > now() - interval '18 months'
                            AND (basis = 'class' OR n2.size = p_size) AND a2.class = p_cls
                            AND (p_km IS NULL OR n2.km BETWEEN p_km * 0.65 AND p_km * 1.35)
                          ORDER BY n2.created_at DESC LIMIT 4) x))
      INTO r
      FROM public.fleet_note n JOIN public.fleet_aircraft a ON a.id = n.aircraft_id
     WHERE n.kind IN ('quote', 'won') AND n.amount IS NOT NULL AND n.created_at > now() - interval '18 months'
       AND a.class = p_cls AND (basis = 'class' OR (p_size IS NOT NULL AND n.size = p_size))
       AND (p_km IS NULL OR n.km BETWEEN p_km * 0.65 AND p_km * 1.35);
    IF (r ->> 'n')::int >= 2 OR basis = 'class' THEN RETURN r; END IF;
  END LOOP;
  RETURN r;
END $$;

-- ---------------------------------------------------------------------------------------------------------------- operator page
CREATE OR REPLACE FUNCTION public.api_fleet_operator(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE o public.fleet_operator;
BEGIN
  PERFORM crm_private.fleet_require();
  SELECT * INTO o FROM public.fleet_operator WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Operator not found' USING ERRCODE = 'PT404'; END IF;
  RETURN jsonb_build_object(
    'id', o.id, 'name', o.name, 'city', o.city, 'address', o.address, 'phones', o.phones, 'emails', o.emails, 'aop', o.aop_no, 'aop_until', o.aop_valid_until,
    'desk_contact', o.desk_contact, 'desk_phone', o.desk_phone, 'desk_whatsapp', o.desk_whatsapp, 'partner', o.partner, 'dgca', o.on_dgca_list,
    'aircraft', coalesce((SELECT jsonb_agg(jsonb_build_object('id', a.id, 'reg', a.reg, 'model', a.model, 'cls', a.class, 'seats', a.seats, 'sn', a.seats_note,
        'st', a.state, 'seen', extract(epoch FROM a.seen_at)::bigint, 'inact', crm_private.fleet_inactive(a.seen_at),
        'at', (SELECT coalesce(p.city, p.name) FROM public.fleet_place p WHERE p.id = coalesce(a.place_id, a.home_place_id))) ORDER BY a.class, a.reg)
      FROM public.fleet_aircraft a WHERE a.operator_id = o.id), '[]'),
    'score', (SELECT jsonb_build_object('calls', count(*) FILTER (WHERE kind IN ('call', 'no_answer', 'quote', 'won', 'lost')),
        'no_answer', count(*) FILTER (WHERE kind = 'no_answer'), 'quotes', count(*) FILTER (WHERE kind = 'quote'),
        'won', count(*) FILTER (WHERE kind = 'won'), 'lost', count(*) FILTER (WHERE kind = 'lost'),
        'last', max(created_at) FILTER (WHERE kind <> 'note'),
        'median_quote', percentile_disc(0.5) WITHIN GROUP (ORDER BY amount) FILTER (WHERE kind IN ('quote', 'won') AND amount IS NOT NULL))
      FROM public.fleet_note WHERE operator_id = o.id),
    'notes', coalesce((SELECT jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'body', n.body, 'amount', n.amount, 'route', n.route,
        'reg', (SELECT x.reg FROM public.fleet_aircraft x WHERE x.id = n.aircraft_id), 'at', n.created_at,
        'by', (SELECT e.name FROM public.employee e WHERE e.id = n.created_by)) ORDER BY n.created_at DESC)
      FROM (SELECT * FROM public.fleet_note WHERE operator_id = o.id ORDER BY created_at DESC LIMIT 40) n), '[]'));
END $$;

-- ---------------------------------------------------------------------------------------------------------------- morning brief (CRM Home)
-- Open Book My Charter enquiries (last 14 days, not closed) with how many aircraft are within 300 km of the pickup now,
-- possible empty legs (and which open enquiries they fit), offers waiting, permits running out in 30 days, last check.
CREATE OR REPLACE FUNCTION public.api_fleet_brief() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.fleet_settings; leads jsonb := '[]';
BEGIN
  PERFORM crm_private.fleet_require();
  SELECT * INTO s FROM public.fleet_settings WHERE id;
  IF to_regclass('public.lead') IS NOT NULL AND EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'lead' AND column_name = 'charter_details') THEN
    EXECUTE $q$
      WITH l AS (
        SELECT l.id, l.charter_details AS cd, l.created_at FROM public.lead l
         WHERE l.segment = 'charter' AND NOT coalesce(l.closed, false) AND coalesce(l.status, '') NOT ILIKE 'not interested%'
           AND l.created_at > now() - interval '14 days'
           AND (nullif(l.charter_details ->> 'departureDate', '') IS NULL OR (l.charter_details ->> 'departureDate') >= to_char(now() AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM-DD'))
         ORDER BY l.created_at DESC LIMIT 6),
      r AS (
        SELECT l.*, (SELECT p FROM public.fleet_place p WHERE p.iata = substring(l.cd ->> 'from' FROM '\(([A-Z]{3})\)') OR p.code = substring(l.cd ->> 'from' FROM '\(([A-Z]{4})\)')
                      ORDER BY p.major DESC LIMIT 1) AS fp,
                    (SELECT p FROM public.fleet_place p WHERE p.iata = substring(l.cd ->> 'to' FROM '\(([A-Z]{3})\)') OR p.code = substring(l.cd ->> 'to' FROM '\(([A-Z]{4})\)')
                      ORDER BY p.major DESC LIMIT 1) AS tp FROM l)
      SELECT coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'from', split_part(r.cd ->> 'from', ' — ', 1), 'to', split_part(r.cd ->> 'to', ' — ', 1),
          'date', r.cd ->> 'departureDate', 'pax', r.cd ->> 'passengers', 'pref', r.cd ->> 'aircraftPreference',
          'from_code', (r.fp).code, 'to_code', (r.tp).code,
          'near', CASE WHEN (r.fp).id IS NULL THEN NULL ELSE (SELECT count(*) FROM public.fleet_aircraft a CROSS JOIN LATERAL crm_private.fleet_where(a) w
                    WHERE NOT a.hidden AND a.seats_note IS NULL AND w.lat IS NOT NULL AND w.source <> 'base'
                      AND crm_private.fleet_km(w.lat, w.lon, (r.fp).lat, (r.fp).lon) <= 300) END) ORDER BY r.created_at DESC), '[]')
        FROM r $q$ INTO leads;
  END IF;
  RETURN jsonb_build_object(
    'check', jsonb_build_object('ok_at', s.last_ok_at, 'at', s.last_sweep_at, 'error', s.last_error, 'enabled', s.enabled, 'matched', s.last_matched),
    'leads', leads,
    'empty_legs', coalesce((SELECT jsonb_agg(jsonb_build_object('aircraft_id', a.id, 'reg', a.reg, 'model', a.model, 'seats', a.seats,
        'at', coalesce(tp.city, tp.name), 'home', coalesce(hp.city, hp.name), 'at_code', tp.code, 'home_code', hp.code)) FROM public.fleet_aircraft a
        JOIN public.fleet_place tp ON tp.id = a.place_id JOIN public.fleet_place hp ON hp.id = a.home_place_id
       WHERE a.state = 'ground' AND a.seen_at > now() - interval '18 hours' AND a.home_source IN ('learned', 'desk') AND a.seats_note IS NULL
         AND crm_private.fleet_km(tp.lat, tp.lon, hp.lat, hp.lon) > 150), '[]'),
    'offers', (SELECT jsonb_build_object('draft', count(*) FILTER (WHERE status = 'draft'), 'confirmed', count(*) FILTER (WHERE status = 'confirmed'),
        'published', count(*) FILTER (WHERE status = 'published')) FROM public.fleet_offer WHERE date_to >= current_date AND status IN ('draft', 'confirmed', 'published')),
    'callbacks', public.api_fleet_callbacks(),
    'permits', coalesce((SELECT jsonb_agg(jsonb_build_object('name', o.name, 'until', o.aop_valid_until) ORDER BY o.aop_valid_until)
        FROM public.fleet_operator o WHERE o.aop_valid_until < current_date + 30), '[]'));
END $$;

-- ---------------------------------------------------------------------------------------------------------------- empty-leg offers
CREATE OR REPLACE FUNCTION public.api_fleet_offers() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.fleet_require();
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', f.id, 'aircraft_id', a.id, 'reg', a.reg, 'model', a.model, 'cls', a.class, 'operator', o.name,
      'operator_id', o.id, 'phone', coalesce(nullif(o.desk_phone, ''), o.phones[1]), 'whatsapp', o.desk_whatsapp,
      'from', jsonb_build_object('ident', fp.ident, 'code', fp.code, 'iata', fp.iata, 'city', coalesce(fp.city, fp.name), 'name', fp.name),
      'to', jsonb_build_object('ident', tp.ident, 'code', tp.code, 'iata', tp.iata, 'city', coalesce(tp.city, tp.name), 'name', tp.name),
      'km', round(crm_private.fleet_km(fp.lat, fp.lon, tp.lat, tp.lon)),
      'date_from', f.date_from, 'date_to', f.date_to, 'seats', coalesce(f.seats, a.seats), 'price', f.price, 'note', f.note,
      'status', CASE WHEN f.status IN ('draft', 'confirmed', 'published') AND f.date_to < (now() AT TIME ZONE 'Asia/Kolkata')::date THEN 'expired' ELSE f.status END,
      'created_at', f.created_at) ORDER BY f.date_from, f.id)
    FROM public.fleet_offer f JOIN public.fleet_aircraft a ON a.id = f.aircraft_id JOIN public.fleet_operator o ON o.id = a.operator_id
    JOIN public.fleet_place fp ON fp.id = f.from_place_id JOIN public.fleet_place tp ON tp.id = f.to_place_id
   WHERE f.date_to >= current_date - 30), '[]');
END $$;

-- Create (no id) or update an offer. Publishing needs the operator's confirmation first.
CREATE OR REPLACE FUNCTION public.api_fleet_offer_save(p jsonb) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE oid_ bigint := nullif(p ->> 'id', '')::bigint; cur public.fleet_offer; fpl int; tpl int; st text; df date; dt date;
BEGIN
  PERFORM crm_private.fleet_require();
  IF oid_ IS NOT NULL THEN
    SELECT * INTO cur FROM public.fleet_offer WHERE id = oid_ FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Offer not found' USING ERRCODE = 'PT404'; END IF;
  END IF;
  IF p ? 'from' THEN SELECT id INTO fpl FROM public.fleet_place WHERE ident = p ->> 'from' OR code = p ->> 'from' ORDER BY major DESC LIMIT 1;
    IF fpl IS NULL THEN RAISE EXCEPTION 'Unknown departure airport' USING ERRCODE = 'PT400'; END IF; END IF;
  IF p ? 'to' THEN SELECT id INTO tpl FROM public.fleet_place WHERE ident = p ->> 'to' OR code = p ->> 'to' ORDER BY major DESC LIMIT 1;
    IF tpl IS NULL THEN RAISE EXCEPTION 'Unknown arrival airport' USING ERRCODE = 'PT400'; END IF; END IF;
  st := coalesce(nullif(p ->> 'status', ''), cur.status, 'draft');
  IF st NOT IN ('draft', 'confirmed', 'published', 'sold', 'cancelled') THEN RAISE EXCEPTION 'Unknown status' USING ERRCODE = 'PT400'; END IF;
  IF st = 'published' AND coalesce(cur.status, 'draft') = 'draft' THEN
    RAISE EXCEPTION 'Confirm with the operator first, then publish' USING ERRCODE = 'PT400';
  END IF;
  df := coalesce(nullif(p ->> 'date_from', '')::date, cur.date_from, current_date);
  dt := coalesce(nullif(p ->> 'date_to', '')::date, cur.date_to, df + 2);
  IF dt < df THEN RAISE EXCEPTION 'The last date is before the first date' USING ERRCODE = 'PT400'; END IF;
  IF coalesce(fpl, cur.from_place_id) = coalesce(tpl, cur.to_place_id) THEN RAISE EXCEPTION 'From and to are the same place' USING ERRCODE = 'PT400'; END IF;
  IF oid_ IS NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.fleet_aircraft WHERE id = (p ->> 'aircraft_id')::uuid) THEN RAISE EXCEPTION 'Aircraft not found' USING ERRCODE = 'PT404'; END IF;
    IF fpl IS NULL OR tpl IS NULL THEN RAISE EXCEPTION 'Pick both airports' USING ERRCODE = 'PT400'; END IF;
    INSERT INTO public.fleet_offer (aircraft_id, from_place_id, to_place_id, date_from, date_to, seats, price, status, note, created_by)
    VALUES ((p ->> 'aircraft_id')::uuid, fpl, tpl, df, dt, nullif(p ->> 'seats', '')::int, nullif(p ->> 'price', '')::numeric, st,
            left(nullif(btrim(p ->> 'note'), ''), 500), crm_private.current_employee_id())
    RETURNING id INTO oid_;
  ELSE
    UPDATE public.fleet_offer SET from_place_id = coalesce(fpl, from_place_id), to_place_id = coalesce(tpl, to_place_id), date_from = df, date_to = dt,
      seats = CASE WHEN p ? 'seats' THEN nullif(p ->> 'seats', '')::int ELSE seats END,
      price = CASE WHEN p ? 'price' THEN nullif(p ->> 'price', '')::numeric ELSE price END,
      note = CASE WHEN p ? 'note' THEN left(nullif(btrim(p ->> 'note'), ''), 500) ELSE note END,
      status = st, updated_at = now()
     WHERE id = oid_;
  END IF;
  RETURN oid_;
END $$;

-- For bookmycharter.in (no sign-in): only published, current offers; no registration, no operator.
CREATE OR REPLACE FUNCTION public.api_public_empty_legs() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', f.id,
      'from', coalesce(fp.city, fp.name), 'from_code', coalesce(fp.iata, fp.code), 'to', coalesce(tp.city, tp.name), 'to_code', coalesce(tp.iata, tp.code),
      'date_from', f.date_from, 'date_to', f.date_to, 'aircraft', a.class, 'seats', coalesce(f.seats, a.seats), 'price', f.price) ORDER BY f.date_from), '[]')
    FROM public.fleet_offer f JOIN public.fleet_aircraft a ON a.id = f.aircraft_id
    JOIN public.fleet_place fp ON fp.id = f.from_place_id JOIN public.fleet_place tp ON tp.id = f.to_place_id
   WHERE f.status = 'published' AND f.date_to >= (now() AT TIME ZONE 'Asia/Kolkata')::date
$$;

-- ---------------------------------------------------------------------------------------------------------------- weather cache
CREATE OR REPLACE FUNCTION public.svc_fleet_metar_get(p_codes text[]) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object(
    'fresh', coalesce((SELECT jsonb_object_agg(icao, data) FROM public.fleet_metar WHERE icao = ANY (p_codes) AND fetched_at > now() - interval '30 minutes'), '{}'),
    'stale', coalesce((SELECT jsonb_agg(c) FROM unnest(p_codes) c WHERE c ~ '^[A-Z]{4}$'
                        AND NOT EXISTS (SELECT 1 FROM public.fleet_metar m WHERE m.icao = c AND m.fetched_at > now() - interval '30 minutes')), '[]'))
$$;
CREATE OR REPLACE FUNCTION public.svc_fleet_metar_put(p_codes text[], p_data jsonb) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  INSERT INTO public.fleet_metar (icao, data, fetched_at)
  SELECT c, p_data -> c, now() FROM unnest(p_codes) c
  ON CONFLICT (icao) DO UPDATE SET data = EXCLUDED.data, fetched_at = now()
$$;

-- ---------------------------------------------------------------------------------------------------------------- data checks
CREATE OR REPLACE FUNCTION public.api_fleet_quality() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.fleet_require();
  RETURN jsonb_build_object(
    -- no mobile number at all: WhatsApp impossible until the desk adds one
    'no_mobile', coalesce((SELECT jsonb_agg(jsonb_build_object('id', o.id, 'name', o.name, 'city', o.city, 'phone', o.phones[1]) ORDER BY o.name)
      FROM public.fleet_operator o
     WHERE o.on_dgca_list AND nullif(o.desk_whatsapp, '') IS NULL
       AND NOT EXISTS (SELECT 1 FROM unnest(o.phones || coalesce(o.desk_phone, '')) ph
                        WHERE right(regexp_replace(ph, '\D', '', 'g'), 10) ~ '^[6-9][0-9]{9}$'
                          AND length(regexp_replace(regexp_replace(ph, '\D', '', 'g'), '^(91|0)', '')) = 10)), '[]'),
    -- the same number listed for different operators
    'shared_phone', coalesce((SELECT jsonb_agg(jsonb_build_object('phone', x.ph, 'operators', x.names)) FROM (
        SELECT right(regexp_replace(ph, '\D', '', 'g'), 10) AS ph, jsonb_agg(DISTINCT o.name) AS names
          FROM public.fleet_operator o, unnest(o.phones) ph
         WHERE length(regexp_replace(ph, '\D', '', 'g')) >= 10 GROUP BY 1 HAVING count(DISTINCT o.id) > 1) x), '[]'),
    -- changed operator in the latest DGCA list update
    'moved', coalesce((SELECT diff -> 'moved_aircraft' FROM public.fleet_list_import WHERE diff IS NOT NULL ORDER BY id DESC LIMIT 1), '[]'),
    -- helipads with a guessed position
    'approx_places', coalesce((SELECT jsonb_agg(jsonb_build_object('ident', p.ident, 'name', p.name, 'city', p.city, 'lat', p.lat, 'lon', p.lon) ORDER BY p.name)
      FROM public.fleet_place p WHERE p.approx AND NOT p.edited), '[]'),
    'inactive', (SELECT count(*) FROM public.fleet_aircraft a WHERE crm_private.fleet_inactive(a.seen_at)),
    'tracking_since', (SELECT tracking_since FROM public.fleet_settings WHERE id));
END $$;

-- Correct an airport / helipad position (Fleet managers).
CREATE OR REPLACE FUNCTION public.api_fleet_place_save(p_ident text, p_lat double precision, p_lon double precision) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.fleet_require(true);
  IF NOT (p_lat BETWEEN 5 AND 38 AND p_lon BETWEEN 67 AND 98) THEN RAISE EXCEPTION 'That position is outside India' USING ERRCODE = 'PT400'; END IF;
  UPDATE public.fleet_place SET lat = p_lat, lon = p_lon, approx = false, edited = true WHERE ident = p_ident;
  IF NOT FOUND THEN RAISE EXCEPTION 'Place not found' USING ERRCODE = 'PT404'; END IF;
END $$;

-- =====================================================================================================================
-- 4b. Localities, callbacks, route memory
-- =====================================================================================================================
-- Nearest airport (with a runway, or a major one) and nearest helipad to any point: turns "Kamla Nagar" into DEL / a helipad.
CREATE OR REPLACE FUNCTION public.api_fleet_nearest(p_lat double precision, p_lon double precision) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.fleet_require();
  IF p_lat IS NULL OR p_lon IS NULL OR NOT (p_lat BETWEEN 5 AND 38 AND p_lon BETWEEN 67 AND 98) THEN RAISE EXCEPTION 'That place is outside India' USING ERRCODE = 'PT400'; END IF;
  RETURN jsonb_build_object(
    'airport', (SELECT jsonb_build_object('ident', p.ident, 'code', p.code, 'iata', p.iata, 'name', p.name, 'city', p.city, 'kind', p.kind, 'lat', p.lat, 'lon', p.lon,
        'runway_ft', p.runway_ft, 'km', round(crm_private.fleet_km(p_lat, p_lon, p.lat, p.lon)))
      FROM public.fleet_place p WHERE p.kind <> 'heliport' AND coalesce(p.runway_ft, 0) >= 4000
     -- a main airport (major, 5,000 ft+) wins unless a smaller strip is over 100 km closer
     ORDER BY crm_private.fleet_km(p_lat, p_lon, p.lat, p.lon) + CASE WHEN p.major AND p.runway_ft >= 5000 THEN 0 ELSE 100 END LIMIT 1),
    'helipad', (SELECT jsonb_build_object('ident', p.ident, 'code', p.code, 'iata', p.iata, 'name', p.name, 'city', p.city, 'kind', p.kind, 'lat', p.lat, 'lon', p.lon,
        'km', round(crm_private.fleet_km(p_lat, p_lon, p.lat, p.lon)))
      FROM public.fleet_place p WHERE p.kind = 'heliport' AND crm_private.fleet_km(p_lat, p_lon, p.lat, p.lon) <= 60
     ORDER BY crm_private.fleet_km(p_lat, p_lon, p.lat, p.lon) LIMIT 1));
END $$;

-- Areas and towns by name, accents and spaces ignored ("kamla nagar" finds Kamlānagar): exact, then starts-with, then inside,
-- then the alternate names; district seats and city sections first, then bigger places. Abandoned / historical places hidden.
CREATE OR REPLACE FUNCTION public.api_fleet_area_search(p_q text, p_limit int DEFAULT 6) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE q text := regexp_replace(lower(public.fleet_fold(coalesce(p_q, ''))), '[^a-z0-9]', '', 'g');
BEGIN
  PERFORM crm_private.fleet_require();
  IF length(q) < 3 THEN RETURN '[]'; END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('name', public.fleet_fold(x.name), 'area', nullif(public.fleet_fold(x.district), ''), 'city', NULL,
      'state', nullif(x.state, ''), 'lat', x.lat, 'lon', x.lon, 'type', x.kind) ORDER BY x.rk, x.big DESC, x.pop DESC NULLS LAST, x.name)
    FROM (SELECT a.*, CASE WHEN a.k = q THEN 0 WHEN a.k LIKE q || '%' THEN 1 WHEN a.k LIKE '%' || q || '%' THEN 2 ELSE 3 END AS rk,
                 (a.kind IN ('PPLC', 'PPLA', 'PPLA2', 'PPLX')) AS big
            FROM public.fleet_area a
           WHERE (a.k LIKE '%' || q || '%' OR a.kalt LIKE '%' || q || '%') AND coalesce(a.kind, '') NOT IN ('PPLQ', 'PPLH', 'PPLW')
           ORDER BY rk, big DESC, a.pop DESC NULLS LAST LIMIT greatest(1, least(coalesce(p_limit, 6), 12))) x), '[]');
END $$;

-- "Call back at 6 pm": a reminder on the operator (and aircraft / lead). Shown on Home and in Fleet until ticked.
CREATE OR REPLACE FUNCTION public.api_fleet_callback_add(p_operator uuid, p_at timestamptz, p_body text DEFAULT NULL, p_aircraft uuid DEFAULT NULL, p_lead uuid DEFAULT NULL) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE nid bigint;
BEGIN
  PERFORM crm_private.fleet_require();
  IF p_at IS NULL OR p_at < now() - interval '5 minutes' OR p_at > now() + interval '60 days' THEN RAISE EXCEPTION 'Pick a time in the next 60 days' USING ERRCODE = 'PT400'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.fleet_operator WHERE id = p_operator) THEN RAISE EXCEPTION 'Operator not found' USING ERRCODE = 'PT404'; END IF;
  IF p_aircraft IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.fleet_aircraft WHERE id = p_aircraft AND operator_id = p_operator) THEN
    RAISE EXCEPTION 'That aircraft is not with this operator' USING ERRCODE = 'PT400';
  END IF;
  INSERT INTO public.fleet_note (operator_id, aircraft_id, lead_id, kind, body, remind_at, created_by)
  VALUES (p_operator, p_aircraft, p_lead, 'note', coalesce(nullif(btrim(left(p_body, 2000)), ''), 'Call back'), p_at, crm_private.current_employee_id())
  RETURNING id INTO nid;
  RETURN nid;
END $$;

CREATE OR REPLACE FUNCTION public.api_fleet_callback_done(p_id bigint) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.fleet_require();
  UPDATE public.fleet_note SET done_at = now() WHERE id = p_id AND remind_at IS NOT NULL AND done_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Reminder not found or already done' USING ERRCODE = 'PT404'; END IF;
END $$;

-- Open reminders due by the end of today (IST) plus anything overdue; 'later' counts the rest.
CREATE OR REPLACE FUNCTION public.api_fleet_callbacks() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE eod timestamptz := ((now() AT TIME ZONE 'Asia/Kolkata')::date + 1)::timestamp AT TIME ZONE 'Asia/Kolkata';
BEGIN
  PERFORM crm_private.fleet_require();
  RETURN jsonb_build_object(
    'due', coalesce((SELECT jsonb_agg(jsonb_build_object('id', n.id, 'at', n.remind_at, 'body', n.body, 'operator', o.name, 'operator_id', o.id,
        'phone', coalesce(nullif(o.desk_phone, ''), o.phones[1]), 'whatsapp', o.desk_whatsapp, 'aircraft_id', n.aircraft_id,
        'reg', (SELECT a.reg FROM public.fleet_aircraft a WHERE a.id = n.aircraft_id), 'lead', n.lead_id,
        'by', (SELECT e.name FROM public.employee e WHERE e.id = n.created_by)) ORDER BY n.remind_at)
      FROM public.fleet_note n JOIN public.fleet_operator o ON o.id = n.operator_id
     WHERE n.remind_at IS NOT NULL AND n.done_at IS NULL AND n.remind_at < eod), '[]'),
    'later', (SELECT count(*) FROM public.fleet_note WHERE remind_at >= eod AND done_at IS NULL));
END $$;

-- Who quoted / won this route before (same direction or the reverse), last 18 months. The desk's own memory, nothing else.
CREATE OR REPLACE FUNCTION public.api_fleet_route(p_from text, p_to text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE f public.fleet_place; t public.fleet_place;
BEGIN
  PERFORM crm_private.fleet_require();
  SELECT * INTO f FROM public.fleet_place WHERE ident = p_from OR code = p_from OR iata = p_from ORDER BY major DESC LIMIT 1;
  SELECT * INTO t FROM public.fleet_place WHERE ident = p_to OR code = p_to OR iata = p_to ORDER BY major DESC LIMIT 1;
  IF f.id IS NULL OR t.id IS NULL THEN RETURN '[]'; END IF;
  RETURN coalesce((SELECT jsonb_agg(x ORDER BY x.at DESC) FROM (
      SELECT n.id, n.kind, n.amount, n.created_at AS at, o.name AS operator, o.id AS operator_id, a.id AS aircraft_id, a.reg, a.model,
             (n.from_place_id = t.id) AS reverse
        FROM public.fleet_note n JOIN public.fleet_operator o ON o.id = n.operator_id LEFT JOIN public.fleet_aircraft a ON a.id = n.aircraft_id
       WHERE n.kind IN ('quote', 'won') AND n.created_at > now() - interval '18 months'
         AND ((n.from_place_id = f.id AND n.to_place_id = t.id) OR (n.from_place_id = t.id AND n.to_place_id = f.id))
       ORDER BY n.created_at DESC LIMIT 8) x), '[]');
END $$;

-- =====================================================================================================================
-- 5. Grants
-- =====================================================================================================================
DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'public' AND p.proname LIKE 'api\_fleet\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'public' AND p.proname LIKE 'svc\_fleet\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
  END LOOP;
  REVOKE ALL ON FUNCTION public.fleet_fold(text) FROM PUBLIC, anon, authenticated;
  REVOKE ALL ON FUNCTION public.api_public_empty_legs() FROM PUBLIC;
  GRANT EXECUTE ON FUNCTION public.api_public_empty_legs() TO anon, authenticated;
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'crm_private' AND p.proname LIKE 'fleet\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
END $$;

-- =====================================================================================================================
-- 6. Schedule: one check a day at 05:30 IST (00:00 UTC). Everything else is the manual Refresh button.
-- =====================================================================================================================
DO $$
DECLARE hdr text := $h$jsonb_build_object('Content-Type', 'application/json', 'x-cron-token', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'crm_cron_token'))$h$;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') AND EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_net') THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname IN ('crm-fleet-sweep', 'crm-fleet-homes', 'crm-fleet-retry');
    -- 06:30 IST: only acts when the 05:30 check failed (svc_fleet_plan p_retry)
    PERFORM cron.schedule('crm-fleet-retry', '0 1 * * *', format($j$SELECT net.http_post(url := 'https://syytqcadmtgowckdnbqh.supabase.co/functions/v1/crm-fleet',
      headers := %s, body := '{"job": "sweep", "retry": true}'::jsonb, timeout_milliseconds := 120000)
      WHERE (SELECT enabled FROM public.fleet_settings WHERE id)$j$, hdr));
    PERFORM cron.schedule('crm-fleet-sweep', '0 0 * * *', format($j$SELECT net.http_post(url := 'https://syytqcadmtgowckdnbqh.supabase.co/functions/v1/crm-fleet',
      headers := %s, body := '{"job": "sweep"}'::jsonb, timeout_milliseconds := 120000)
      WHERE (SELECT enabled FROM public.fleet_settings WHERE id)$j$, hdr));
  END IF;
END $$;
