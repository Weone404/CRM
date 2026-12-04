-- Fleet: everything in one paste (156_fleet.sql + 156b_fleet_seed.sql). Supabase > SQL Editor > New query > paste > Run.
-- Safe to run again. Undo: 156_fleet_down.sql.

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

-- 156b: Fleet seed data. DGCA List of Non-Scheduled Operators, updated as on 31.10.2026 (142 operators, 471 aircraft),
-- and India airports/heliports from OurAirports (public domain) with the longest open runway. Generated by scripts; re-runnable.
-- Run AFTER 156_fleet.sql. Existing rows are updated, desk notes/status/positions are never touched.

INSERT INTO public.fleet_list_import (id, list_date, source_name, operators, aircraft, applied_at) VALUES (1, '2026-10-31', 'DGCA List of Non-Scheduled Operators (31.10.2026)', 142, 471, now()) ON CONFLICT (id) DO NOTHING;

WITH src (sno, name, address, city, phones, emails, aop_no, aop_valid_until) AS (VALUES
(1,'Aerokalinga Aviation Pvt. Ltd.','C/O - MR SUDHIR KUMAR MISHRA,, AT- BANIABAHAL,P.O-, HULURUSINGHA, DIST- ANGUL , ODISHA, PIN- 759122.','Angul',ARRAY['+91 9338527773']::text[],ARRAY['capt.sandeepmishra@gmail.com']::text[],'17/2025','2030-10-15'),
(2,'Afcom Holdings Ltd.','2, LIC Colony,, Dr. Radhakrishnan Nagar,, Thiruvanmiyur,, Chennai, Tamil Nadu - 600041,, India.','Chennai',ARRAY['+91 44 22213333']::text[],ARRAY['deepak@afcomcargo.com']::text[],'12/2024','2029-12-11'),
(3,'Airports Authority of India','Flight Inspection Unit, Rajiv Gandhi, Bhawan, Safdarjung Airport,, New Delhi – 110003.','New Delhi',ARRAY['011-24611077']::text[],ARRAY['fiuops@aai.aero']::text[],'03/2019','2029-05-14'),
(4,'Air Charters Services Pvt. Ltd.','BMC Complex, 2nd Floor, H-10,, Plaza Cinema Building,, Connaught Place,, New Delhi-110001.','New Delhi',ARRAY['011-25674449']::text[],ARRAY['sunil@aircharterservices.com']::text[],'15/2008','2029-05-14'),
(5,'Aman Aviation & Aerospace Solutions Pvt. Ltd.','Juhu Airport, off S V Road,, Vile Parle (W),, Mumbai- 400056','Mumbai',ARRAY['022-42664700']::text[],ARRAY['am@amanaviation.in']::text[],'10/2012','2028-09-13'),
(6,'Aone Helicopters Private Limited','Aone Helipad, Plot no. 82,, Shree Narayan Bharat Vihar Farms,, VPO- Malikpur, Via Govindgarh,, Tehsil- Chomu, Jaipur, Rajasthan,, India -303712','Jaipur',ARRAY['9166686166']::text[],ARRAY['ceo@aonehelicopters.com']::text[],'07/2026','2031-04-15'),
(7,'AR Airways Pvt. Ltd.','304, 3rd Floor, Bhanot Corner,, Pamposh Enclave, Greater, Kailash-1,, New Delhi-110048','New Delhi',ARRAY['011-26779093']::text[],ARRAY['radhey.gautam@cluboneair.com']::text[],'01/2005','2029-05-11'),
(8,'Aryan Aviation Pvt. Ltd.','801 & 802, 8th Floor, Classic, Pantagon, Western Express Highway,, Near Bisleri Factory, Andheri East,, Mumbai-400099.','Mumbai',ARRAY['022-66249000']::text[],ARRAY['gm@aryanaviation.com']::text[],'13/2009','2029-04-07'),
(9,'Arrow Aircrafts Sales & Charters Pvt. Ltd.','A-50, Ground Floor, Road No.4,, Mahipalpur Extension New Delhi-, 110 037.','New Delhi',ARRAY['011-42198327']::text[],ARRAY['shailendra@arrowaircraft.com']::text[],'04/2014','2028-03-10'),
(10,'Aurea Aviation Private Limited','Office 49, Kalpataru Avenue, Opp., ESIS Hospital, Akurli Road, Kandivali, East, Mumbai – 400101','Mumbai',ARRAY['+91-22-28851999']::text[],ARRAY['rajesh@aureaaviation.com']::text[],'06/2026','2031-03-29'),
(11,'Avenor Aviation LLP','Unit no.602, survey no.129 and 130,, Aquila Apartment , Plot no.101 ,, Anand Park , Aundh , Pune ,, Maharashtra 411007','Pune',ARRAY['020–25880110']::text[],ARRAY['accountablemanager@avenoraviation.com']::text[],'08/2026','2031-07-09'),
(12,'Aviation Connectivity & Infrastructure Developers Pvt. Ltd.','101, Block A, Hartraon Technology, Park, Plot No. 25A, Electronic City,, Sector-18, Udyog Vihar, Ohase-IV,, Gurugram-122015.','Gurugram',ARRAY['0124-4007099']::text[],ARRAY['ceo@flyairtaxi.in']::text[],'07/2023','2028-07-02'),
(13,'Avocet Aviation Pvt. Ltd.','B Safal House, Near Tej Motors,, Off SG Road, Behind Mirch Masala, Restaurant, Ahmedabad-380059.','Ahmedabad',ARRAY['079-26445605']::text[],ARRAY['yashpal@avocet.co.in']::text[],'10/2023','2028-11-01'),
(14,'Bajaj Aviation Pvt. Ltd.','117, 11th Floor, Bajaj Bhawan,, 226 Nariman Poin, Mumbai,, Maharashtra, India-400021.','Mumbai',ARRAY['022-22049056']::text[],ARRAY['srisanth@bajajaviation.com']::text[],'14/2012','2028-12-10'),
(15,'Baramati Agro Limited','Farena Corporate Park,, 4th Floor, Near Seasons Mall,, Magarpatta Road, Hadapsar,, Pune- 411028, India.','Pune',ARRAY['+91 20 67482800']::text[],ARRAY['aviation@baramatiagro.com']::text[],'14/2025','2031-09-17'),
(16,'Bativala M Bhagvati Flying Charters LLP','Flat No. 8, 2nd Floor, Tajkamal Bldg,, Flat No. 8, 2nd Floor, Tajkamal Bldg,, 12th Road, Santacruz West,, Mumbai-400055.','Mumbai',ARRAY['022-26126288']::text[],ARRAY['am@flyingcharters.com']::text[],'05/2023','2028-05-31'),
(17,'B.G. Shirke Construction Technology Pvt. Ltd.','72-76 Industrial Estate Mundhwa,, Pune-411 036.','Pune',ARRAY['020-26813085']::text[],ARRAY['phalkedhananjay@gmail.com']::text[],'10/2010','2028-12-21'),
(18,'Bluecraft Aviation Pvt Ltd','2nd Floor ,10 Abhishree Corporate, Park , Bopal Ambali Road, Nr Swagat, Bungalow BRTS Bus Stand ,, AHMEDABAD, Gujarat, India, 380058','Ahmedabad',ARRAY['9978111041']::text[],ARRAY['info@bluecraftaviation.com']::text[],'09/2026','2031-07-15'),
(19,'Carewell Aviation India Pvt. Ltd.','23/24 RADHA BAZAR STREET, 5th, FLOOR, SETHIA HOUSE,, KOLKATA-700001','Kolkata',ARRAY['033-35034455']::text[],ARRAY['pawan@carewellaviation.com']::text[],'11/2023','2028-11-09'),
(20,'Charlie Foxtrot Aviation Service Pvt. Ltd.','B-7/75/1, Safadarjung Devlp Area,, South Delhi,, New Delhi-110022.','New Delhi',ARRAY['011-26102644']::text[],ARRAY['am@charliefoxtrot.in']::text[],'03/2020','2030-12-27'),
(21,'Chipsan Aviation Pvt. Ltd.','234, Vasant Enclave, Vasant Vihar,, New Delhi-110057','New Delhi',ARRAY['011-49126840']::text[],ARRAY['am@chipsan.com']::text[],'04/2017','2029-05-22'),
(22,'Dadachanji Aviation Pvt. Ltd.','Free Press House, 7th Floor,, 72-73, Free Press Journal Marg,, Nariman Point, Mumbai-400021., Maharashtra, India.','Mumbai',ARRAY['079-26445605']::text[],ARRAY['am@dadachanjiaviation.com']::text[],'11/2024','2029-10-29'),
(23,'Davangere Sugar Company Ltd.','No.19, Shivashankar Plaza, 3rd Floor,, Richmond Circle, Lalbagh Road,, Bangalore-560 027','Bengaluru',ARRAY['080-25230444']::text[],ARRAY['ratnarajcp.dscl@gmail.com']::text[],'04/2012','2028-04-29'),
(24,'Deccan Charters Pvt. Ltd.','Jakkur aerodrome, Bellary Road,, Bangalore-560064','Bengaluru',ARRAY['080-42459696']::text[],ARRAY['am@deccanair.com']::text[],'26/2008','2028-10-06'),
(25,'Dhillon Aviation Pvt. Ltd.','A-883C, Sushant Lok 1,, Gurgaon, Haryana-122001.','Gurugram',ARRAY['0124-4019203']::text[],ARRAY['dhillon.aviation1@gmail.com']::text[],'05/2005','2028-09-07'),
(26,'Dunes Aviation Private Limited','A - 62/63, Krishna Nagar, New Pali, Road, Jodhpur, Jodhpur, Rajasthan,, lndia, 342005.','Jodhpur',ARRAY['079 49384411']::text[],ARRAY['am@dunesair.in']::text[],'08/2024','2029-10-13'),
(27,'E-Factor Adventure Tourism (P) Ltd.','101-A, Kundan Kutir, Hari Nagar,, Ashram,, New Delhi – 110014','New Delhi',ARRAY['0141-2783154']::text[],ARRAY['samit@efactor4u.com']::text[],'01/2008','2029-01-01'),
(28,'EHA Aviation Pvt. Ltd.','No. 809, Akik Tower, NR. Pakvan 2,, Opp. Rajpath Club, S G Highway,, Bodakdev, Ahmedabad, Gujarat -, 380054','Ahmedabad',ARRAY['079-35637424']::text[],ARRAY['operations@ehaaviation.com']::text[],'01/2022','2027-03-31'),
(29,'EIH Ltd.','7, Sham Nath Marg,, New Delhi-110054','New Delhi',ARRAY['011-23890505']::text[],ARRAY['director.aviation@oberoigroup.com']::text[],'02/1996','2029-08-01'),
(30,'Empire Aircraft Management Services Pvt. Ltd.','3rd Floor, No.11 Commissariat Road, Bengaluru-560 025.','Bengaluru',ARRAY['080-46741000']::text[],ARRAY['qualityind@empire.aero']::text[],'08/2017','2027-03-31'),
(31,'EMSOS Aviation Private Limited','2-C, 6-Tilak Marg,, New Delhi – 110 001.','New Delhi',ARRAY['011-47018222']::text[],ARRAY['am@emsosav.com']::text[],'11/2022','2027-10-11'),
(32,'Everdeliver Logistics Pvt. Ltd.','55/B, MIRZA GHALIB STREET,, KOLKATA, WEST BENGAL – 700 016','Kolkata',ARRAY['06532 -796030']::text[],ARRAY['Operations@everdeliver.in']::text[],'02/2025','2030-01-23'),
(33,'Falcon Aviation Services Pvt. Ltd.','H. No. 534, Urban Estate,, Phase-2, Garha, Jalandhar,, Punjab-144022.','Jalandhar',ARRAY['0181-3565152']::text[],ARRAY['am@faspl.co.in']::text[],'06/2024','2029-06-24'),
(34,'Fairwinds Aviation Pvt. Ltd.','B XX, 3168, Street No. 7,, Gurdev Nagar, Ludhiana,, Punjab-140001.','Ludhiana',ARRAY['0161-5079410']::text[],ARRAY['fairwinds.ldh@gmail.com']::text[],'01/2019','2029-01-10'),
(35,'Fern Aviation India Pvt. Ltd.','B272, Ground Floor,, Greater Kailash, Part-I,, New Delhi-110048','New Delhi',ARRAY['0120-4207776']::text[],ARRAY['info@fernaviation.com']::text[],'07/2017','2027-08-21'),
(36,'Flaps Aviation Pvt. Ltd.','250/15, Arya Nagar,, Jhajjar, Haryana – 124 103.','Jhajjar',ARRAY['011-25652234']::text[],ARRAY['gyan@flapsaviation.in']::text[],'07/2022','2027-09-20'),
(37,'FLYSBS AVIATION LIMITED','FLAT 101, CORNER STONE APTS,, NEW NO 60, MMTC COLONY,, MAIN, ROAD, NANGANALLUR, CHENNAI,, India, 600061','Chennai',ARRAY['+914423453116']::text[],ARRAY['kannan@sbsaviation.in']::text[],'13/2023','2028-12-18'),
(38,'Forum I Aviation Pvt. Ltd.','505, G+5 Building. Opp. Domestic, Airport Terminal, IGI Airport,, New Delhi-110037.','New Delhi',ARRAY['011-25674286']::text[],ARRAY['harry@forum1aviation.net']::text[],'01/2006','2029-03-20'),
(39,'Freedom Charter Services Pvt. Ltd.','18, Ali Chambers, 2nd Floor,, 18, Ali Chambers, 2nd Floor,, Nagindas Master Road,Fort, Mumbai -, 400 001','Mumbai',ARRAY['022 - 40794700']::text[],ARRAY['am@flyfreedom.in']::text[],'01/2013','2029-01-28'),
(40,'Global Vectra Helicorp Limited','C-He & Hf, Airports Authority of, India, Civil Aerodrome, Juhu,, Mumbai-400 054','Mumbai',ARRAY['022 - 61409273']::text[],ARRAY['maneesh@gvhl.net']::text[],'08/1998','2028-04-28'),
(41,'Ghodawat Enterprises Pvt. Ltd.','Star House, Plot No. 438, P.B. 118,, Jaysingpur, Dist.: Kolhapur,, Maharashtra - 416 101','Kolhapur',ARRAY['02322 - 255212 - 255 218']::text[],ARRAY['suresh.karelam@starair.in']::text[],'06/2014','2028-03-17'),
(42,'GMR Aviation Pvt. Ltd.','Room No. 10, Ground floor,, Udaan Bhawan, Terminal 1D,, Indira Gandhi International Airport,, New Delhi - 110037.','New Delhi',ARRAY['011-39585858']::text[],ARRAY['ashok.gopinath@gmrgroup.in']::text[],'06/2007','2028-08-06'),
(43,'Golden Baritone Private Limited (JATAYU)','Plot No:5/ 3rd & 4th Floor,, KH No. 349,, Jayakunj Village, Shabad, Mohammadpur,, New Delhi- 110061','New Delhi',ARRAY['011-46056562']::text[],ARRAY['accountablemanager@jetayou.com']::text[],'13/2025','2030-09-14'),
(44,'Golden Crane Aviation Pvt. Ltd.','125A, Lenin Sarani,, Kolkata, West Bengal,, 700013.','Kolkata',ARRAY['033-22653188']::text[],ARRAY['am@goldencrane.in']::text[],'03/2023','2028-03-08'),
(45,'GSEC Aviation Limited','2nd Floor, Gujarat Chamber''s, Building,, Ashram Road, Ahmedabad,, AHMEDABAD, Gujarat, India-, 380009.','Ahmedabad',ARRAY['+91 79 2655 4100']::text[],ARRAY['naveen.kumar@gsecaviation.com']::text[],'15/2025','2030-09-21'),
(46,'Himalyaputra Aviation Ltd.','54, J.A. Annexe, Basant Lok, Vasant, Vihar, New Delhi-110 057.','New Delhi',ARRAY['011 - 26141540','26147411']::text[],ARRAY['julian.dsouza@adani.com']::text[],'11/2012','2028-10-09'),
(47,'Himalayan Heli Services Ltd.','104,7 L.S.C. Madangir,, New Delhi-110 062.','New Delhi',ARRAY['011 - 41649348']::text[],ARRAY['operations@himalayanheli.com']::text[],'01/2002','2029-01-17'),
(48,'Heritage Aviation Pvt. Ltd.','506, 5th Floor, Bhikaji Cama, Bhawan,Bhikaji Cama Place, New, Delhi-110 066.','New Delhi',ARRAY['011-41600238']::text[],ARRAY['rohit.mathur@heritageaviation.in']::text[],'04/2015','2029-06-30'),
(49,'Heligo Charters Pvt. Limited','Hangar No. 3A, Juhu Airport,, S.V.Road, Vile parle(W), Mumbai-400, 056','Mumbai',ARRAY['022-26613245']::text[],ARRAY['am@heligo.in']::text[],'01/2009','2029-02-10'),
(50,'Himanad Management Services Private Limited','7th Floor, Wing A, Milestone, Experion Centre, Sector 15,, Silokhera, Gurugram, Haryana-, 122001','Gurugram',ARRAY['0124-6900250']::text[],ARRAY['contact@himanad.com']::text[],'16/2025','2030-09-22'),
(51,'HN Safal Aviation Pvt. Ltd.','Safal House, Beside Circle P Complex,, Nr. Prahlad Nagar Cross Road, S.G., Highway, Ahmedabad, Gujarat-, 380015.','Ahmedabad',ARRAY['079- 40800800']::text[],ARRAY['ops@hnsafal.com']::text[],'07/2019','2029-10-24'),
(52,'Hyderabad Airlines Pvt. Ltd.','Plot No. 213, Film Nagar, Hyderabad-, 500096.','Hyderabad',ARRAY['040- 23554125']::text[],ARRAY['info@hyderabadairlines.com']::text[],'14/2022','2027-12-12'),
(53,'IIC Technologies Limited','8-2-350/5/b-22, Road No.3, Banjara, Hills, Hyderabad-500 034','Hyderabad',ARRAY['040-39144444']::text[],ARRAY['vijay.madhavarapu@iictechnologies.com']::text[],'06/2015','2029-07-09'),
(54,'Indocopters Pvt. Ltd.','A-54, Kailash Colony,, New Delhi.','New Delhi',ARRAY['011 - 43171111']::text[],ARRAY['info@indocopters.com']::text[],'06/2006','2028-08-24'),
(55,'Indo Pacific Aviation Pvt. Ltd.','14/20, Vasant Vihar,, New Delhi - 110 057','New Delhi',ARRAY['011- 40845858']::text[],ARRAY['accountable.manager@indopacific.in']::text[],'03/1997','2028-10-14'),
(56,'India Flysafe Aviation Ltd.','28 Najafgarh Road,, New Delhi-110015','New Delhi',ARRAY['011-47104526']::text[],ARRAY['am@indiaflysafe.com']::text[],'09/2004','2028-12-14'),
(57,'Innxt Aviation Pvt. Ltd.','S. No. 29, H. N. 20, Kondhwa KD,, Near Shera School,, Pune, Maharashtra-411048','Pune',ARRAY['020-29704521']::text[],ARRAY['innxtaviation@gmail.com']::text[],'03/2021','2031-10-25'),
(58,'IRM Pvt. Ltd.','IRM House, Kalpana Society, Sardar, Samaj Sewa Road, Navrangpura,, Ahmedabad - 380 009','Ahmedabad',ARRAY['079 - 26562615']::text[],ARRAY['kh.jain@irmltd.co.in']::text[],'09/2014','2028-07-03'),
(59,'Jetlinr Airways Pvt. Ltd.','A1/03, A1 Block,4th Floor, Sushant, Lok 2, Sector 55, Gurgaon- 122011,, Haryana','Gurugram',ARRAY['+919818015157']::text[],ARRAY['alekh.jain@irmltd.co.in']::text[],'12/2026','2031-10-22'),
(60,'Jet Serve Aviation Pvt. Ltd.','Indraprastha Aerospace &, Knowledge Park, Delhi-Jaipur, Highway (NH-08), Sector-77,, Gurugram, Haryana-122004.','Gurugram',ARRAY['0124-2214021']::text[],ARRAY['srola@jetaviation.co.in']::text[],'02/2017','2029-02-09'),
(61,'Jhankar Aviation Pvt. Ltd.','Jhankar Sr. Sec. School,, Shikohpur, Gurugram, Manesar, Gurgaon,, Haryana-122050.','Gurugram',ARRAY['011-45528003']::text[],ARRAY['jhankaraviationops@gmail.com']::text[],'13/2022','2027-11-10'),
(62,'Joyalukkas India Limited','DOOR NO 5/309-3, BISHOP, ALAPATT ROAD,, FATHIMA NAGAR, MISSION, QUARTERS,, THRISSUR, KERALA , INDIA -, 680005.','Thrissur',ARRAY['+91 487 2329222']::text[],ARRAY['am@joyalukkas.com']::text[],'05/2025','2030-02-26'),
(63,'Kainos Aviation Private Limited','4911, Amaltas Drive, First Floor, DLF, Phase-4, Near Galleria Market, DLF, QE, Gurgaon-122002, Hayyana,, India.','Gurugram',ARRAY['0124-4238657']::text[],ARRAY['info@kainosaviation.com']::text[],'01/2024','2029-01-04'),
(64,'Kairamya Aviation Pvt. Ltd.','6th Floor, New Astral House,, Opp. Satyam Corporate House,, Off S G Highway, Ahmedabad-, 380059., India.','Ahmedabad',ARRAY['+91 79 66212000']::text[],ARRAY['info@kairamyaair.com']::text[],'19/2025','2029-11-24'),
(65,'Kakini Enterprises Pvt. Ltd.','#204, Ashoka Capitol, Road No. 2,, Banjara Hills, Hyderabad,, Telangana-500034.','Hyderabad',ARRAY['040-46021833']::text[],ARRAY['ceo@bluhorse-kepl.in']::text[],'06/2023','2028-06-05'),
(66,'KAN Aerofoil Private Limited','603, Aamrakunj Avis,, Near Tapovan Circle,, Motera Gandhinagar Road,, Motera, Chandkheda,, Gandhinagar Ahmedabad - 382424,, Gujarat.','Ahmedabad',ARRAY['06352842821']::text[],ARRAY['am@kanaero.com']::text[],'09/2024','2029-10-16'),
(67,'Karnavati Aviation Pvt. Ltd.','Adani House, NR, Mithakhali, Six, Rods, Navrangpura,, Ahmedabad - 380 009','Ahmedabad',ARRAY['079 - 25555239']::text[],ARRAY['julian.dsouza@adani.com']::text[],'22/2008','2028-08-06'),
(68,'Kelachandra Logistics Pvt. Ltd.','#16, St. Mark’s Road,, Bangalore-560001.','Bengaluru',ARRAY['+91-80-46384900']::text[],ARRAY['uksharma@kelachandragroup.com']::text[],'04/2019','2029-06-13'),
(69,'Kestrel Aviation Pvt. Ltd.','Airport Authority of India,, Juhu Airport, Mumbai,, Maharashtra, India, 400056','Mumbai',ARRAY['022 - 26601023']::text[],ARRAY['AM@kestrel-aviation.com']::text[],'14/2008','2029-05-08'),
(70,'Khazana Jewellery Pvt. Ltd.','252A TTK Road, Alwarpet,, Chennai-600018, Tamilnadu','Chennai',ARRAY['044-40097724']::text[],ARRAY['am@kingjets.in']::text[],'03/2017','2029-03-28'),
(71,'Kingscraft Aviation Private Limited','702, Platinum Square, Next to Hotel, Hyatt, Viman Nagar,, Pune, Maharashtra, India, 411014','Pune',ARRAY['+91 8956438691']::text[],ARRAY['am@flykings.com']::text[],'01/2026','2031-01-04'),
(72,'Krystal Aviation Services Pvt. Ltd.','15A/17, SHIVAJI FORT CO. OP. HSG., SOC.,, DUNCAN CAUSEWAY ROAD,, NEAR SION TALAO,, MUMBАІ, МАНАRASHTRA,, INDIA, 400022','Mumbai',ARRAY['+91 9821058304']::text[],ARRAY['aviation.services@krystal-group.com']::text[],'11/2026','2031-10-14'),
(73,'Kyathi Climate Modification Consultants LLP','No. 6/6/2, Yashodanagara,, Jakkur Plantation, Opp. Jakkur Flying, School, Bellary Road, Bangalore-, 560064.','Bengaluru',ARRAY['080-28564041']::text[],ARRAY['am@flykings.com']::text[],'04/2020','2030-12-27'),
(74,'Lakeworkoffice Club Pvt. Ltd.','E-5 F/F L/SIDE OLD NO 133, WESTERN MARG LANE NO 1,, GADAIPUR NEW DELHI, SOUTH, WEST DELHI Delhi, India, 110030','New Delhi',ARRAY['011-44792083']::text[],ARRAY['abhinavtripathi@lakeworkoffice.com']::text[],'10/2025','2030-09-09'),
(75,'LCL Aviation Pvt. Ltd. (ECOJET)','D-3/A, Panki Industrial Estate,, Kanpur, Uttar Pradesh – 208022.','Kanpur',ARRAY['011-30641776']::text[],ARRAY['am@lclaviation.com']::text[],'09/2022','2027-09-27'),
(76,'LMCS Infra Holdings Pvt. Ltd.','Room No. 306, G+5 Building, Opp., Terminal-1, IGI Airport, New Delhi -, 110 037','New Delhi',ARRAY['011 - 26854090']::text[],ARRAY['acctmgr@flylotus.aero']::text[],'05/2016','2028-10-25'),
(77,'L & T Aviation Services Pvt. Ltd.','L & T house, Ballard Estate, P.O. Box -, 278, Mumbai - 400 001','Mumbai',ARRAY['022 - 67525656']::text[],ARRAY['ashutosh.v@larsentoubro.com']::text[],'06/2010','2028-11-02'),
(78,'MAB Aviation Pvt. Ltd.','B1 , Ashok Guruprasad CHS,, [ Behind SVC Bank ] Hanuman Road,, Vile Parle [E] Mumbai - 400 057.','Mumbai',ARRAY['022 - 26615165 F ax : 022-26615165']::text[],ARRAY['areez.vakil@mabaviation.com']::text[],'06/2016','2028-12-22'),
(79,'Maharaja Aviation Pvt. Ltd.','A-87, Road No-2, Mahipalpur Ext.,, New Delhi-110 037','New Delhi',ARRAY['011 - 40586165']::text[],ARRAY['info@maharajaaviation.com']::text[],'07/2015','2027-08-26'),
(80,'Mahindra Airways Ltd.','Mahindra Towers,, Pandurang Budhkar Marg,, NR. Doordarshan Kendra,, Worli, Mumbai 400018., India.','Mumbai',ARRAY['+91 22 24901441']::text[],ARRAY['NISAL.NITIN@mahindra.com']::text[],'10/2024','2029-10-27'),
(81,'Malhotra Helikopters Pvt. Ltd.','Ground Floor, Flat No. 2,, Pitamjali Building, Near Iswarilala, Park, Vile Parle West, Mumbai-, 400056.','Mumbai',ARRAY['022-26156552']::text[],ARRAY['ops@mhpl.in']::text[],'01/2023','2028-01-11'),
(82,'Mandke and Mandke Infrastructure Pvt. Ltd.','1132/2, Alankar Bhawan, Opp. Police, Ground, F.C.Road, Shivajinagar, Pune, 411 016','Pune',ARRAY['020 - 25652521','25652213']::text[],ARRAY['info@sudhirmandke.com-']::text[],'01/2015','2029-02-12'),
(83,'Media House DND Private Limited','HM Strafford, 29/4, 3rd Floor,, 7th Cross, Vasanthnagar,, Bengaluru, karnataka-560052','Bengaluru',ARRAY['+91 80 29915335']::text[],ARRAY['am.dndmedia@gmail.com']::text[],'05/2024','2029-02-27'),
(84,'Miraj Aviation Pvt. Ltd.','301, 3Rd Floor, Acme Plaza 2,, Andheri Kurla Road,, Opp Sangam, Theatre, Andheri (E), Mumbai,, Mumbai, Maharashtra, India, 400059','Mumbai',ARRAY['+91 88000 02334']::text[],ARRAY['aviation@mirajgroup.in']::text[],'10/2026','2031-09-29'),
(85,'Modifi Aviations Pvt. Ltd.','Farm House No. 16 & 17,, Vedic Village, Sikharpur,, North 24 Parganas,, West Bengal, India, 700135','North 24 Parganas',ARRAY['+91 7003196374']::text[],ARRAY['am@modifiaviations.com']::text[],'02/2026','2031-02-10'),
(86,'MSPL Ltd.','Baldota Bhawan,117, Maharshi, Karve Road, Mumbai - 400 020','Mumbai',ARRAY['08394 - 232002']::text[],ARRAY['accountablemanager@mspllimited.com']::text[],'02/2009','2027-02-11'),
(87,'Mytri Aviation Pvt. Ltd.','S-2, TIE, BALANAGAR,, HYDERABAD-500037.','Hyderabad',ARRAY['040-44336700']::text[],ARRAY['am@mytriaviation.in']::text[],'01/2018','2028-07-02'),
(88,'Navdurga Aviation Pvt. Ltd.','(i) 51, Pratap Vihar, Part-1, Street, No.2, Kirari Extension New Delhi-, 110086','New Delhi',ARRAY['011-40197185']::text[],ARRAY['am@navdurgaaviation.com']::text[],'15/2022','2027-12-27'),
(89,'NIBE AERONAUTICS LIMITED','7th Floor, The Melange,, Bhosari, Haveli,, Pune, Maharashtra., India-411012.','Pune',ARRAY['+91 20 69133788']::text[],ARRAY['sourabh.jangid@nibeaeronautics.com']::text[],'06/2025','2029-05-27'),
(90,'Niraant Aviation Pvt. Ltd.','3rd Floor, Sheil Estate, Dani Corporate Park, CST Rd Vidyanagari, Mumbai, Maharashtra, India 400098.','Mumbai',ARRAY['+91 99207 73000']::text[],ARRAY['Shamsher.sindhu@uskcapital.com']::text[],'12/2025','2030-09-10'),
(91,'OSS Air Management Pvt. Ltd.','Property No. 94, Block-B, 1st Floor,, Pocket-10, Sector-13, Dwarka, New, Delhi-110075.','New Delhi',ARRAY['011 - 41312000']::text[],ARRAY['sr.solanki@ossair.com']::text[],'02/2006','2029-04-03'),
(92,'Pawan Hans Ltd.','C-14, Sector-1, Noida-201301.','Noida',ARRAY['0120-2476449']::text[],ARRAY['jitendra.negi@pawanhans.co.in']::text[],'02/1998','2029-03-14'),
(93,'PILGRIMAGE AVIATION PRIVATE LIMITED','8/11, 1ST FLOOR, HOSPITAL ROAD,, JANGPURA EXTENSION,SOUTH, DELHI, DELHI, INDIA, 110014.','New Delhi',ARRAY['011-47037070']::text[],ARRAY['info.pilgrimageaviation@gmail.com']::text[],'08/2025','2030-06-04'),
(94,'Pioneer Flying Academy Pvt. Ltd.','B-126, Yashwant Place,, Chanakyapuri,, New Delhi - 110 021','New Delhi',ARRAY['011 - 24109460']::text[],ARRAY['rajesh@pioneerflyingacademy.com']::text[],'09/2015','2027-10-13'),
(95,'Pinnacle Air Pvt. Ltd.','T-15, 2nd floor, Green Park,, New Delhi - 110 016','New Delhi',ARRAY['011 - 26547500']::text[],ARRAY['ceo@pinnacleair.in']::text[],'25/2008','2028-10-02'),
(96,'Poonawalla Aviation Pvt. Ltd.','212/2, Off. Soli Poonawalla Road,, Hadapsar, Pune - 411 028','Pune',ARRAY['020 - 26346963']::text[],ARRAY['poonawallaops@poonawallaaviation.com']::text[],'03/2006','2029-06-25'),
(97,'Pradhaan Air Express Pvt. Ltd.','A250, Ground Floor,, Road Number 6,, Mahipalpur,, New Delhi – 110 037.','New Delhi',ARRAY['+91-9289717900']::text[],ARRAY['am@pradhaanair.com']::text[],'08/2022','2027-09-21'),
(98,'Property Ventures (India) Pvt. Ltd.','5th Floor, Kiwani Club of New Delhi,, B-35, Qutub Institutional Area, New, Delhi-110016.','New Delhi',ARRAY['011 - 41660273']::text[],ARRAY['sudeep.singh@skylightairways.com']::text[],'04/2022','2027-04-18'),
(99,'Rajas Aerosports and Adventures Private Limited (Air Safari)','Village Bhaun, Neelkanth,, Patti Udaipur Tall-2,, Tehsil-Yamkeshwar,, Dist- Pauri, Gharwal,, Uttarakhand -246277','Pauri',ARRAY['011 - 40528303']::text[],ARRAY['am@rajasaero.com']::text[],'02/2024','2029-01-31'),
(100,'RAJHANS INFRACON (INDIA) PRIVATE LIMITED','Rajhans Empire, Dumas Road,, Near Airport, Besides Le, Meridien, Surat, Gujarat-395007.','Surat',ARRAY['0261 2961101']::text[],ARRAY['priyanshi.nair@rajhans.co.in']::text[],'03/2024','2029-02-08'),
(101,'Raymond Ltd. (Aviation Division)','Sapphire, 1st Floor,, Jakegram, Pokhran Road No.1,, Thane (West) - 400606.','Thane',ARRAY['022 – 61527727-31']::text[],ARRAY['raymond.accmgr@raymond.in']::text[],'05/1996','2029-01-28'),
(102,'Redbird Airways Pvt. Ltd.','PROP. NO. K-59, FIRST, FLOOR. KH. NO. 796/2,, NEAR OBC BANK, VASANT, KUNJ ROAD, MAHIPALPUR,, SOUTH WEST DELHI,, NEW DELHI, INDIA, 110037.','New Delhi',ARRAY['011 - 25672109']::text[],ARRAY['opc@redbirdairways.com']::text[],'01/2020','2030-08-12'),
(103,'Redbird Flight Training Academy Private Limited','C-713/G, First & Second Floor, Block, C, Palam Extension, Sector 7,, Dwarka,, South West Delhi,, New Delhi – 110 077.','New Delhi',ARRAY['011 -49122304']::text[],ARRAY['coo@redbirdaviation.com']::text[],'10/2022','2027-10-06'),
(104,'Reliance Transport & Travels Pvt. Ltd.','Nagin Mahal, 6th Floor,82, Veer, Nariman Road, Above Shiv Sagar,, Churchgate, Mumbai - 400 002.','Mumbai',ARRAY['022 - 33033130']::text[],ARRAY['Ajay.Kapur@reliancegroupindia.com']::text[],'03/2000','2028-09-27'),
(105,'Reliance Commercial Dealers Ltd.','3rd Floor, Maker Chambers-, IV,222,Nariman point, Mumbai - 400, 021.','Mumbai',ARRAY['022 - 26268000']::text[],ARRAY['k.unni@ril.com']::text[],'02/2008','2029-01-14'),
(106,'Rithwik Green Power and Aviation Pvt. Ltd.','H. No. 8-2-293/82/A1308/B, Plot No-1308A-Road No. – 65, Jubilee Hills, Hyderabad,, Telangana – 500033.','Hyderabad',ARRAY['040-49113333']::text[],ARRAY['rithwikgreenpoweraviation@gmail.com']::text[],'12/2022','2027-10-25'),
(107,'RPS Aviation Pvt. Ltd.','Avani Signature, 2nd Floor,, 91 A/1, Park Street,, Kolkata – 700 016','Kolkata',ARRAY['033-40071632']::text[],ARRAY['info@skysuites.in']::text[],'02/2022','2027-04-10'),
(108,'RPSG Resources Pvt Ltd.','Duncan House,, 31 Netaji Subhash Road,, Kolkata- 7001 01.','Kolkata',ARRAY['033-29525069']::text[],ARRAY['ravi.dargan@rpsg.in']::text[],'08/2014','2028-06-25'),
(109,'Saarthi Airways Pvt. Ltd.','37A, Gulmohar Lane, Sirsi Road,, Khatipura, Jaipur - 302 006','Jaipur',ARRAY['011 - 46082824']::text[],ARRAY['info@saarthiairways.com']::text[],'09/2010','2028-12-13'),
(110,'Saffron Strokes Private Limited','200, South Ex Plaza 1,, 389 Masjid Moth,, South Extension Part II,, New Delhi 110049','New Delhi',ARRAY['011-26256363']::text[],ARRAY['accountablemanager@saffronstrokes.com']::text[],'04/2024','2029-02-18'),
(111,'Sai Construction Pvt. Ltd.','605, Sai Chambers, 16,, Mumbai- Pune Road Wakdewadi,, Shivajinagar, Pune-411003,','Pune',ARRAY['+91-20 67680072']::text[],ARRAY['aviation@sbalangroup.com']::text[],'04/2025','2030-02-18'),
(112,'Sapphire Airlines Pvt. Ltd.','Jindal Mansion, 5A Dr. G. Deshmukh, Marg, Mumbai, Maharashtra –, 400026.','Mumbai',ARRAY['022 - 42861000']::text[],ARRAY['am@sapphireair.in']::text[],'03/2022','2027-04-12'),
(113,'Shraddha Energy and Infraprojects Private Limited','Shraddha House, CTS, No.1206A/1, Plot No.887-A,, Shirole Road, Off J.M.Road,, Shivajinagar, Pune - 411004','Pune',ARRAY['020 - 25535711']::text[],ARRAY['aviation@shraddhagroup.org']::text[],'12/2023','2028-12-06'),
(114,'Shivan Aadithya Air Services Pvt. Ltd.','89/2, Padmavathi Puram Avinashi, Road, Gnadhi Nagar, Near SAP, Theatre, Tirupur,, Coimbatore,Tamilnadu-641603.','Coimbatore',ARRAY['0421-3980000']::text[],ARRAY['jees.george@goldeneagle.aero']::text[],'05/2022','2027-07-20'),
(115,'Simm Samm Airways Pvt. Ltd.','"MEHEK "Salaria Bunglow, A.b.Nair, Road, Near Juhu Post Office, Mumbai-, 400 049','Mumbai',ARRAY['022 - 26602729']::text[],ARRAY['ceo@simmsamm.com','ops@simmsamm.com']::text[],'14/2009','2029-04-08'),
(116,'Span Air pvt. Ltd.','303, 3rd Floor, Rasvilas Salcon,, Plot No. D-1, District Centre Saket,, New Delhi-110017.','New Delhi',ARRAY['011 -45541928']::text[],ARRAY['mail@span-air.com']::text[],'06/1995','2028-11-23'),
(117,'Skyblue Aviation Services Pvt. Ltd.','4th Floor, Flat No: 507 and 508,, KTC Illumination,, Plot. 32-34 and 39-41,, Gafoornagar, Madhapur, Shaikpet,, Hyderabad, Telangana,, India-500081.','Hyderabad',ARRAY['+91 9573255283']::text[],ARRAY['am@skyblue.aero']::text[],'13/2024','2029-12-19'),
(118,'Sky One Airways Pvt. Ltd.','E/131 F.F Ganpati Bhawan,, Mohammedpur, Adj. Bhikaji Cama, Place, New Delhi-110 066','New Delhi',ARRAY['011 - 26169793']::text[],ARRAY['cdrram@skyoneairways.in']::text[],'04/2013','2027-12-25'),
(119,'SkyJets International Pvt. Ltd.','D.No.2-56/12/2/B, Plot No.2, Siddhi, Vinayak Nagar,, Beside M.V.V Courtyard, Khanamet,, Madhapur,, Hyderabad, TG-500081.','Hyderabad',ARRAY['040-42036499']::text[],ARRAY['am@aviaman.com']::text[],'05/2015','2029-07-02'),
(120,'Smart Wings Aviation Pvt. Ltd.','165/2, 1st floor, Doraisanipalya,, Krishnaraju Layout, Bannerghatta, road, Bangalore - 560076','Bengaluru',ARRAY['080-41507603']::text[],ARRAY['am@smartwingsaviation.com']::text[],'09/2025','2030-07-23'),
(121,'Sparzana Aviation Pvt. Ltd.','11th Floor, Bascon Futura IT Park,, New No. 10/2, Old No. 56L, Venkat, Narayan Road, T Nagar, Chennai., Tamilnadu-600017.','Chennai',ARRAY['044-43405928']::text[],ARRAY['am@sparzana.com']::text[],'06/2022','2027-09-08'),
(122,'SKB Infracons Pvt. Ltd.','211, Ansal Bhawan,16, K.G.Marg,, New Delhi - 110 001','New Delhi',ARRAY['011 -25671569']::text[],ARRAY['am.skbinfracons@gmail.com']::text[],'05/2007','2029-06-20'),
(123,'Sobha Puravankara Aviation Pvt. Ltd.','E-106, Sunrise Chambers, 22 Ulsoor, Road, Ulsoor, Bangalore,, Karnataka - 560 042','Bengaluru',ARRAY['080 - 25289828']::text[],ARRAY['dhakshanamoorthi.s@spal.co.in']::text[],'03/2012','2028-03-14'),
(124,'Sreeji Aviation Pvt. Ltd.','Khand Bazar, Grain Market,, Jam Nagar, Gujarat-361001.','Jamnagar',ARRAY['0288-2553331']::text[],ARRAY['aviation@shreeji.in']::text[],'02/2023','2028-02-21'),
(125,'Steamhouse India Ltd.','Office No. 324, Second Floor, Four, Point, VIP Road,, Surat- 395017.','Surat',ARRAY['0261-2998109']::text[],ARRAY['sndpmsh@outlook.com']::text[],'18/2025','2030-10-20'),
(126,'Suhan Aviation Pvt. Ltd.','54-B , Sagar Avenue, 4th Floor,, Junction of S.V.Road, Lallubhai Park,, Andheri (West), Mumbai - 400 058.','Mumbai',ARRAY['022 - 66754660']::text[],ARRAY['rsasan@suhanaviation.com']::text[],'01/2016','2028-03-14'),
(127,'Syandan Aviation Pvt. Ltd.','2nd Floor, Plot No. 4, Minarch, Tower, Sector-44,, Sector 45, Gurgaon, Sector -45,, Haryana, India, 122003','Gurugram',ARRAY['8826694906']::text[],ARRAY['am@syandanaviation.com']::text[],'11/2025','2030-09-10'),
(128,'TAI Jets Private Limited','208 D, 4th Floor, 80 Feet Road, HBR, First Stage, Second Block, HBR, Layout,, Bengaluru Karnataka- 560043','Bengaluru',ARRAY['080-48500643']::text[],ARRAY['manoj@titanaviation.aero']::text[],'07/2025','2030-06-01'),
(129,'Taj Air Ltd.','Mandlik House, Mandlik Road,Apollo, Bunder, opp. Colaba Police Station,, Colaba,, Mumbai-400 001.','Mumbai',ARRAY['022 -26157993']::text[],ARRAY['mehernosh.kapadia@tajhotels.com']::text[],'09/1993','2028-11-14'),
(130,'Tara Aviation Services Pvt. Ltd.','Ground floor, No 25, AGT,, Business Park, Avinashi Road,, Civil Aerodrome Post,, Coimbatore 641014 Tamil Nadu','Coimbatore',ARRAY['+91 9810310000']::text[],ARRAY['am@taraaviation.com']::text[],'03/2026','2031-02-11'),
(131,'Target Air Services Pvt. Ltd.','703, Nirmal Tower,, 26 Barakhamba Road,, New Delhi, India 110001.','New Delhi',ARRAY['+91 11 40519284']::text[],ARRAY['info@targetairservices.com']::text[],'14/2023','2028-12-20'),
(132,'Thumby Aviation Pvt. Ltd.','Shree Vihar, T.C. 20/2658,, Ambalamukku, kowdiar P.O.,, Thiruvananthpuram-695 003','Thiruvananthapuram',ARRAY['0417 - 2432635']::text[],ARRAY['captkingnair@yahoo.co.in']::text[],'02/2013','2029-03-24'),
(133,'Trans Bharat Aviation Pvt. Ltd.','Plot No. 69, Patparganj Industrial, area,, New Delhi - 110 092','New Delhi',ARRAY['011 - 25675477']::text[],ARRAY['accm@transbharat.in']::text[],'01/1991','2029-02-27'),
(134,'Transworld Jets Pvt Ltd','593 ,Sector 27, Gurgaon,, Haryana-122001, India.','Gurugram',ARRAY['+91 124 4833044']::text[],ARRAY['aks@transworld.com']::text[],'07/2024','2029-07-11'),
(135,'United Helicharters Pvt. Ltd.','Hanger No. C / 2, Juhu Aerodrome,, Vile Parle (W), Mumbai - 56,, Maharashtra, India.','Mumbai',ARRAY['+91-9867428904']::text[],ARRAY['prakash@uhpl.in']::text[],'04/2026','2031-02-19'),
(136,'Universal Airways Pvt. Ltd.','8/15, 2nd Floor, Mehram Nagar,, Delhi Cant,, New Delhi-110037.','New Delhi',ARRAY['011-25673801']::text[],ARRAY['rj@universalairways.in']::text[],'04/2006','2028-07-31'),
(137,'Vijayanand Travels Private Limited','CTS NO.122/78A, New cotton, Market, Hubballi, Dist: Dharwad,, Karnataka, India, 580029','Hubballi',ARRAY['080 - 25232444']::text[],ARRAY['vtplgmavn@gmail.com']::text[],'09/2023','2028-09-14'),
(138,'Vimaan Airlines Pvt. Ltd.','12, Pusa Road, First Floor,, Karol Bagh, New Delhi-110005.','New Delhi',ARRAY['+91 11 45213331']::text[],ARRAY['accountablemgr@vimaanairlines.com']::text[],'03/2025','2030-02-03'),
(139,'Ventura Airconnect Ltd.','803 & 804, Luxuria Business Hub,, Near VR Mall, Surat-Dumas Road,, Surat-395007.','Surat',ARRAY['0261-2728002']::text[],ARRAY['am@flyairconnect.com']::text[],'08/2011','2028-06-08'),
(140,'VSR Ventures Pvt. Ltd.','7349/B-10, Vasant Kunj, New Delhi -, 110 070','New Delhi',ARRAY['011 - 46001227']::text[],ARRAY['vk@vsraviation.com']::text[],'07/2014','2028-04-20'),
(141,'Wings Aviation Pvt. Ltd.','1-11-301/3, AU Reddy Towers,, Gagan Vihar Colony, Adjacent, Begumpet Airport, Hyderabad, 500016.','Hyderabad',ARRAY['040-277 62304']::text[],ARRAY['qc.wings@gmail.com']::text[],'05/2026','2031-03-23'),
(142,'Zest Aviation Pvt. Ltd.','31, Pariseema, C.G.Road,, Navrangapura,, Ahmedabad-380 006','Ahmedabad',ARRAY['079 – 66660674-0679']::text[],ARRAY['sudeep@zestaviation.com']::text[],'07/2012','2028-06-27'))
INSERT INTO public.fleet_operator (dgca_sno, name, address, city, phones, emails, aop_no, aop_valid_until, on_dgca_list, list_import_id)
SELECT sno, name, address, city, phones, emails, aop_no, aop_valid_until::date, true, 1 FROM src
ON CONFLICT (name_key) DO UPDATE SET dgca_sno = EXCLUDED.dgca_sno, address = EXCLUDED.address, city = coalesce(fleet_operator.city, EXCLUDED.city),
  phones = EXCLUDED.phones, emails = EXCLUDED.emails, aop_no = EXCLUDED.aop_no, aop_valid_until = EXCLUDED.aop_valid_until, on_dgca_list = true, list_import_id = 1, updated_at = now();

WITH src (reg, sno, kind, model, class, seats, seats_note) AS (VALUES
('VT-YUD',1,'FW','Beech Super King Air B200','turboprop','8',NULL),
('VT-OXL',1,'FW','EMB-135 (LEGACY 600)','jet','13',NULL),
('VT-AFO',2,'FW','B737-800 Freighter','jet',NULL,'cargo'),
('VT-AFN',2,'FW','B737-800 Freighter','jet',NULL,'cargo'),
('VT-AFJ',2,'FW','B737-800 Freighter','jet',NULL,'cargo'),
('VT-FIU',3,'FW','Super King Air B300','turboprop','4',NULL),
('VT-EPU',3,'FW','Dornier DO-228-201','turboprop','7',NULL),
('VT-FIS',3,'FW','Super King Air B300','turboprop',NULL,'aerial'),
('VT-CNS',3,'FW','Super King Air B300','turboprop','7','aerial'),
('VT-FAE',4,'FW','SUPER KINGAIR B200','turboprop','7',NULL),
('VT-IKR',4,'RW','AGUSTA A109S','helicopter','6',NULL),
('VT-CVV',4,'FW','CESSNA CITATION 560XL EXCEL','jet','7',NULL),
('VT-BVV',4,'FW','FALCON2000LX','jet','10',NULL),
('VT-DVV',4,'FW','CESSNA CITATION 560XL EXCEL','jet','9',NULL),
('VT-JVV',4,'FW','CESSNA CITATION 560XL EXCEL','jet','9',NULL),
('VT-HVV',4,'FW','FALCON 7X (M 1000)','jet','14',NULL),
('VT-KVV',4,'RW','A109S','helicopter','6',NULL),
('VT-MVV',4,'RW','A109S','helicopter','6',NULL),
('VT-PVV',4,'FW','CITATION 525A CJ2+','jet','7',NULL),
('VT-YVV',4,'FW','Falcon 6X','jet','14',NULL),
('VT-CNJ',5,'RW','ROBINSON R44','helicopter','3',NULL),
('VT-NRJ',5,'RW','AS365N3','helicopter','6',NULL),
('VT-BOS',6,'RW','Robinson R44 RAVEN II','helicopter','3',NULL),
('VT-CLA',7,'FW','CESSNA CITATION 560 XL','jet','8',NULL),
('VT-CLB',7,'FW','CESSNA CITATION II','jet','7',NULL),
('VT-ARF',7,'FW','FALCON 2000','jet','8',NULL),
('VT-CLF',7,'FW','FALCON 2000','jet','10',NULL),
('VT-ARC',7,'FW','FALCON 2000','jet','9',NULL),
('VT-ARO',7,'FW','FALCON 2000','jet','12',NULL),
('VT-ARM',7,'FW','FALCON 2000','jet','8',NULL),
('VT-SIL',8,'RW','EUROCOPTER AS355N','helicopter','5',NULL),
('VT-SIM',8,'RW','AS365N2 DAUPHIN','helicopter','5',NULL),
('VT-AVL',8,'FW','STEMME S6RT','piston','2',NULL),
('VT-AVM',8,'FW','STEMME S6RT','piston','2',NULL),
('VT-ARB',8,'RW','BELL 407','helicopter','6',NULL),
('VT-BKA',8,'RW','BELL 407','helicopter','6',NULL),
('VT-JPH',9,'RW','BELL 407','helicopter','6','aerial'),
('VT-ASC',9,'RW','AS350B3','helicopter','6','aerial'),
('VT-YAN',9,'FW','BEECH SKA B200GT','turboprop','9',NULL),
('VT-ASD',9,'RW','AS350B3','helicopter','6','aerial'),
('VT-TEN',9,'FW','Embraer EMB135BJ (Legacy 650)','jet','10',NULL),
('VT-TOP',9,'RW','AW169','helicopter','6',NULL),
('VT-ACG',10,'FW','PC-12/45','turboprop','6',NULL),
('VT-RJA',11,'FW','BEECH SUPER KING AIR B-200','turboprop','7',NULL),
('VT-KTC',12,'FW','TECNAM P2010TDI','piston','3',NULL),
('VT-XIA',12,'FW','TECNAM P2010TDI','piston','3',NULL),
('VT-XIB',12,'FW','TECNAM P2010TDI','piston','3',NULL),
('VT-IXC',12,'FW','TECNAM P2010TDI','piston','3',NULL),
('VT-FCA',12,'FW','TECNAM P2010TDI','piston','3',NULL),
('VT-BNB',13,'FW','Beechcraft Premier1A-390','jet','6',NULL),
('VT-BBN',13,'FW','Beechcraft Premier1A-390','jet','6',NULL),
('VT-AYV',14,'FW','FALCON 2000LX','jet','10',NULL),
('VT-RRP',15,'RW','Bell407GXP','helicopter','6',NULL),
('VT-IJS',16,'FW','CESSNA R172K','piston','3',NULL),
('VT-GEM',16,'FW','CESSNA172S','piston','3',NULL),
('VT-PBS',17,'RW','Bell427','helicopter','6',NULL),
('VT-DOV',18,'FW','CESSNA CITATION CJ2','jet','7',NULL),
('VT-KOL',19,'FW','Embraer EMB-135 (Legacy 600)','jet','13',NULL),
('VT-GIM',19,'RW','AW109SP','helicopter','7',NULL),
('VT-CVA',20,'FW','CHALLENGER 605 CL-600-2B16','jet','9',NULL),
('VT-CVB',20,'FW','CHALLENGER 605 CL-600-2B16','jet','9',NULL),
('VT-CVC',20,'FW','CL-600-2B16 CL 604 VARIANT (CL605)','jet','9',NULL),
('VT-CVD',20,'FW','CL-600-2B16 CL 604 VARIANT (CL605)','jet','12',NULL),
('VT-CVE',20,'FW','CL-600-2B16 CL 604 VARIANT (CL605)','jet','12',NULL),
('VT-IBA',21,'RW','EC135P2+','helicopter','6',NULL),
('VT-RPO',21,'RW','BELL 407','helicopter','6',NULL),
('VT-RGQ',21,'RW','Airbus H145 D3 (MBB-BK117 D-3)','helicopter','8',NULL),
('VT-RGL',21,'RW','AS350B3','helicopter','6',NULL),
('VT-RGM',21,'RW','AS350B3','helicopter','6',NULL),
('VT-RGR',21,'RW','H160-B','helicopter','6',NULL),
('VT-RGO',21,'RW','H160-B','helicopter','6',NULL),
('VT-RGY',21,'RW','H160-B','helicopter','6',NULL),
('VT-RGZ',21,'RW','H160-B','helicopter','6',NULL),
('VT-KPR',22,'RW','EC130T2','helicopter','6',NULL),
('VT-DVG',23,'RW','AS 350 B3','helicopter','6',NULL),
('VT-RBG',24,'RW','BELL 206 L4','helicopter','6',NULL),
('VT-DAX',24,'RW','ECUREUIL AS-355 F1','helicopter','5',NULL),
('VT-DCB',24,'RW','AS 350 B3','helicopter','6',NULL),
('VT-TSG',24,'FW','Hawker 900XP','jet','9',NULL),
('VT-CSL',24,'RW','Bell 429','helicopter','6',NULL),
('VT-KNH',24,'RW','Sikorsky S-76C','helicopter','6',NULL),
('VT-UDY',24,'RW','AS 350 B3','helicopter','6',NULL),
('VT-AGP',24,'FW','Hawker 850XP','jet','8',NULL),
('VT-DCV',24,'RW','EC-130 B4','helicopter','6',NULL),
('VT-IQB',25,'RW','BELL206 L4','helicopter','6','aerial'),
('VT-ZIN',25,'RW','BELL206 L4','helicopter','6','aerial'),
('VT-HKL',25,'RW','BELL412','helicopter','13',NULL),
('VT-NDA',26,'FW','CITATION 525A CJ2+','jet','7',NULL),
('VT-ZST',26,'FW','CHALLENGER CL 600-2B16-CL 604','jet','9',NULL),
('VT-BIG',27,'B','T210 ULTRAMAGIC (HOT AIR BALLOON)','balloon','9',NULL),
('VT-FAR',27,'B','T210 ULTRAMAGIC (HOT AIR BALLOON)','balloon','9',NULL),
('VT-GOA',27,'B','CAMERON A-210 (HOT AIR BALLOON)','balloon','9',NULL),
('VT-WOW',27,'B','CAMERON A-105 (HOT AIR BALLOON)','balloon','5',NULL),
('VT-FUN',27,'B','CAMERON A-120 (HOT AIR BALLOON)','balloon','4',NULL),
('VT-OMG',27,'B','ULTRAMAGIC N-355 (HOT AIR BALLOON)','balloon','16',NULL),
('VT-FLO',27,'B','ULTRAMAGIC N-425 (HOT AIR BALLOON)','balloon','24',NULL),
('VT-RUN',27,'B','ULTRAMAGIC N-250 (HOT AIR BALLOON)','balloon','10',NULL),
('VT-JHK',27,'B','ULTRAMAGIC T-210 (HOT AIR BALLOON)','balloon','10',NULL),
('VT-NKS',28,'FW','EMB135BJ (LEGACY 650)','jet','13',NULL),
('VT-SKN',28,'FW','Cessna Citation 560XLS+','jet','9',NULL),
('VT-DIA',28,'FW','BD-700- 1A11(GLOBAL 5500)','jet','13',NULL),
('VT-OBR',29,'FW','HAWKER 850XP','jet','9',NULL),
('VT-SMS',30,'FW','King Air 250 (B200GT)','turboprop','7',NULL),
('VT-FLX',30,'FW','Falcon2000LX','jet','8',NULL),
('VT-ECG',31,'FW','Citation 525A CJ2+','jet','7',NULL),
('VT-SKJ',32,'FW','PC-12/47E','turboprop','8',NULL),
('VT-DBJ',33,'RW','AW169','helicopter','6',NULL),
('VT-SSJ',34,'FW','CESSNA 206H','piston','4',NULL),
('VT-GYN',34,'FW','CESSNA T206H','piston',NULL,'aerial'),
('VT-GIC',34,'FW','CESSNA T206H','piston',NULL,'aerial'),
('VT-JHP',35,'FW','HAWKER 850XP','jet','9',NULL),
('VT-RSL',36,'FW','Beech Kingair C90A','turboprop','6',NULL),
('VT-RAS',36,'FW','BEECH SUPER KING AIR B-200','turboprop','9',NULL),
('VT-REM',36,'FW','BEECH SUPER KING AIR B-200','turboprop','9',NULL),
('VT-LKK',36,'FW','BEECH SUPER KING AIR B-200','turboprop','7',NULL),
('VT-SLK',36,'FW','BEECH KING AIR C-90A','turboprop','6',NULL),
('VT-SSR',37,'FW','EMB-135 (LEGACY 600)','jet','13',NULL),
('VT-GPS',37,'FW','EMB-135BJ (LEGACY 650)','jet','13',NULL),
('VT-FAF',38,'FW','HAWKER 800XP','jet','8',NULL),
('VT-BBD',38,'FW','CHALLENGER 650 CL-600-2B16','jet','10',NULL),
('VT-AJM',39,'FW','HAWKER BEECHCRAFT 900XP','jet','9',NULL),
('VT-AMG',39,'FW','EMB-135BJ (LEGACY 650)','jet','13',NULL),
('VT-AZS',40,'RW','BELL 412 EP','helicopter','13',NULL),
('VT-GVA',40,'RW','BELL 412 EP','helicopter','13',NULL),
('VT-GVK',40,'RW','BELL 412 EP','helicopter','13',NULL),
('VT-GVM',40,'RW','BELL 412 EP','helicopter','13',NULL),
('VT-GVT',40,'RW','BELL 412 EP','helicopter','13',NULL),
('VT-GVW',40,'RW','BELL 412 EP','helicopter','13',NULL),
('VT-GVX',40,'RW','BELL 412 EP','helicopter','13',NULL),
('VT-GVY',40,'RW','BELL 412 EP','helicopter','13',NULL),
('VT-GVF',40,'RW','AS 350 B3','helicopter','6','aerial'),
('VT-GVP',40,'RW','AW 139','helicopter','15',NULL),
('VT-GVZ',40,'RW','AW169','helicopter','8',NULL),
('VT-RRA',40,'RW','AS 350 B3e','helicopter','6','aerial'),
('VT-RRB',40,'RW','AS 350 B3e','helicopter','6','aerial'),
('VT-RRC',40,'RW','AW169','helicopter','8',NULL),
('VT-RRD',40,'RW','BELL412 EP','helicopter','13',NULL),
('VT-RRE',40,'RW','AW139','helicopter','15',NULL),
('VT-RRF',40,'RW','BELL412EP','helicopter','13',NULL),
('VT-RRG',40,'RW','AW169','helicopter','8',NULL),
('VT-RRH',40,'RW','AS 350 B3e','helicopter','6','aerial'),
('VT-RRI',40,'RW','BELL412EP','helicopter','13',NULL),
('VT-RRJ',40,'RW','BELL412EP','helicopter','11',NULL),
('VT-RRK',40,'RW','AW169','helicopter','8',NULL),
('VT-RRL',40,'RW','AW169','helicopter','8',NULL),
('VT-RRN',40,'RW','AW169','helicopter','8',NULL),
('VT-RRO',40,'RW','AW169','helicopter','10',NULL),
('VT-GSD',41,'RW','EC-135','helicopter','5',NULL),
('VT-ISG',41,'RW','EC-130 T2','helicopter','6',NULL),
('VT-GSR',41,'RW','EC-135T3H','helicopter','5',NULL),
('VT-RGP',41,'RW','MBB-BK117 D-3','helicopter','7',NULL),
('VT-BRK',42,'FW','FALCON 2000EX','jet','9',NULL),
('VT-RDS',42,'FW','EMB135BJ (LEGACY 650)','jet','13',NULL),
('VT-PCR',43,'FW','G-200','jet','10',NULL),
('VT-VSR',44,'RW','Agusta A109E','helicopter','6',NULL),
('VT-RAJ',44,'RW','Agusta A109E','helicopter','6',NULL),
('VT-GDC',44,'RW','SIKORSKY S-76D','helicopter','6',NULL),
('VT-APL',45,'FW','Bombardier Challenger 605','jet','10',NULL),
('VT-JMG',46,'FW','BEECH CRAFT KING AIR B200GT','turboprop','7',NULL),
('VT-JIT',46,'RW','AGUSTA 109E','helicopter','6',NULL),
('VT-BSG',47,'RW','AS 350 B3 ECUREUIL','helicopter','6','aerial'),
('VT-BKJ',47,'RW','AS 350 B3','helicopter','6',NULL),
('VT-HHB',47,'RW','AS 350 B3','helicopter','5',NULL),
('VT-HHC',47,'RW','AS 350 B3E','helicopter','6',NULL),
('VT-HHD',47,'RW','AS 350 B3E','helicopter','6',NULL),
('VT-RMX',48,'RW','AS350B3E','helicopter','6',NULL),
('VT-HKX',48,'RW','AS350B3E','helicopter','6',NULL),
('VT-HJX',48,'RW','AS350B3E','helicopter','6',NULL),
('VT-HIX',48,'RW','EC130T2','helicopter','7',NULL),
('VT-HOX',48,'RW','EC130T2','helicopter','7',NULL),
('VT-HLD',49,'RW','AW139','helicopter','15',NULL),
('VT-HLH',49,'RW','AW139','helicopter','15',NULL),
('VT-HLI',49,'RW','AS 365 N3','helicopter','11',NULL),
('VT-HLJ',49,'RW','AS 365 N3','helicopter','11',NULL),
('VT-HLP',49,'RW','H145','helicopter','8',NULL),
('VT-HLQ',49,'RW','H145','helicopter','9',NULL),
('VT-HLR',49,'RW','AW139','helicopter','15',NULL),
('VT-HLS',49,'RW','BELL 412EP','helicopter','11',NULL),
('VT-HLT',49,'RW','BELL 412EP','helicopter','11',NULL),
('VT-HLU',49,'RW','AW139','helicopter','15',NULL),
('VT-HLV',49,'RW','BELL 412 EPI','helicopter','13',NULL),
('VT-HLW',49,'RW','H145','helicopter','8',NULL),
('VT-HLX',49,'RW','H145','helicopter','8',NULL),
('VT-HLZ',49,'RW','H145','helicopter','8',NULL),
('VT-HLY',49,'RW','H145','helicopter','8',NULL),
('VT-HNB',49,'RW','AW139','helicopter','15',NULL),
('VT-HAB',50,'RW','AW169','helicopter','7',NULL),
('VT-GKB',51,'FW','Gulfstream G-150','jet','7',NULL),
('VT-HNA',51,'FW','Gulfstream G-150','jet','8',NULL),
('VT-BHH',52,'RW','EC 135P3H','helicopter','6',NULL),
('VT-IIC',53,'FW','CESSNA CARAVAN 208B','turboprop','9',NULL),
('VT-ASU',53,'FW','CESSNA CARAVAN 208B','turboprop','9',NULL),
('VT-HSR',53,'FW','CESSNA 206H','piston',NULL,'aerial'),
('VT-VAD',54,'RW','AS 350 B3 ECUREUIL','helicopter','6',NULL),
('VT-FOR',55,'RW','AGUSTA A109E','helicopter','8',NULL),
('VT-LIB',55,'FW','Hawker 800XP','jet','8',NULL),
('VT-POP',55,'FW','Hawker 800XP','jet','7',NULL),
('VT-SFU',55,'FW','Embraer EMB-135 (Legacy 600)','jet','13',NULL),
('VT-MUM',55,'FW','Hawker 800XP','jet','9',NULL),
('VT-ZEN',55,'RW','AW109SP','helicopter','6',NULL),
('VT-MON',55,'FW','Cessna Citation CJ2 525A','jet','7',NULL),
('VT-JRG',55,'FW','HAWKER900XP','jet','9',NULL),
('VT-BMS',55,'FW','CESSNA T206H','piston',NULL,'aerial'),
('VT-HUH',55,'FW','BD-700-1A10(G6000)','jet','13',NULL),
('VT-JSC',56,'FW','PILATUS PC-12/47E','turboprop','8',NULL),
('VT-JSI',56,'FW','EMBRAER EMB-135LR','jet','37',NULL),
('VT-JSA',56,'RW','AW-139 AGUSTA','helicopter','12',NULL),
('VT-JSF',56,'RW','GRAND AGUSTA 109S','helicopter','6',NULL),
('VT-JSX',56,'FW','BD-100-1A10','jet','9',NULL),
('VT-JSQ',56,'FW','PILATUS PC-12/47E','turboprop','8',NULL),
('VT-MHM',57,'RW','EC135P2+','helicopter','5',NULL),
('VT-RIM',58,'FW','GULFSTREAM GV-SP (G550)','jet','8',NULL),
('VT-RSR',59,'FW','Hawker 750','jet','9',NULL),
('VT-ZJM',60,'RW','ROBINSON-44 RAVEN II','helicopter','3','aerial'),
('VT-OJS',60,'RW','ROBINSON-44 RAVEN II','helicopter','3',NULL),
('VT-HNC',60,'RW','ROBINSON-44 RAVEN II','helicopter','3',NULL),
('VT-JIL',60,'FW','King Air C90A','turboprop','6',NULL),
('VT-EMJ',60,'FW','King Air C90A','turboprop','6',NULL),
('VT-RSN',60,'FW','Super King Air B-200','turboprop','8',NULL),
('VT-DEJ',60,'FW','King Air C90A','turboprop','6',NULL),
('VT-JPK',60,'FW','King Air C90A','turboprop','6',NULL),
('VT-OSR',60,'RW','A109E','helicopter','6',NULL),
('VT-OSN',60,'RW','A109E','helicopter','6',NULL),
('VT-TIS',61,'FW','King Air C90A','turboprop','6',NULL),
('VT-UPA',61,'FW','BEECHCRAFT 300LW','turboprop','9',NULL),
('VT-VBS',61,'FW','King Air C90A','turboprop','6',NULL),
('VT-JJL',62,'RW','AW109SP','helicopter','7',NULL),
('VT-KHA',63,'RW','SIKORSKY S-76C++','helicopter','8',NULL),
('VT-BIP',64,'FW','CITATION 525A','jet','7',NULL),
('VT-AST',64,'FW','G-150','jet','8',NULL),
('VT-PSB',65,'FW','Citation 525A','jet','8',NULL),
('VT-NJP',66,'RW','BELL-407GX','helicopter','6',NULL),
('VT-PNJ',66,'RW','BELL-407GX','helicopter','6',NULL),
('VT-AML',67,'FW','EMB-135BJ LEGACY 650','jet','13',NULL),
('VT-AGL',67,'FW','Bombardier BD-700-1A10','jet','13',NULL),
('VT-AHM',67,'FW','EMB-135BJ','jet','13',NULL),
('VT-ARL',67,'FW','EMB-135BJ','jet','13',NULL),
('VT-AQL',67,'FW','PC-24','jet','6',NULL),
('VT-KGA',67,'FW','PC-24','jet','6',NULL),
('VT-PGA',67,'FW','PC-24','jet','6',NULL),
('VT-AFL',67,'FW','PC-24','jet','6',NULL),
('VT-APV',67,'FW','PC-24','jet','6',NULL),
('VT-GKA',67,'RW','AW169','helicopter','7',NULL),
('VT-HKB',68,'RW','BELL429','helicopter','5',NULL),
('VT-AVS',68,'FW','EMBRAER EMB-500 (Phenom100)','jet','4',NULL),
('VT-CLN',69,'RW','AGUSTA A119 KOALA','helicopter','7',NULL),
('VT-VSB',69,'RW','AS350B3E','helicopter','6',NULL),
('VT-VSK',69,'RW','AS350B3E','helicopter','6',NULL),
('VT-JMW',69,'RW','AS350B3E','helicopter','6',NULL),
('VT-JMV',69,'RW','AS350B3E','helicopter','6',NULL),
('VT-KZN',70,'FW','GULFSTREAM G150','jet','8',NULL),
('VT-KGV',71,'FW','HAWKER 900XP','jet','7',NULL),
('VT-NPL',72,'FW','BEECHCRAFT PREMIER 1A-390','jet','6',NULL),
('VT-KCM',73,'FW','Superking Air B200','turboprop','7','aerial'),
('VT-AUS',73,'RW','Agusta A109E','helicopter','5',NULL),
('VT-JPA',74,'RW','A109E','helicopter','6',NULL),
('VT-OSC',74,'RW','A109E','helicopter','7',NULL),
('VT-ANF',75,'FW','Beechcraft Premier 1A','jet','6',NULL),
('VT-PEC',76,'RW','EC 135 P2+','helicopter','5',NULL),
('VT-LTC',77,'FW','HAWKER HS 125 900XP','jet','9',NULL),
('VT-MAM',78,'FW','Learjet 60XR','jet','8',NULL),
('VT-MAL',79,'RW','ROBINSON R66','helicopter','4',NULL),
('VT-SDD',79,'RW','ROBINSON R44','helicopter','3',NULL),
('VT-NDN',79,'RW','ROBINSON R66','helicopter','4',NULL),
('VT-MAY',80,'FW','Bombardier BD-100-1A10','jet','9',NULL),
('VT-RLB',81,'RW','BELL 206 L3','helicopter','6',NULL),
('VT-JVS',81,'RW','BELL 206 L4','helicopter','5',NULL),
('VT-MAN',82,'RW','ROBINSON R66','helicopter','4',NULL),
('VT-MNK',83,'RW','EC-130T2','helicopter','6',NULL),
('VT-CSA',84,'RW','A109S','helicopter','5',NULL),
('VT-HGL',85,'FW','FALCON 2000','jet','10',NULL),
('VT-SNB',86,'FW','P-180 AVANTI II','turboprop','8',NULL),
('VT-PVK',87,'FW','EMBRAER 135BJ','piston','13',NULL),
('VT-PRM',87,'FW','EMBRAER 190-100ECJ (Lineage 1000)','jet','19',NULL),
('VT-AHB',88,'FW','CESSNA CARAVAN 208B','turboprop','8',NULL),
('VT-CSP',88,'FW','CESSNA CITATION 560XL','jet','8',NULL),
('VT-VRL',89,'FW','BEECHCRAFT PREMIER 1A','jet','6',NULL),
('VT-KTK',90,'RW','BELL 429','helicopter','6',NULL),
('VT-OSH',91,'RW','AGUSTA A109SP','helicopter','7',NULL),
('VT-ELE',92,'RW','DAUPHIN 2','helicopter','13',NULL),
('VT-ELI',92,'RW','DAUPHIN 2','helicopter','13',NULL),
('VT-ELL',92,'RW','DAUPHIN 2','helicopter','13',NULL),
('VT-ELN',92,'RW','DAUPHIN 2','helicopter','13',NULL),
('VT-ELT',92,'RW','DAUPHIN 2','helicopter','13',NULL),
('VT-ENW',92,'RW','DAUPHIN 2','helicopter','11',NULL),
('VT-ENZ',92,'RW','DAUPHIN 2','helicopter','8',NULL),
('VT-PHA',92,'RW','BELL 206 L4','helicopter','7',NULL),
('VT-PHE',92,'RW','BELL 206 L4','helicopter','7',NULL),
('VT-PHI',92,'RW','BELL 407','helicopter','7',NULL),
('VT-PHN',92,'RW','BELL 407','helicopter','7',NULL),
('VT-PHQ',92,'RW','BELL 407','helicopter','7',NULL),
('VT-PHJ',92,'RW','DAUPHIN AS 365 N3','helicopter','13',NULL),
('VT-PHL',92,'RW','DAUPHIN AS 365 N3','helicopter','13',NULL),
('VT-PHM',92,'RW','DAUPHIN AS 365 N3','helicopter','13',NULL),
('VT-PHR',92,'RW','DAUPHIN AS 365 N3','helicopter','11',NULL),
('VT-PHS',92,'RW','DAUPHIN AS 365 N3','helicopter','11',NULL),
('VT-PHW',92,'RW','DAUPHIN AS 365 N3','helicopter','12',NULL),
('VT-PHX',92,'RW','DAUPHIN AS 365 N3','helicopter','12',NULL),
('VT-PHY',92,'RW','DAUPHIN AS 365 N3','helicopter','12',NULL),
('VT-PHZ',92,'RW','DAUPHIN AS 365 N3','helicopter','12',NULL),
('VT-PWC',92,'RW','DAUPHIN AS 365 N3','helicopter','12',NULL),
('VT-PWB',92,'RW','DAUPHIN AS 365 N3','helicopter','12',NULL),
('VT-PWD',92,'RW','DAUPHIN AS 365 N3','helicopter','12',NULL),
('VT-PWE',92,'RW','DAUPHIN AS 365 N3','helicopter','12',NULL),
('VT-PHV',92,'RW','ECUREUIL AS 350 B3','helicopter','5',NULL),
('VT-PHU',92,'RW','ECUREUIL AS 350 B3','helicopter','5',NULL),
('VT-PHG',92,'RW','MI-172','helicopter','26',NULL),
('VT-PWM',92,'RW','SIKORSKY S-76D','helicopter','12',NULL),
('VT-PWJ',92,'RW','SIKORSKY S-76D','helicopter','12',NULL),
('VT-PWK',92,'RW','SIKORSKY S-76D','helicopter','12',NULL),
('VT-ELD',92,'RW','SA 365N','helicopter','11',NULL),
('VT-ELG',92,'RW','SA 365N','helicopter','11',NULL),
('VT-ELS',92,'RW','SA 365N','helicopter','11',NULL),
('VT-HAU',92,'RW','ALH (DHRUV)','helicopter','9',NULL),
('VT-PWL',92,'RW','SIKORSKY S-76D','helicopter','12',NULL),
('VT-NSS',93,'RW','AS350B3E','helicopter','6',NULL),
('VT-PFA',94,'FW','CESSNA 172S','piston','3','aerial'),
('VT-AGH',94,'FW','CESSNA 172S','piston','3','aerial'),
('VT-PSA',95,'RW','BELL-407','helicopter','6',NULL),
('VT-TAA',95,'FW','P68 Obeserver-2','piston','4',NULL),
('VT-NKF',95,'FW','King Air C90B','turboprop','6',NULL),
('VT-MEL',95,'FW','Beechcraft Premier 1A-390','jet','6',NULL),
('VT-KJS',95,'FW','King Air C90GTI','turboprop','6',NULL),
('VT-VEL',95,'FW','G-200','jet','9',NULL),
('VT-KBS',95,'RW','AS350B2','helicopter','3',NULL),
('VT-NAP',96,'RW','H145','helicopter','7',NULL),
('VT-CDP',96,'FW','Bombardier Global 6000','jet','13',NULL),
('VT-NAD',96,'FW','Bombardier Global 6500','jet','13',NULL),
('VT-CDC',96,'FW','Bombardier Global 6500','jet','13',NULL),
('VT-CND',96,'RW','H160-B','helicopter','8',NULL),
('VT-CCA',96,'FW','Bombardier Global 6500','jet','13',NULL),
('VT-PNS',97,'FW','A320-232','jet',NULL,'cargo'),
('VT-WCL',98,'RW','AW169','helicopter','7',NULL),
('VT-RKP',98,'FW','FALCON 2000EX','jet','10',NULL),
('VT-RKV',98,'RW','EC-130T2','helicopter','6',NULL),
('VT-RKS',98,'FW','BEECH SUPER KING AIR 250 B- 200GT','turboprop','7',NULL),
('VT-RJL',99,'FW','Cessna Citation 560XL','jet','9',NULL),
('VT-RJF',99,'RW','AS350B3','helicopter','5',NULL),
('VT-RJG',99,'RW','AS350B3','helicopter','5',NULL),
('VT-RJH',99,'RW','AS350B3','helicopter','5',NULL),
('VT-RAG',99,'B','ULTRAMAGIC M-105','balloon','4',NULL),
('VT-RBO',99,'B','ULTRAMAGIC N-210','balloon','10',NULL),
('VT-RJM',99,'RW','AS350B3','helicopter','5',NULL),
('VT-DJB',100,'FW','Beech SKA B200GT','turboprop','7',NULL),
('VT-GHS',101,'RW','AGUSTA A109S','helicopter','6',NULL),
('VT-RAM',102,'FW','KINGAIR C90B','turboprop','6',NULL),
('VT-EHB',102,'FW','SKA B200','turboprop','8',NULL),
('VT-EJZ',102,'FW','King Air C90A','turboprop','6',NULL),
('VT-IPA',102,'FW','Cessna Citation III (650)','jet','8',NULL),
('VT-BSL',102,'FW','CESSNA CITATION 560XL','jet','8',NULL),
('VT-EQN',102,'FW','King Air C90A','turboprop','5',NULL),
('VT-RBB',103,'FW','TECNAM P2006T','piston','3',NULL),
('VT-OMM',104,'FW','EMB - 135BJ','piston','13',NULL),
('VT-AAT',104,'FW','FALCON2000','jet','10',NULL),
('VT-IAH',105,'FW','A319-115 CJ','jet','19',NULL),
('VT-AKU',105,'FW','FALCON 900EX','jet','14',NULL),
('VT-NMA',105,'RW','SIKORSKY S-76 C++','helicopter','5',NULL),
('VT-NIT',105,'RW','SIKORSKY S-76 C++','helicopter','8',NULL),
('VT-DHA',105,'FW','GLOBAL EXPRESS BD-700','jet','16',NULL),
('VT-HMA',105,'FW','GLOBAL EXPRESS BD-700','jet','14',NULL),
('VT-AHI',105,'FW','GLOBAL 6000 BD-700- 1A10','jet','14',NULL),
('VT-JIO',105,'RW','AS 365 N3','helicopter','5',NULL),
('VT-JMN',105,'FW','EMBRAER 135ER','piston','37',NULL),
('VT-ASR',105,'FW','Global 7500 BD700-2A-12','jet','14',NULL),
('VT-PRI',105,'FW','Global 7500 BD700-2A-12','jet','15',NULL),
('VT-AKV',105,'FW','B737-9','jet','19',NULL),
('VT-JMR',105,'FW','EMBRAER ERJ 170-200 LR','jet','60',NULL),
('VT-PVS',105,'RW','H160-B','helicopter','6',NULL),
('VT-AKI',105,'RW','H160-B','helicopter','6',NULL),
('VT-VIN',106,'FW','King Air B200 GT','turboprop','8',NULL),
('VT-VIK',106,'FW','EMB-135 (LEGACY 600)','jet','13',NULL),
('VT-SRE',106,'FW','CITATION 525A CJ2+','jet','7',NULL),
('VT-TVM',106,'FW','CITATION 525A CJ2+','jet','7',NULL),
('VT-TBT',107,'FW','FALCON 2000','jet','8',NULL),
('VT-SHG',108,'FW','Bombardier Global 5000','jet','13',NULL),
('VT-MIR',108,'FW','BD-700-2A12(G7500)','jet','16',NULL),
('VT-RSG',109,'FW','FALCON 2000EX','jet','9',NULL),
('VT-ELX',109,'FW','Twin Otter DHC-6-300','turboprop','4','aerial'),
('VT-LJH',109,'RW','AGUSTA A109S','helicopter','6',NULL),
('VT-PMO',110,'FW','BEECHCRAFT PREMIER 1A-390','jet','6',NULL),
('VT-SRK',110,'FW','BEECHCRAFT PREMIER 1A-390','jet','6',NULL),
('VT-VAP',111,'FW','Hawker800XP','jet','8',NULL),
('VT-JSD',112,'RW','Leonardo AW169','helicopter','6',NULL),
('VT-JST',112,'FW','BD-100-1A10 (Challenger3500)','jet','10',NULL),
('VT-JSJ',112,'FW','BD-700-2A12 (G7500)','jet','15',NULL),
('VT-SBJ',113,'RW','AS350B3','helicopter','5',NULL),
('VT-BST',114,'RW','A109S','helicopter','6',NULL),
('VT-RKR',114,'RW','A109S','helicopter','7',NULL),
('VT-BGM',114,'RW','A109S','helicopter','7',NULL),
('VT-RRR',114,'FW','BEECHCRAFT PREMIER 1A-390','jet','6',NULL),
('VT-BOB',114,'RW','H160-B','helicopter','6',NULL),
('VT-SSF',115,'FW','HAWKER BEECHCRAFT (PREMIER 1A)','jet','6',NULL),
('VT-SSO',115,'RW','SIKORSKY S-76C++','helicopter','6',NULL),
('VT-ASO',115,'RW','SIKORSKY S-76C++','helicopter','12',NULL),
('VT-SMR',116,'FW','B 200 GT','turboprop','9',NULL),
('VT-JSH',116,'RW','BELL - 429','helicopter','6',NULL),
('VT-PRY',116,'FW','HAWKER 900XP','jet','9',NULL),
('VT-SMK',116,'RW','BELL - 429','helicopter','5',NULL),
('VT-KSE',117,'FW','Falcon900EX','jet','14',NULL),
('VT-JJA',118,'RW','MI-172','helicopter','26',NULL),
('VT-SKB',118,'RW','MI-172','helicopter','26',NULL),
('VT-MAE',118,'RW','MI-172','helicopter','26',NULL),
('VT-SKH',118,'RW','MI-171A2','helicopter','19',NULL),
('VT-SKE',118,'RW','MI-172','helicopter','26',NULL),
('VT-AUV',119,'FW','BOMBARDIER CL-600-2B16 (604 VARIANT)','jet','9',NULL),
('VT-NAB',119,'FW','CESSNA CITATION CJ1+525','jet','5',NULL),
('VT-RPB',120,'RW','EC130T2','helicopter','6',NULL),
('VT-RFX',121,'FW','Hawker900XP','jet','8',NULL),
('VT-NIS',121,'FW','Hawker 800XP','jet','9',NULL),
('VT-HYA',122,'FW','KING AIR C 90A','turboprop','6',NULL),
('VT-SNP',123,'FW','GULFSTREAM G-200','jet','9',NULL),
('VT-MPT',124,'FW','Beech Superking Air B200','turboprop','7',NULL),
('VT-LMW',124,'FW','Beech Superking Air B200','turboprop','7',NULL),
('VT-SHL',125,'FW','PA-46-350P','piston','4',NULL),
('VT-DBH',126,'RW','S-76C++','helicopter','6',NULL),
('VT-HGX',127,'RW','A109S','helicopter','7',NULL),
('VT-HAX',127,'RW','A109E','helicopter','7',NULL),
('VT-SES',127,'RW','EC-130T2','helicopter','7',NULL),
('VT-KJR',128,'FW','EMB-135BJ (LEGACY 650)','jet','13',NULL),
('VT-KJK',128,'FW','EMB-500 (PHENOM 100E)','jet','7',NULL),
('VT-TDT',129,'FW','FALCON 2000 LX','jet','9',NULL),
('VT-TAT',130,'FW','FALCON 2000','jet','8',NULL),
('VT-TKG',130,'FW','PC-12/47E','turboprop','8',NULL),
('VT-JPV',131,'FW','BEECH SUPER KING AIR B-200GT','turboprop','7',NULL),
('VT-HBX',131,'FW','HAWKER 400A XP','jet','8',NULL),
('VT-ACD',131,'FW','BEECH SUPER KING AIR B-300 (350)','turboprop','9',NULL),
('VT-ASL',132,'RW','BELL 412 EP','helicopter','13',NULL),
('VT-KNG',132,'RW','BELL 412 EP','helicopter','13',NULL),
('VT-KSA',132,'RW','BELL 407','helicopter','6','aerial'),
('VT-GRA',132,'RW','AS350B3E','helicopter','6','aerial'),
('VT-GRB',132,'RW','BELL 407GXP','helicopter','6',NULL),
('VT-GRC',132,'RW','AS350B3','helicopter','6',NULL),
('VT-NAV',132,'RW','BELL412EP','helicopter','7',NULL),
('VT-GRD',132,'RW','BELL412EP','helicopter','13',NULL),
('VT-NAL',132,'RW','BELL407GX','helicopter','6',NULL),
('VT-SDS',132,'RW','EC130-T2','helicopter','7',NULL),
('VT-TBC',133,'RW','BELL 407','helicopter','6','aerial'),
('VT-TBF',133,'RW','BELL 407','helicopter','6',NULL),
('VT-JIB',133,'RW','BELL 407','helicopter','6',NULL),
('VT-HCX',133,'RW','AS350B3','helicopter','6',NULL),
('VT-KVR',134,'FW','Hawker-4000','jet','9',NULL),
('VT-TWJ',134,'FW','FALCON 2000 EX EASY','jet','9',NULL),
('VT-UHE',135,'RW','AS350B3','helicopter','6',NULL),
('VT-HEX',135,'RW','EC-130T2','helicopter','7',NULL),
('VT-TWO',136,'RW','AW139','helicopter','8',NULL),
('VT-PLV',137,'FW','G-150','jet','9',NULL),
('VT-PLC',137,'FW','FALCON 2000EX','jet','10',NULL),
('VT-UYK',138,'FW','Hawker 800XP','jet','8',NULL),
('VT-VAK',139,'FW','CESSNA CARAVAN 208B','turboprop','9',NULL),
('VT-VAM',139,'FW','CESSNA CARAVAN 208B','turboprop','9',NULL),
('VT-DEV',139,'FW','CESSNA CARAVAN 208B','turboprop','9',NULL),
('VT-IOO',139,'FW','PC-12/45','turboprop','8',NULL),
('VT-BAF',140,'FW','BEECHCRAFT KING AIR B200','turboprop','8',NULL),
('VT-MEG',140,'FW','PILATUS PC-12','turboprop','8',NULL),
('VT-CRA',140,'FW','LEARJET-45','jet','9',NULL),
('VT-TRI',140,'FW','LEARJET-45 XR','jet','9',NULL),
('VT-VRS',140,'FW','LEARJET-40XR','jet','7',NULL),
('VT-CMR',140,'FW','EMB 135BJ (Legacy600)','jet','13',NULL),
('VT-VRV',140,'FW','LEARJET-45 XR','jet','9',NULL),
('VT-VRA',140,'FW','LEARJET-40 XR','jet','7',NULL),
('VT-VRR',140,'FW','LEARJET-45XR','jet','9',NULL),
('VT-VSS',140,'FW','EMB 135 (Legacy600)','jet','13',NULL),
('VT-RSM',140,'FW','BEECHCRAFT KING AIR B200','turboprop','8',NULL),
('VT-NSG',140,'FW','EMB 135 (Legacy600)','jet','13',NULL),
('VT-VSG',140,'FW','EMB 135 (Legacy600)','jet','13',NULL),
('VT-VSV',140,'FW','EMB 135 BJ (Legacy650)','jet','14',NULL),
('VT-TLC',141,'FW','P68C','piston','5',NULL),
('VT-TUS',142,'FW','GLOBAL EXPRESS XRS','jet','13',NULL),
('VT-ZTT',142,'FW','CHALLENGER 650 CL-600-2B16','jet','10',NULL),
('VT-ZTP',142,'FW','BD-700-1A11 (GLOBAL 5500)','jet','13',NULL),
('VT-TAZ',142,'FW','Cessna Citation 560XL','jet','8',NULL))
INSERT INTO public.fleet_aircraft (reg, operator_id, kind, model, class, seats, seats_note, on_dgca_list, list_import_id)
SELECT s.reg, o.id, s.kind, s.model, s.class, s.seats::int, s.seats_note, true, 1 FROM src s JOIN public.fleet_operator o ON o.dgca_sno = s.sno AND o.list_import_id = 1
ON CONFLICT (reg) DO UPDATE SET operator_id = EXCLUDED.operator_id, kind = EXCLUDED.kind, model = EXCLUDED.model, class = EXCLUDED.class,
  seats = EXCLUDED.seats, seats_note = EXCLUDED.seats_note, on_dgca_list = true, list_import_id = 1, updated_at = now();

INSERT INTO public.fleet_place (ident, code, iata, name, city, kind, lat, lon, runway_ft, major, approx, source, state) VALUES
('HU-0072','HU-0072',NULL,'Helipad','Kedareshwar','heliport',29.94675,79.90317,NULL,false,false,'ourairports','IN-UT'),
('IN-0001','IN-0001',NULL,'Siachen Base Camp Heliport','Nubra','heliport',35.19427,77.21305,NULL,false,false,'ourairports','IN-LA'),
('IN-0002','IN-0002',NULL,'Tawang Air Force Station','Tawang','heliport',27.58873,91.87744,NULL,false,false,'ourairports','IN-AR'),
('IN-0003','IN-0003',NULL,'Daulat Beg Oldi Advanced Landing Ground','Nubra','airstrip',35.39647,77.92897,NULL,false,false,'ourairports','IN-LA'),
('IN-0004','IN-0004',NULL,'Leh Heliport','Leh','heliport',34.12929,77.53721,NULL,false,false,'ourairports','IN-LA'),
('IN-0007','IN-0007',NULL,'Minicoy Heliport','Minicoy','heliport',8.27363,73.02230,NULL,false,false,'ourairports','IN-LD'),
('IN-0008','IN-0008',NULL,'Kavaratti Helipad',NULL,'heliport',10.54167,72.61604,NULL,false,false,'ourairports','IN-LD'),
('IN-0009','IN-0009',NULL,'Gangtok Helipad','Gangtok','heliport',27.35574,88.61416,NULL,false,false,'ourairports','IN-SK'),
('IN-0010','IN-0010',NULL,'Walong Advanced Landing Ground',NULL,'airstrip',28.12967,97.01966,NULL,false,false,'ourairports','IN-AR'),
('IN-0011','VOJK',NULL,'Jakkur Aerodrome','Bengaluru','airstrip',13.07674,77.59764,NULL,false,false,'ourairports','IN-KA'),
('IN-0012','VEPY','PYG','Pakyong Airport','Pakyong','airstrip',27.23130,88.58720,NULL,false,false,'ourairports','IN-SK'),
('IN-0013','IN-0013',NULL,'Nadirgul Airport','Hyderabad','airstrip',17.30614,78.56100,3000,false,false,'ourairports','IN-TG'),
('IN-0015','IN-0015',NULL,'Baljek Airport',NULL,'airstrip',25.66149,90.34504,NULL,false,false,'ourairports','IN-ML'),
('IN-0019','IN-0019',NULL,'Dinjan Air Force Station','Muluk Gaon','heliport',27.54460,95.23801,NULL,false,false,'ourairports','IN-AS'),
('IN-0021','IN-0021',NULL,'Shikra Naval Helibase','Mumbai','heliport',18.91335,72.82921,NULL,false,false,'ourairports','IN-MM'),
('IN-0022','IN-0022',NULL,'Kunjali Helipad','Mimbai','heliport',18.89527,72.80849,NULL,false,false,'ourairports','IN-MM'),
('IN-0023','IN-0023',NULL,'Amreli Airport','Amreli','airstrip',21.62142,71.22631,4600,false,false,'ourairports','IN-GJ'),
('IN-0024','IN-0024',NULL,'Baramati Airport','Pune','airstrip',18.22694,74.59083,5500,false,false,'ourairports','IN-MM'),
('IN-0025','VEAY','AYJ','Maharshi Valmiki International Airport','Faizabad','airport',26.74774,82.16366,7381,true,false,'ourairports','IN-UP'),
('IN-0026','IN-0026',NULL,'Korba Airport','Rumgara','airstrip',22.41417,82.71944,3900,false,false,'ourairports','IN-CT'),
('IN-0027','IN-0027',NULL,'Thuampui Helipad','Aizawl','heliport',23.74564,92.73683,NULL,false,false,'ourairports','IN-MZ'),
('IN-0028','IN-0028',NULL,'Pukpui Helipad',NULL,'heliport',22.94227,92.76885,NULL,false,false,'ourairports','IN-MZ'),
('IN-0029','IN-0029',NULL,'Sethlun Heliport','Lunglei','heliport',22.86838,92.76330,NULL,false,false,'ourairports','IN-MZ'),
('IN-0030','IN-0030',NULL,'Serchhip Helipad','Serchhip','heliport',23.32875,92.85607,NULL,false,false,'ourairports','IN-MZ'),
('IN-0031','IN-0031',NULL,'Vairengte Helipad',NULL,'heliport',24.47892,92.75393,NULL,false,false,'ourairports','IN-MZ'),
('IN-0032','IN-0032',NULL,'Saiha Helipad','Saiha','heliport',22.48858,92.98695,NULL,false,false,'ourairports','IN-MZ'),
('IN-0033','VAAV',NULL,'Aamby Valley Airport','Aamby Valley City','airstrip',18.60962,73.37758,3937,false,false,'ourairports','IN-MM'),
('IN-0034','IN-0034',NULL,'Vijay Nagar Airport','Vijay Nagar','airstrip',19.88410,73.84057,NULL,false,false,'ourairports','IN-MM'),
('IN-0035','IN-0035',NULL,'Sevoke Road Indian Army Heliport','Salugara','heliport',26.77440,88.45232,2786,false,false,'ourairports','IN-WB'),
('IN-0036','IN-0036',NULL,'Pelling Helipad','Pelling City','heliport',27.30050,88.23085,NULL,false,false,'ourairports','IN-SK'),
('IN-0037','IN-0037',NULL,'Namchi Helipad','Nayabazar','heliport',27.15673,88.32207,NULL,false,false,'ourairports','IN-SK'),
('IN-0038','IN-0038',NULL,'Upper Tadong Indian Army Helipad','Upper Tadong','heliport',27.30672,88.59965,NULL,false,false,'ourairports','IN-SK'),
('IN-0039','IN-0039',NULL,'Lebong Helipad','Lebong','heliport',27.05908,88.27773,NULL,false,false,'ourairports','IN-WB'),
('IN-0040','IN-0040',NULL,'Pedong Helipad','Pedong','heliport',27.15593,88.61065,NULL,false,false,'ourairports','IN-SK'),
('IN-0041','IN-0041',NULL,'HQ Eastern Air Command Helipad','Myliem','heliport',25.53818,91.82655,1466,false,false,'ourairports','IN-ML'),
('IN-0042','IN-0042',NULL,'Shillong Indian Army Helipad','Shillong','heliport',25.54425,91.88172,NULL,false,false,'ourairports','IN-ML'),
('IN-0043','IN-0043',NULL,'STC BSF Indian Army Helipad','Gangpimual','heliport',24.32670,93.67547,NULL,false,false,'ourairports','IN-MN'),
('IN-0044','IN-0044',NULL,'PAP Complex Heliport','Jalandhar','heliport',31.29208,75.60720,1968,false,false,'ourairports','IN-PB'),
('IN-0045','IN-0045',NULL,'Catholic Medical Centre Helipad','Kangla','heliport',24.80620,93.94275,NULL,false,false,'ourairports','IN-MN'),
('IN-0046','IN-0046',NULL,'Butcher Island Helipad','Mumbai','heliport',18.96230,72.90308,NULL,false,false,'ourairports','IN-MM'),
('IN-0047','IN-0047',NULL,'Mahalaxmi Race Course Helipad','Mumbai','heliport',18.98203,72.82157,NULL,false,false,'ourairports','IN-MM'),
('IN-0048','IN-0048',NULL,'Rajbhavan Helipad','Mumbai','heliport',18.94265,72.79402,NULL,false,false,'ourairports','IN-MM'),
('IN-0049','IN-0049',NULL,'Kohima Helipad','Kohima','heliport',25.66307,94.11393,NULL,false,false,'ourairports','IN-NL'),
('IN-0050','IN-0050',NULL,'Phalodi Airfield','Phalodi','heliport',27.11283,72.38900,3958,false,false,'ourairports','IN-RJ'),
('IN-0051','IN-0051',NULL,'Aviation Research Centre RAW Headquarters Helipad','Chakrata','heliport',30.70604,77.86152,NULL,false,false,'ourairports','IN-UP'),
('IN-0052','IN-0052',NULL,'Mathura Heliport','Mathura','heliport',27.46423,77.68242,NULL,false,false,'ourairports','IN-UP'),
('IN-0053','VODX',NULL,'INS Kohassa','Diglipur','airstrip',13.23632,93.04973,3300,false,false,'ourairports','IN-AN'),
('IN-0060','IN-0060',NULL,'Khargon Govt. Airstrip',NULL,'airstrip',21.81003,75.55444,NULL,false,false,'ourairports','IN-MP'),
('IN-0061','VAKD',NULL,'Khandwa Airport','Khandwa','airstrip',21.85712,76.33696,NULL,false,false,'ourairports','IN-MP'),
('IN-0062','IN-0062',NULL,'Shirpur Airport','Shirpur','airstrip',21.32400,74.95673,NULL,false,false,'ourairports','IN-MM'),
('IN-0064','IN-0064',NULL,'Umaria Air Field','Umaria','airstrip',23.53251,80.80822,4920,false,false,'ourairports','IN-MP'),
('IN-0065','VAAM','AVR','Amravati  Airport','Amravati','airport',20.81461,77.71776,6070,true,false,'ourairports','IN-MM'),
('IN-0066','IN-0066',NULL,'Madhubani Airport','Madhubani','airstrip',26.32917,86.06000,NULL,false,false,'ourairports','IN-BR'),
('IN-0067','IN-0067',NULL,'Ulao Aerodrome','Begusarai','airstrip',25.42788,86.08819,NULL,false,false,'ourairports','IN-BR'),
('IN-0068','IN-0068',NULL,'Birwa Airstrip','Baihar','airstrip',22.09264,80.59553,NULL,false,false,'ourairports','IN-MP'),
('IN-0069','VESL',NULL,'Sultanpur Airport','Sultanpur','airstrip',26.24750,82.04250,NULL,false,false,'ourairports','IN-UP'),
('IN-0071','IN-0071',NULL,'Gadag Government Estate Heliport','Gadag','heliport',15.41995,75.61136,5783,false,false,'ourairports','IN-KA'),
('IN-0072','IN-0072',NULL,'Raigarh Airport (JSPL)',NULL,'airstrip',21.93528,83.35021,6626,false,false,'ourairports','IN-CT'),
('IN-0073','IN-0073',NULL,'Savitri Jindal Airport','Angul','airstrip',20.91005,85.03667,4133,false,false,'ourairports','IN-OR'),
('IN-0074','VEBL',NULL,'Barbil Tonto Airstrip','Bhusugaon','airstrip',22.04583,85.37347,3255,false,false,'ourairports','IN-OR'),
('IN-0075','IN-0075',NULL,'Itanagar (Naharlagun) Heliport','Itanagar','heliport',27.11168,93.69611,NULL,false,false,'ourairports','IN-AR'),
('IN-0076','IN-0076',NULL,'[Duplicate] Itanagar (Naharlagun) Heliport','Itanagar','heliport',27.11168,93.69611,NULL,false,false,'ourairports','IN-AR'),
('IN-0077','IN-0077',NULL,'Bhagalpur Airport','Bhagalpur','airstrip',25.24954,87.01198,3500,false,false,'ourairports','IN-BR'),
('IN-0081','IN-0081',NULL,'Annadale Helipad','Shimla','heliport',31.11141,77.15702,NULL,false,false,'ourairports','IN-HP'),
('IN-0082','IN-0082',NULL,'Ajog Heliport','Ajog','heliport',32.92193,76.45775,NULL,false,false,'ourairports','IN-HP'),
('IN-0083','IN-0083',NULL,'Bilaspur Helipad','Bilaspur','heliport',31.34514,76.75675,NULL,false,false,'ourairports','IN-HP'),
('IN-0085','VAJO',NULL,'Fury Airport','Karwar, Jodhpur','airstrip',26.43407,73.10147,4577,false,false,'ourairports','IN-RJ'),
('IN-0086','IN-0086',NULL,'CHINDWARA AIRFIELD',NULL,'airstrip',22.00000,78.93000,NULL,false,false,'ourairports','IN-MP'),
('IN-0087','IN-0087',NULL,'Gauchar Airstrip','Gauchar','airstrip',30.28458,79.16166,NULL,false,false,'ourairports','IN-UT'),
('IN-0088','IN-0088',NULL,'Poonch Airport','Poonch','airstrip',33.76875,74.08375,NULL,false,false,'ourairports','IN-JK'),
('IN-0089','IN-0089',NULL,'Noamundi Airport','Itarbalijor','airstrip',22.19222,85.54889,NULL,false,false,'ourairports','IN-JH'),
('IN-0091','IN-0091',NULL,'Saharsa Airport','Saharsa','airstrip',25.89221,86.58302,NULL,false,false,'ourairports','IN-BR'),
('IN-0093','IN-0093',NULL,'Vedanta Lanjigarh Airstrip',NULL,'airstrip',19.71944,83.39361,NULL,false,false,'ourairports','IN-OR'),
('IN-0095','IN-0095',NULL,'Kuttikayam Helipad','Mampara','heliport',9.35390,76.86489,NULL,false,false,'ourairports','IN-KL'),
('IN-0096','IN-0096',NULL,'Akli Airport','Akli','airstrip',25.80770,70.29430,NULL,false,false,'ourairports','IN-RJ'),
('IN-0097','IN-0097',NULL,'Surichua Air Base','Rampurhat','airstrip',24.18824,87.70172,NULL,false,false,'ourairports','IN-WB'),
('IN-0098','IN-0098',NULL,'Maithon Heliport','Maithon','heliport',23.78500,86.79350,NULL,false,false,'ourairports','IN-JH'),
('IN-0099','IN-0099',NULL,'Durgapur Steel Plant Airport','Durgapur','airstrip',23.58331,87.33979,NULL,false,false,'ourairports','IN-WB'),
('IN-0100','IN-0100',NULL,'Sido Kanhu Airport','Dumka','airstrip',24.23118,87.26999,NULL,false,false,'ourairports','IN-JH'),
('IN-0101','IN-0101',NULL,'Vanasthali Airport','Vanasthali','airstrip',26.40763,75.87013,NULL,false,false,'ourairports','IN-RJ'),
('IN-0102','IN-0102',NULL,'Mandla Airstrip','Dhenko','airstrip',22.50093,80.33119,NULL,false,false,'ourairports','IN-MP'),
('IN-0103','IN-0103',NULL,'Parva Helipad','Parva II','heliport',22.08627,92.64987,NULL,false,false,'ourairports','IN-MZ'),
('IN-0104','IN-0104',NULL,'Kalyani BSF Helipad','Petrapole','heliport',23.02589,88.87582,NULL,false,false,'ourairports','IN-WB'),
('IN-0106','IN-0106',NULL,'Mithapur Airport','Mithapur','airstrip',22.41207,68.99363,NULL,false,false,'ourairports','IN-GJ'),
('IN-0107','VOSR','SDW','Sindhudurg Airport','Chipi','airport',16.00255,73.52985,8202,true,false,'ourairports','IN-MM'),
('IN-0108','IN-0108',NULL,'Digha Heliport','Digha','heliport',21.62606,87.50106,NULL,false,false,'ourairports','IN-WB'),
('IN-0109','IN-0109',NULL,'Naraj Heliport','Narajmarthapur','heliport',20.48082,85.77965,NULL,false,false,'ourairports','IN-OR'),
('IN-0110','IN-0110',NULL,'Puri Heliport','Puri','heliport',19.81035,85.84752,NULL,false,false,'ourairports','IN-OR'),
('IN-0112','IN-0112',NULL,'Tata Steel Helipad','Sindhigan','heliport',19.33095,84.91073,NULL,false,false,'ourairports','IN-OR'),
('IN-0113','IN-0113',NULL,'Buragam Heliport','Buragam','heliport',18.73454,84.07501,NULL,false,false,'ourairports','IN-AP'),
('IN-0114','IN-0114',NULL,'Srikakulam Heliport','Srikakulam','heliport',18.27207,83.90325,NULL,false,false,'ourairports','IN-AP'),
('IN-0115','IN-0115',NULL,'GMR Institute of Technology Helipad','Razam','heliport',18.46648,83.66081,NULL,false,false,'ourairports','IN-AP'),
('IN-0116','IN-0116',NULL,'Suvarnakuteer Phase II Helipad','Visakhapatnam','heliport',17.89855,83.26756,NULL,false,false,'ourairports','IN-AP'),
('IN-0117','IN-0117',NULL,'HAL Heliport','Sunabeda','heliport',18.73650,82.83861,NULL,false,false,'ourairports','IN-OR'),
('IN-0118','IN-0118',NULL,'Rushikonda Beach Heliport','Visakhapatnam','heliport',17.77966,83.38549,NULL,false,false,'ourairports','IN-AP'),
('IN-0119','IN-0119',NULL,'Oxygen Towers Helipad','Visakhapatnam','heliport',17.73999,83.31414,NULL,false,false,'ourairports','IN-AP'),
('IN-0120','IN-0120',NULL,'Kakinada Beach Navy Heliport','Kakinada','heliport',17.02268,82.29039,NULL,false,false,'ourairports','IN-AP'),
('IN-0121','IN-0121',NULL,'Jawaharlal Nehru Technological University Heliport','Kakinada','heliport',16.98158,82.23949,NULL,false,false,'ourairports','IN-AP'),
('IN-0122','IN-0122',NULL,'Dhirubhai Ambani Heliport','Gadimoga','heliport',16.74354,82.29191,NULL,false,false,'ourairports','IN-PY'),
('IN-0123','IN-0123',NULL,'Yanam Heliport','Yanam','heliport',16.72610,82.20674,NULL,false,false,'ourairports','IN-PY'),
('IN-0124','IN-0124',NULL,'Pondicherry Heliport','Puducherry (Pondicherry)','heliport',11.96310,79.81498,NULL,false,false,'ourairports','IN-PY'),
('IN-0125','IN-0125',NULL,'Pondicherry Harbour Heliport','Puducherry (Pondicherry)','heliport',11.91806,79.82697,NULL,false,false,'ourairports','IN-PY'),
('IN-0126','IN-0126',NULL,'Anaparthi Heliport','Anaparthi','heliport',16.94338,81.95439,NULL,false,false,'ourairports','IN-AP'),
('IN-0127','IN-0127',NULL,'Tenali Market Heliport','Tenali','heliport',16.24310,80.63092,NULL,false,false,'ourairports','IN-AP'),
('IN-0128','IN-0128',NULL,'Guntur Police Parade Ground Heliport','Guntur','heliport',16.29632,80.43250,NULL,false,false,'ourairports','IN-AP'),
('IN-0129','IN-0129',NULL,'Amaravati Heliport','Amaravati','heliport',16.54477,80.52135,NULL,false,false,'ourairports','IN-AP'),
('IN-0130','IN-0130',NULL,'Krishnapatnam North Heliport','Nellore','heliport',14.27386,80.09823,NULL,false,false,'ourairports','IN-AP'),
('IN-0131','IN-0131',NULL,'Narayana Medical College Heliport','Nellore','heliport',14.43095,80.01121,NULL,false,false,'ourairports','IN-AP'),
('IN-0133','IN-0133',NULL,'ABM Junior College Heliport','Ongole','heliport',15.49844,80.05503,NULL,false,false,'ourairports','IN-AP'),
('IN-0134','IN-0134',NULL,'Ongole Police Training College Heliport','Ongole','heliport',15.51774,80.02776,NULL,false,false,'ourairports','IN-AP'),
('IN-0135','IN-0135',NULL,'Sri City Heliport','Sri City','heliport',13.57462,80.03822,NULL,false,false,'ourairports','IN-AP'),
('IN-0136','IN-0136',NULL,'Air 16 Heliport','Chedilpakkam','heliport',13.43750,79.97665,NULL,false,false,'ourairports','IN-TN'),
('IN-0137','IN-0137',NULL,'Sriharikota Heliport','Sriharikota','heliport',13.67567,80.19056,NULL,false,false,'ourairports','IN-AP'),
('IN-0138','IN-0138',NULL,'Vallur Camp Heliport','Minjur','heliport',13.25560,80.27623,NULL,false,false,'ourairports','IN-TN'),
('IN-0139','IN-0139',NULL,'Chettinad Health City Helipad','Kelambakkam','heliport',12.79598,80.22006,NULL,false,false,'ourairports','IN-TN'),
('IN-0140','IN-0140',NULL,'ECR Heliport','Kunnakkadu','heliport',12.77042,80.24574,NULL,false,false,'ourairports','IN-TN'),
('IN-0141','IN-0141',NULL,'Anna Stadium Heliport','Cuddalore','heliport',11.75417,79.76703,NULL,false,false,'ourairports','IN-TN'),
('IN-0142','IN-0142',NULL,'AVC Polytechnic College Heliport','Mannampandal','heliport',11.10301,79.69299,NULL,false,false,'ourairports','IN-TN'),
('IN-0143','IN-0143',NULL,'MARG Heliport','Karaikal','heliport',10.83343,79.84245,NULL,false,false,'ourairports','IN-PY'),
('IN-0144','IN-0144',NULL,'Nagapattinam Heliport','Nagapattinam','heliport',10.78938,79.83942,NULL,false,false,'ourairports','IN-TN'),
('IN-0147','IN-0147',NULL,'INS Parundu Heliport','Mandapam','heliport',9.28061,79.13578,NULL,false,false,'ourairports','IN-TN'),
('IN-0148','IN-0148',NULL,'Ramanathapuram Heliport','Ramanathapuram','heliport',9.36241,78.85934,NULL,false,false,'ourairports','IN-TN'),
('IN-0149','IN-0149',NULL,'Kanyakumari Heliport','Kanyakumari','heliport',8.07972,77.54877,NULL,false,false,'ourairports','IN-TN'),
('IN-0150','IN-0150',NULL,'Varkala Helipad','Varkala','heliport',8.73564,76.70461,NULL,false,false,'ourairports','IN-KL'),
('IN-0151','IN-0151',NULL,'Ashramam Heliport','Kollam','heliport',8.89486,76.59155,NULL,false,false,'ourairports','IN-KL'),
('IN-0152','IN-0152',NULL,'Alappuzha Heliport','Alappuzha','heliport',9.49414,76.31942,NULL,false,false,'ourairports','IN-KL'),
('IN-0153','IN-0153',NULL,'Indian Naval Academy Heliport','Ezhimala','heliport',12.03760,75.19671,NULL,false,false,'ourairports','IN-KL'),
('IN-0154','IN-0154',NULL,'Kalpeni Heliport','Kalpeni','heliport',10.08971,73.64889,NULL,false,false,'ourairports','IN-LD'),
('IN-0155','IN-0155',NULL,'Kiltan Heliport','Kiltan','heliport',11.49600,72.99814,NULL,false,false,'ourairports','IN-LD'),
('IN-0156','IN-0156',NULL,'Chetlat Heliport','Chetlat','heliport',11.68159,72.70606,NULL,false,false,'ourairports','IN-LD'),
('IN-0157','IN-0157',NULL,'Bitra Heliport','Bitra','heliport',11.60039,72.18541,NULL,false,false,'ourairports','IN-LD'),
('IN-0158','IN-0158',NULL,'Kadmat Heliport','Kadmat','heliport',11.18231,72.76175,NULL,false,false,'ourairports','IN-LD'),
('IN-0159','IN-0159',NULL,'Amini Helipad','Amini','heliport',11.13496,72.73172,NULL,false,false,'ourairports','IN-LD'),
('IN-0160','IN-0160',NULL,'Bangaram Heliport','Bangaram','heliport',10.94592,72.28765,NULL,false,false,'ourairports','IN-LD'),
('IN-0161','IN-0161',NULL,'Andrott Heliport','Andrott','heliport',10.81316,73.69946,NULL,false,false,'ourairports','IN-LD'),
('IN-0162','IN-0162',NULL,'Suheli Par Heliport','Suheli Par','heliport',10.04794,72.28857,NULL,false,false,'ourairports','IN-LD'),
('IN-0163','IN-0163',NULL,'Minicoy Fire Station Heliport','Minicoy','heliport',8.27937,73.05178,NULL,false,false,'ourairports','IN-LD'),
('IN-0164','IN-0164',NULL,'Adiudupi Heliport','Adiudupi','heliport',13.34880,74.73095,NULL,false,false,'ourairports','IN-KA'),
('IN-0165','IN-0165',NULL,'Koteshwara Heliport','Koteshwara','heliport',13.59634,74.71365,NULL,false,false,'ourairports','IN-KA'),
('IN-0166','IN-0166',NULL,'Mavalli Helipad','Mavalli','heliport',14.10027,74.50855,NULL,false,false,'ourairports','IN-KA'),
('IN-0167','IN-0167',NULL,'Areshiroor Helipad','Areshiroor','heliport',13.82919,74.74877,NULL,false,false,'ourairports','IN-KA'),
('IN-0168','IN-0168',NULL,'INS Kadamba Heliport','Arga','heliport',14.76987,74.15487,NULL,false,false,'ourairports','IN-KA'),
('IN-0169','IN-0169',NULL,'Raj Bhavan Heliport','Dona Paula','heliport',15.45962,73.79463,NULL,false,false,'ourairports','IN-GA'),
('IN-0170','IN-0170',NULL,'Sequirem Heliport','Candolim','heliport',15.49526,73.77516,NULL,false,false,'ourairports','IN-GA'),
('IN-0171','IN-0171',NULL,'Ella Heliport','Ella','heliport',15.51140,73.92381,NULL,false,false,'ourairports','IN-GA'),
('IN-0172','IN-0172',NULL,'Vagator Helipad','Anjuna','heliport',15.59946,73.73368,NULL,false,false,'ourairports','IN-GA'),
('IN-0173','IN-0173',NULL,'Quitol Heliport','Quitol','heliport',15.13299,73.96594,NULL,false,false,'ourairports','IN-GA'),
('IN-0174','IN-0174',NULL,'Dwarkadhish Heliport','Dwarka','heliport',22.25044,68.95358,NULL,false,false,'ourairports','IN-GJ'),
('IN-0175','IN-0175',NULL,'Dwarkashish Heliport','Dwarka','heliport',22.25463,68.96182,NULL,false,false,'ourairports','IN-GJ'),
('IN-0176','IN-0176',NULL,'Mandvi Airport','Mandvi','airstrip',22.83932,69.30498,NULL,false,false,'ourairports','IN-GJ'),
('IN-0177','IN-0177',NULL,'Mehsana Airport','Mehsana','airstrip',23.60118,72.37399,3200,false,false,'ourairports','IN-GJ'),
('IN-0178','IN-0178',NULL,'Jaigaon Heliport','Jaigaon','heliport',26.82265,89.39199,NULL,false,false,'ourairports','IN-WB'),
('IN-0179','IN-0179',NULL,'Dalapchand Heliport','Aritar','heliport',27.19339,88.67558,NULL,false,false,'ourairports','IN-SK'),
('IN-0180','IN-0180',NULL,'Shoktsen Heliport','Shoktsen','heliport',27.72474,91.70381,NULL,false,false,'ourairports','IN-AR'),
('IN-0181','IN-0181',NULL,'Sito Gunno Helipad','Sito Gunno','heliport',30.02882,74.36395,NULL,false,false,'ourairports','IN-PB'),
('IN-0182','IN-0182',NULL,'Abohar Heliport','Abohar','heliport',30.16081,74.17680,NULL,false,false,'ourairports','IN-PB'),
('IN-0183','IN-0183',NULL,'Bhainsdehi Helipad','Bhainsdehi','heliport',21.64588,77.62371,NULL,false,false,'ourairports','IN-MP'),
('IN-0184','IN-0184',NULL,'Mozari Point Helipad','Chikhaldara','heliport',21.39140,77.32150,NULL,false,false,'ourairports','IN-MM'),
('IN-0186','IN-0186',NULL,'Shanti Nagar Heliport','Adilabad','heliport',19.66282,78.53856,NULL,false,false,'ourairports','IN-TG'),
('IN-0187','IN-0187',NULL,'Adilabad Heliport','Adilabad','heliport',19.66249,78.54846,NULL,false,false,'ourairports','IN-TG'),
('IN-0188','IN-0188',NULL,'Dimna Lake Helipad','Jamshedpur','heliport',22.86147,86.24137,NULL,false,false,'ourairports','IN-JH'),
('IN-0189','IN-0189',NULL,'SAP Camp Helipad','Kurnool','heliport',15.82762,78.02294,NULL,false,false,'ourairports','IN-AP'),
('IN-0190','IN-0190',NULL,'Manjunath Huded Helipad','Basavana Durga','heliport',15.36992,76.50424,NULL,false,false,'ourairports','IN-KA'),
('IN-0191','IN-0191',NULL,'Gulbarga Heliport','Gulbarga','heliport',17.32603,76.84337,NULL,false,false,'ourairports','IN-KA'),
('IN-0192','IN-0192',NULL,'Kia Factory Heliport','Duddebanda','heliport',14.16357,77.61662,NULL,false,false,'ourairports','IN-AP'),
('IN-0193','IN-0193',NULL,'Sundipenta Helipiort','Sundipenta','heliport',16.06663,78.91420,NULL,false,false,'ourairports','IN-AP'),
('IN-0194','IN-0194',NULL,'Davanagere Heliport','Davanagere','heliport',14.44482,75.92336,NULL,false,false,'ourairports','IN-KA'),
('IN-0195','IN-0195',NULL,'Kia Factory Helipad','Duddebanda','heliport',14.16041,77.62595,NULL,false,false,'ourairports','IN-AP'),
('IN-0196','IN-0196',NULL,'NTPC Kudgi Helipad','Telgi','heliport',16.49175,75.83355,NULL,false,false,'ourairports','IN-KA'),
('IN-0197','IN-0197',NULL,'Defence Research and Development Organization Helipad','Hyderabad','heliport',17.33542,78.49892,NULL,false,false,'ourairports','IN-TG'),
('IN-0198','IN-0198',NULL,'Bagalkot Heliport','Bagalkot','heliport',16.16727,75.67175,NULL,false,false,'ourairports','IN-KA'),
('IN-0199','IN-0199',NULL,'Sagar Helipad','Sampalli','heliport',14.15754,75.00186,NULL,false,false,'ourairports','IN-KA'),
('IN-0200','IN-0200',NULL,'Infosys Heliport','Bengaluru','heliport',12.84938,77.66171,NULL,false,false,'ourairports','IN-KA'),
('IN-0201','IN-0201',NULL,'Karimnagar Heliport','Karimnagar','heliport',18.42955,79.12534,NULL,false,false,'ourairports','IN-TG'),
('IN-0202','IN-0202',NULL,'Oterra Hotel Helipad','Bengaluru','heliport',12.85008,77.66063,NULL,false,false,'ourairports','IN-KA'),
('IN-0203','IN-0203',NULL,'Chikodi Helipad','Belgaum','heliport',16.42786,74.55573,NULL,false,false,'ourairports','IN-KA'),
('IN-0204','IN-0204',NULL,'Hadagali Helipad','Hadagali','heliport',15.02537,75.97391,NULL,false,false,'ourairports','IN-KA'),
('IN-0205','IN-0205',NULL,'Kakraban Heliport','Kakraban','heliport',23.47741,91.41351,NULL,false,false,'ourairports','IN-TR'),
('IN-0206','IN-0206',NULL,'Udaipur Helipad','Radhakishorepur','heliport',23.56406,91.47062,NULL,false,false,'ourairports','IN-TR'),
('IN-0207','IN-0207',NULL,'Paschim Jalefa Heliport','Paschim Jalefa','heliport',23.02627,91.70628,NULL,false,false,'ourairports','IN-TR'),
('IN-0208','IN-0208',NULL,'Agra Heliport','Hingot Kheria','heliport',27.15727,78.11758,NULL,false,false,'ourairports','IN-UP'),
('IN-0209','IN-0209',NULL,'Rohini Heliport','Rohini','heliport',28.75266,77.05872,NULL,false,false,'ourairports','IN-DL'),
('IN-0210','IN-0210',NULL,'Kuttanellur Heliport','Thrissur','heliport',10.50175,76.25459,NULL,false,false,'ourairports','IN-KL'),
('IN-0211','IN-0211',NULL,'Jaypee Greens Helipad','Greater Noida','heliport',28.46595,77.52317,NULL,false,false,'ourairports','IN-UP'),
('IN-0212','IN-0212',NULL,'SVP Hospital Helipad','Ahmedabad','heliport',23.01968,72.57171,NULL,false,false,'ourairports','IN-GJ'),
('IN-0213','IN-0213',NULL,'Sarkhej-Okaf Heliport','Sarkhej-Okaf','heliport',23.00230,72.46914,NULL,false,false,'ourairports','IN-GJ'),
('IN-0214','IN-0214',NULL,'Koba Heliport','Gandhinagar','heliport',23.14639,72.63522,NULL,false,false,'ourairports','IN-GJ'),
('IN-0215','IN-0215',NULL,'TELAV Helipad','Gibpura','heliport',22.98598,72.42063,NULL,false,false,'ourairports','IN-GJ'),
('IN-0216','IN-0216',NULL,'Dholka Heliport','Dholka','heliport',22.72097,72.45957,NULL,false,false,'ourairports','IN-GJ'),
('IN-0217','IN-0217',NULL,'Gujarat State Assembly Heliport','Gandhinagar','heliport',23.21795,72.65901,NULL,false,false,'ourairports','IN-GJ'),
('IN-0218','IN-0218',NULL,'Kalol Heliport','Kalol','heliport',23.22258,72.49899,NULL,false,false,'ourairports','IN-GJ'),
('IN-0219','IN-0219',NULL,'United Phosphorus Helipad','Nahuli','heliport',20.33747,72.89943,NULL,false,false,'ourairports','IN-GJ'),
('IN-0220','IN-0220',NULL,'Kawade Heliport','Kawade','heliport',20.11404,72.88384,NULL,false,false,'ourairports','IN-MM'),
('IN-0221','IN-0221',NULL,'Daman Heliport','Marwad','heliport',20.43336,72.84938,NULL,false,false,'ourairports','IN-DH'),
('IN-0222','IN-0222',NULL,'MAA Foundation Helipad','Vapi','heliport',20.40310,72.90426,NULL,false,false,'ourairports','IN-GJ'),
('IN-0223','IN-0223',NULL,'Sardar Patel Heliport','Halvad','heliport',23.01043,71.22984,NULL,false,false,'ourairports','IN-GJ'),
('IN-0224','IN-0224',NULL,'Reliance Corporate Park Heliport','Navi Mumbai','heliport',19.13028,73.01180,NULL,false,false,'ourairports','IN-MM'),
('IN-0225','IN-0225',NULL,'Reliance Corporate Park North Heliport','Navi Mumbai','heliport',19.13291,73.01128,NULL,false,false,'ourairports','IN-MM'),
('IN-0226','IN-0226',NULL,'Mumbai University Heliport','Mumbai','heliport',19.06700,72.85692,NULL,false,false,'ourairports','IN-MM'),
('IN-0227','IN-0227',NULL,'Saily Police Training School Heliport','Alok','heliport',20.25286,73.03582,NULL,false,false,'ourairports','IN-DH'),
('IN-0228','IN-0228',NULL,'Haveli Grounds Heliport','Silvassa','heliport',20.26808,72.98483,NULL,false,false,'ourairports','IN-DH'),
('IN-0229','IN-0229',NULL,'CQAV Heliport','Ahmednagar','heliport',19.11263,74.74004,NULL,false,false,'ourairports','IN-MM'),
('IN-0230','IN-0230',NULL,'Ahmednagar Police Heliport','Ahmednagar','heliport',19.10045,74.73498,NULL,false,false,'ourairports','IN-MM'),
('IN-0231','IN-0231',NULL,'DMR Area Heliport','Ahmednagar','heliport',19.07071,74.78793,NULL,false,false,'ourairports','IN-MM'),
('IN-0232','IN-0232',NULL,'ACC&S Heliport','Ahmednagar','heliport',19.08489,74.77793,NULL,false,false,'ourairports','IN-MM'),
('IN-0233','IN-0233',NULL,'MIRC Heliport','Wakodi','heliport',19.05024,74.76719,NULL,false,false,'ourairports','IN-MM'),
('IN-0234','IN-0234',NULL,'Mizoram University Heliport','Aizawl','heliport',23.73284,92.65553,NULL,false,false,'ourairports','IN-MZ'),
('IN-0235','IN-0235',NULL,'Mualpui Helipot','Aizawl','heliport',23.71529,92.73606,NULL,false,false,'ourairports','IN-MZ'),
('IN-0236','IN-0236',NULL,'Luangpawl Heliport','Mamit','heliport',23.89401,92.49723,NULL,false,false,'ourairports','IN-MZ'),
('IN-0237','IN-0237',NULL,'Kawrtethawveng Heliport','Kawrtethawveng','heliport',23.87387,92.37279,NULL,false,false,'ourairports','IN-MZ'),
('IN-0238','IN-0238',NULL,'Kawnpui Helipad','Kawnpui','heliport',24.04667,92.67135,NULL,false,false,'ourairports','IN-MZ'),
('IN-0239','IN-0239',NULL,'Sialsuk Heliport','Sialsuk','heliport',23.39492,92.75359,NULL,false,false,'ourairports','IN-MZ'),
('IN-0240','IN-0240',NULL,'Saitual Heliport','Saitual','heliport',23.69349,92.97836,NULL,false,false,'ourairports','IN-MZ'),
('IN-0241','IN-0241',NULL,'Darlawn Chhimveng Heliport','Darlawn','heliport',24.01033,92.14838,NULL,false,false,'ourairports','IN-MZ'),
('IN-0242','IN-0242',NULL,'Tuipuibari Heliport','Tuipuibari','heliport',23.71351,92.32770,NULL,false,false,'ourairports','IN-MZ'),
('IN-0243','IN-0243',NULL,'Suangpuilawn Heliport','Suangpuilawn','heliport',23.94864,93.03270,NULL,false,false,'ourairports','IN-MZ'),
('IN-0244','IN-0244',NULL,'Champhai Heliport','Champhai','heliport',23.47000,93.34356,NULL,false,false,'ourairports','IN-MZ'),
('IN-0245','IN-0245',NULL,'Ghooghra Heliport Ajmer','Ghooghra','heliport',26.50935,74.70472,NULL,false,false,'ourairports','IN-RJ'),
('IN-0246','IN-0246',NULL,'Pushkar Heliport','Pushkar','heliport',26.48593,74.54323,NULL,false,false,'ourairports','IN-RJ'),
('IN-0247','IN-0247',NULL,'Kishanpura Goyla Heliport','Kishanpura Goyla','heliport',26.47602,74.51923,NULL,false,false,'ourairports','IN-RJ'),
('IN-0248','IN-0248',NULL,'Tiloniya Heliport','Tiloniya','heliport',26.64693,74.93888,NULL,false,false,'ourairports','IN-RJ'),
('IN-0249','IN-0249',NULL,'Pushkar Hotel Heliport','Kishanpura Goyla','heliport',26.47951,74.51867,NULL,false,false,'ourairports','IN-RJ'),
('IN-0250','IN-0250',NULL,'Central University of Rajasthan Heliport','Bandar Seendri','heliport',26.62807,75.02854,NULL,false,false,'ourairports','IN-RJ'),
('IN-0251','IN-0251',NULL,'HAL Heliport','Korwa','heliport',26.21757,81.81729,NULL,false,false,'ourairports','IN-UP'),
('IN-0252','IN-0252',NULL,'Mau Heliport','Mau','heliport',25.91398,83.56148,NULL,false,false,'ourairports','IN-UP'),
('IN-0253','IN-0253',NULL,'MMMUT Heliport','Gorakhpur','heliport',26.73111,83.43529,NULL,false,false,'ourairports','IN-UP'),
('IN-0254','IN-0254',NULL,'Prayagraj Army Helipad','Prayagraj','heliport',25.48648,81.85052,NULL,false,false,'ourairports','IN-UP'),
('IN-0255','IN-0255',NULL,'Fertilizer Colony Helipad','Gorakhpur','heliport',26.82455,83.37690,NULL,false,false,'ourairports','IN-UP'),
('IN-0256','IN-0256',NULL,'Shegaon Heliport','Shegaon','heliport',20.77914,76.69238,NULL,false,false,'ourairports','IN-MM'),
('IN-0257','IN-0257',NULL,'Bhokardan Heliport','Bhokardan','heliport',20.23446,75.76843,NULL,false,false,'ourairports','IN-MM'),
('IN-0258','IN-0258',NULL,'ACC Heliport','Lalbarra','heliport',21.94041,80.04781,NULL,false,false,'ourairports','IN-MP'),
('IN-0259','IN-0259',NULL,'BKT Heliport','Narayannagar','heliport',17.97159,73.04376,NULL,false,false,'ourairports','IN-MM'),
('IN-0260','IN-0260',NULL,'Chennai Military Hospital Helipad','Chennai','heliport',13.01960,80.19760,NULL,false,false,'ourairports','IN-TN'),
('IN-0261','IN-0261',NULL,'Chethy Beach Helipad','Mararikkulam North','heliport',9.62400,76.29660,NULL,false,false,'ourairports','IN-KL'),
('IN-0262','IN-0262',NULL,'Devaswam Board Pampa College Helipad','Nirmalapuram','heliport',9.32350,76.53540,NULL,false,false,'ourairports','IN-KL'),
('IN-0263','IN-0263',NULL,'Manjinikkara Helipad','Pathanamthitta','heliport',9.24810,76.74690,NULL,false,false,'ourairports','IN-KL'),
('IN-0264','IN-0264',NULL,'Kottayam Police Heliport','Kottayam','heliport',9.59110,76.53370,NULL,false,false,'ourairports','IN-KL'),
('IN-0265','IN-0265',NULL,'KSEB Heliport','Moolamattom','heliport',9.78550,76.85030,NULL,false,false,'ourairports','IN-KL'),
('IN-0266','IN-0266',NULL,'Lakeshore Hospital Helipad','Ernakulam','heliport',9.91880,76.31900,NULL,false,false,'ourairports','IN-KL'),
('IN-0267','IN-0267',NULL,'Sabarimala Nilakkal Heliport','Perunad','heliport',9.38630,77.01020,NULL,false,false,'ourairports','IN-KL'),
('IN-0268','IN-0268',NULL,'Amrita Heliport','Ernakulam','heliport',10.03660,76.29960,NULL,false,false,'ourairports','IN-KL'),
('IN-0269','IN-0269',NULL,'Bolgatty / Lulu Grand Hyatt Heliport','Ernakulam','heliport',9.98990,76.26400,NULL,false,false,'ourairports','IN-KL'),
('IN-0270','IN-0270',NULL,'Jatayu-Chipsan Aviation Heliport','Kollam','heliport',8.86340,76.86610,NULL,false,false,'ourairports','IN-KL'),
('IN-0271','IN-0271',NULL,'Ayiranalloor Heliport','Ayiranalloor','heliport',8.98580,76.97290,NULL,false,false,'ourairports','IN-KL'),
('IN-0272','IN-0272',NULL,'Chipsan-Orange Hills Heliport','Pathumury','heliport',9.63480,77.13080,NULL,false,false,'ourairports','IN-KL'),
('IN-0273','IN-0273',NULL,'Prakrithisakthi Helipad','Panchalimedu','heliport',9.52930,76.97860,NULL,false,false,'ourairports','IN-KL'),
('IN-0274','IN-0274',NULL,'Ottakathatla Helipad','Chakkuppallam','heliport',9.63670,77.15450,NULL,false,false,'ourairports','IN-KL'),
('IN-0275','IN-0275',NULL,'Aster Hospital Helipad','Kochi','heliport',10.04450,76.27670,NULL,false,false,'ourairports','IN-KL'),
('IN-0276','VANM','NMI','Navi Mumbai International Airport','Navi Mumbai','airport',18.98460,73.06525,12139,true,false,'ourairports','IN-MM'),
('IN-0278','IN-0278',NULL,'Nyoma Heliport','Nyoma','heliport',33.19300,78.64170,NULL,false,false,'ourairports','IN-LA'),
('IN-0279','IN-0279',NULL,'Chushul Airstrip','Chushul','airstrip',33.55493,78.72214,NULL,false,false,'ourairports','IN-LA'),
('IN-0280','IN-0280',NULL,'Tangtse Heliport','Tangtse','heliport',34.06786,78.13719,NULL,false,false,'ourairports','IN-LA'),
('IN-0281','IN-0281',NULL,'Surtok Heliport','Surtok','heliport',33.96678,78.41891,NULL,false,false,'ourairports','IN-LA'),
('IN-0282','IN-0282',NULL,'Man Heliport','Man','heliport',33.85732,78.52398,NULL,false,false,'ourairports','IN-LA'),
('IN-0283','IN-0283',NULL,'Therubali Aerodrome','Deopur','airstrip',19.34564,83.43444,NULL,false,false,'ourairports','IN-OR'),
('IN-0284','IN-0284',NULL,'Aerial Bay Heliport','Diglipur','heliport',13.27495,93.02323,NULL,false,false,'ourairports','IN-AN'),
('IN-0285','IN-0285',NULL,'Diglipur Heliport','Diglipur','heliport',13.25542,93.00137,NULL,false,false,'ourairports','IN-AN'),
('IN-0286','IN-0286',NULL,'Mayabunder Heliport','Mayabunder','heliport',12.91375,92.89760,NULL,false,false,'ourairports','IN-AN'),
('IN-0287','IN-0287',NULL,'Rangat Heliport','Rangat','heliport',12.50765,92.96071,NULL,false,false,'ourairports','IN-AN'),
('IN-0288','IN-0288',NULL,'Havelock Heliport','Govind Nagar','heliport',12.03744,92.98318,NULL,false,false,'ourairports','IN-AN'),
('IN-0289','IN-0289',NULL,'Neil Island Heliport','Lakshmanpur','heliport',11.84177,93.01838,NULL,false,false,'ourairports','IN-AN'),
('IN-0290','IN-0290',NULL,'Ross Island Heliport','Port Blair','heliport',11.67722,92.76022,NULL,false,false,'ourairports','IN-AN'),
('IN-0291','IN-0291',NULL,'Chidiya Tapu Heliport','Port Blair','heliport',11.50879,92.70187,NULL,false,false,'ourairports','IN-AN'),
('IN-0292','IN-0292',NULL,'Hut Bay Heliport','Kwate-tu-kwage (Hut Bay)','heliport',10.60307,92.53432,NULL,false,false,'ourairports','IN-AN'),
('IN-0294','IN-0294',NULL,'Chowra Island Heliport','Nancowry','heliport',8.46046,93.04432,NULL,false,false,'ourairports','IN-AN'),
('IN-0295','IN-0295',NULL,'Tarasa Dwip Island Heliport','Nancowry','heliport',8.30196,93.12470,NULL,false,false,'ourairports','IN-AN'),
('IN-0296','IN-0296',NULL,'Kamorta Heliport','Nancowry','heliport',8.03703,93.54899,NULL,false,false,'ourairports','IN-AN'),
('IN-0297','IN-0297',NULL,'Goaltekery Heliport','Nancowry','heliport',8.06716,93.54712,NULL,false,false,'ourairports','IN-AN'),
('IN-0298','IN-0298',NULL,'Champin Heliport','Nancowry','heliport',8.02424,93.54499,NULL,false,false,'ourairports','IN-AN'),
('IN-0299','IN-0299',NULL,'Katchal Heliport','Nancowry','heliport',7.99756,93.37938,NULL,false,false,'ourairports','IN-AN'),
('IN-0300','IN-0300',NULL,'Viraf Airstrip','Mamidiyal','airstrip',17.72846,78.70091,NULL,false,false,'ourairports','IN-TG'),
('IN-0301','VOSH','RQY','Rashtrakavi Kuvempu Airport','Shimoga','airport',13.85802,75.61887,NULL,true,false,'ourairports','IN-KA'),
('IN-0302','IN-0302',NULL,'Nyoma Airstrip','Nyoma','airstrip',33.16913,78.72971,NULL,false,false,'ourairports','IN-LA'),
('IN-0303','IN-0303',NULL,'Kargil Heliport','Kargil','heliport',34.55770,76.13505,NULL,false,false,'ourairports','IN-LA'),
('IN-0304','IN-0304',NULL,'Nimmoo Basgo Hydroelectric Plant Heliport','Khaltsi','heliport',34.21130,77.18581,NULL,false,false,'ourairports','IN-LA'),
('IN-0305','IN-0305',NULL,'Nimmoo Heliport','Nimmoo','heliport',34.19983,77.31903,NULL,false,false,'ourairports','IN-LA'),
('IN-0306','IN-0306',NULL,'Khalatse Zerthang Heliport','Khalatse','heliport',34.31879,76.90241,NULL,false,false,'ourairports','IN-LA'),
('IN-0307','VETU',NULL,'Tuting Advanced Landing Ground','Tuting','airstrip',28.98876,94.89863,NULL,false,false,'ourairports','IN-AR'),
('IN-0308','VEHO','HGI','Itanagar Donyi Polo Hollongi Airport','Hollongi','airport',26.96683,93.63879,7546,true,false,'ourairports','IN-AR'),
('IN-0309','IN-0309',NULL,'HeliTaxii Heliport','Bengaluru','heliport',12.84305,77.66819,NULL,false,false,'ourairports','IN-KA'),
('IN-0310','IN-0310',NULL,'Chandimandir Helipad','Panchkula','heliport',30.73473,76.88139,NULL,false,false,'ourairports','IN-HR'),
('IN-0311','IN-0311',NULL,'Pilani Helipad','Pilani','heliport',28.34968,75.59110,NULL,false,false,'ourairports','IN-RJ'),
('IN-0312','IN-0312',NULL,'ICAT Helipad','Gurugram','heliport',28.36925,76.87712,NULL,false,false,'ourairports','IN-HR'),
('IN-0313','IN-0313',NULL,'EON Helipad','Pune','heliport',18.54546,73.96432,NULL,false,false,'ourairports','IN-MM'),
('IN-0314','IN-0314',NULL,'Ganga Helipad','Coimbatore','heliport',11.09489,76.95603,NULL,false,false,'ourairports','IN-TN'),
('IN-0315','IN-0315',NULL,'RPSCL Private Helipad','Shahjahanpur','heliport',27.83428,79.92742,NULL,false,false,'ourairports','IN-UP'),
('IN-0316','IN-0316',NULL,'Varanasi Police Line Helipad','Varanasi','heliport',25.34819,82.98752,NULL,false,false,'ourairports','IN-UP'),
('IN-0317','IN-0317',NULL,'Kiari Heliport','Kiari','heliport',33.47621,78.12866,NULL,false,false,'ourairports','IN-LA'),
('IN-0318','IN-0318',NULL,'Chumathang Heliport','Chumathang','heliport',33.36284,78.31326,NULL,false,false,'ourairports','IN-LA'),
('IN-0319','IN-0319',NULL,'Karu Heliport','Karu','heliport',33.91257,77.74465,NULL,false,false,'ourairports','IN-LA'),
('IN-0320','IN-0320',NULL,'Upshi Heliport','Upshi','heliport',33.82395,77.82194,NULL,false,false,'ourairports','IN-LA'),
('IN-0321','IN-0321',NULL,'Jhakri SJVN Heliport','Shimla','heliport',31.48990,77.70754,NULL,false,false,'ourairports','IN-HP'),
('IN-0322','IN-0322',NULL,'Rampur Bushahr Heliport','Shimla','heliport',31.41727,77.62826,NULL,false,false,'ourairports','IN-HP'),
('IN-0323','IN-0323',NULL,'Tharu Heliport','Shimla','heliport',31.33370,77.55919,NULL,false,false,'ourairports','IN-HP'),
('IN-0324','IN-0324',NULL,'Bithal Heliport','Shimla','heliport',31.35340,77.49121,NULL,false,false,'ourairports','IN-HP'),
('IN-0325','IN-0325',NULL,'Kumharsain Heliport','Shimla','heliport',31.33025,77.44237,NULL,false,false,'ourairports','IN-HP'),
('IN-0326','IN-0326',NULL,'Kalpa Heliport','Kalpa','heliport',31.53920,78.27230,NULL,false,false,'ourairports','IN-HP'),
('IN-0327','IN-0327',NULL,'Rukling Heliport','Morang','heliport',31.60150,78.43633,NULL,false,false,'ourairports','IN-HP'),
('IN-0328','IN-0328',NULL,'Pooh Heliport','Pooh','heliport',31.75225,78.57191,NULL,false,false,'ourairports','IN-HP'),
('IN-0329','IN-0329',NULL,'Chango Heliport','Chango','heliport',31.96923,78.59328,NULL,false,false,'ourairports','IN-HP'),
('IN-0330','IN-0330',NULL,'Kaurik Heliport','Spiti','heliport',32.09448,78.67575,NULL,false,false,'ourairports','IN-HP'),
('IN-0331','IN-0331',NULL,'Khuldo Heliport','Khuldo','heliport',32.77295,78.98563,NULL,false,false,'ourairports','IN-LA'),
('IN-0332','IN-0332',NULL,'Nako Heliport','Nako','heliport',31.88610,78.62787,NULL,false,false,'ourairports','IN-HP'),
('IN-0333','IN-0333',NULL,'Judi Heliport','Mukhem Renge','heliport',30.57862,78.45075,NULL,false,false,'ourairports','IN-UT'),
('IN-0334','IN-0334',NULL,'Jindal Heliport','Gadapur','heliport',20.96598,86.04235,NULL,false,false,'ourairports','IN-OR'),
('IN-0335','IN-0335',NULL,'Tata Steel Gadapur Heliport','Gadapur','heliport',20.96803,86.03998,NULL,false,false,'ourairports','IN-OR'),
('IN-0336','IN-0336',NULL,'Tata Steel Bamnipal Heliport','Bamnipal','heliport',21.12438,85.92252,NULL,false,false,'ourairports','IN-OR'),
('IN-0337','IN-0337',NULL,'Bamnipal Heliport','Bamnipal','heliport',21.12157,85.92059,NULL,false,false,'ourairports','IN-OR'),
('IN-0338','IN-0338',NULL,'Birasal Airport','Rahani','airstrip',20.98366,85.68162,NULL,false,false,'ourairports','IN-OR'),
('IN-0339','IN-0339',NULL,'NOCCi Business Park Heliport','Balasore','heliport',21.49523,86.88352,NULL,false,false,'ourairports','IN-OR'),
('IN-0341','IN-0341',NULL,'Mohammadabad Airport','Mohammadabad','airstrip',27.31626,79.45155,NULL,false,false,'ourairports','IN-UP'),
('IN-0342','IN-0342',NULL,'Marhamtabad Airport','Marhamtabad','airstrip',26.58182,79.96797,NULL,false,false,'ourairports','IN-UP'),
('IN-0343','IN-0343',NULL,'Benti Airstrip','Benti','airstrip',25.67292,81.49592,NULL,false,false,'ourairports','IN-UP'),
('IN-0345','IN-0345',NULL,'Andhau Airfield','Biraich','airstrip',25.61550,83.56064,NULL,false,false,'ourairports','IN-UP'),
('IN-0346','VEBT',NULL,'Bihta Air Force Station','Patna','airstrip',25.59124,84.88312,NULL,false,false,'ourairports','IN-BR'),
('IN-0347','IN-0347',NULL,'Gelling Heliport','Gelling','heliport',29.13306,94.97873,NULL,false,false,'ourairports','IN-AR'),
('IN-0348','IN-0348',NULL,'Yingkiong Heliport','Yingkiong','heliport',28.63930,95.01960,NULL,false,false,'ourairports','IN-AR'),
('IN-0349','IN-0349',NULL,'Jengging Heliport','Jengging','heliport',28.53862,95.06795,NULL,false,false,'ourairports','IN-AR'),
('IN-0350','IN-0350',NULL,'Boleng Heliport','Boleng','heliport',28.31533,94.95583,NULL,false,false,'ourairports','IN-AR'),
('IN-0351','IN-0351',NULL,'Pangin Heliport','Pangin','heliport',28.20879,95.00239,NULL,false,false,'ourairports','IN-AR'),
('IN-0352','IN-0352',NULL,'Duliajan Oil Heliport','Duliajan','heliport',27.36617,95.32295,NULL,false,false,'ourairports','IN-AS'),
('IN-0353','IN-0353',NULL,'Deomali Heliport','Deomali','heliport',27.19551,95.46710,NULL,false,false,'ourairports','IN-AS'),
('IN-0354','IN-0354',NULL,'Namsai Heliport','Namsai','heliport',27.67647,95.85388,NULL,false,false,'ourairports','IN-AR'),
('IN-0355','IN-0355',NULL,'Nampong Heliport','Nampong','heliport',27.30086,96.11288,NULL,false,false,'ourairports','IN-AR'),
('IN-0356','IN-0356',NULL,'Miao Heliport','Miao','heliport',27.49286,96.21395,NULL,false,false,'ourairports','IN-AR'),
('IN-0357','IN-0357',NULL,'Nalung Heliport','Nalung','heliport',27.80373,95.99989,NULL,false,false,'ourairports','IN-AR'),
('IN-0358','IN-0358',NULL,'Parsuram Kund Heliport','Parsuram Kund','heliport',27.88058,96.35382,NULL,false,false,'ourairports','IN-AR'),
('IN-0359','IN-0359',NULL,'Roing Heliport','Roing','heliport',28.14626,95.83937,NULL,false,false,'ourairports','IN-AR'),
('IN-0360','IN-0360',NULL,'Dinjan Airfield','Baghbari Gaon','airstrip',27.53606,95.26820,NULL,false,false,'ourairports','IN-AR'),
('IN-0361','IN-0361',NULL,'Sivasagar Heliport','Rudra Sagar','heliport',26.95124,94.59869,NULL,false,false,'ourairports','IN-AS'),
('IN-0362','IN-0362',NULL,'Anachal Heliport / Southern Skies Balloonport','Anachal','heliport',10.02322,77.03309,NULL,false,false,'ourairports','IN-KL'),
('IN-0363','IN-0363',NULL,'Dhule Airport','Dhule(Gondur)','airstrip',20.92650,74.73710,4115,false,false,'ourairports','IN-MM'),
('IN-0364','IN-0364',NULL,'Abu Road Airport',NULL,'airstrip',24.49420,72.78150,3736,false,false,'ourairports','IN-RJ'),
('IN-0365','IN-0365',NULL,'Hisar Heliport','Hisar','heliport',29.11653,75.82027,NULL,false,false,'ourairports','IN-HR'),
('IN-0366','IN-0366',NULL,'Jain Irrigations Helipad','Jalgoan','heliport',20.94539,75.55125,NULL,false,false,'ourairports','IN-MM'),
('IN-0367','IN-0367',NULL,'Dahod Heliport','Dahod','heliport',22.87430,74.24325,NULL,false,false,'ourairports','IN-GJ'),
('IN-0369','IN-0369',NULL,'Sant Gadge Baba Yavatmal Airport','Yavatmal','airport',20.39578,78.21627,7546,true,false,'ourairports','IN-MM'),
('IN-0370','IN-0370',NULL,'Gunna Ka Pura','Khanpura','airstrip',26.65022,77.79248,NULL,false,false,'ourairports','IN-RJ'),
('IN-0371','IN-0371',NULL,'Birpur Airstrip','Birpur','heliport',26.50989,87.01661,NULL,false,false,'ourairports','IN-BR'),
('IN-0372','IN-0372',NULL,'Fazilka Heliport','Fazilka','heliport',30.39482,74.05424,492,false,false,'ourairports','IN-PB'),
('IN-0373','IN-0373',NULL,'Tarpura Airfield','Dadiya','airstrip',27.72991,75.24086,NULL,false,false,'ourairports','IN-RJ'),
('IN-0375','IN-0375',NULL,'INS Adyar Heliport','Chennai','heliport',13.07319,80.29005,NULL,false,false,'ourairports','IN-TN'),
('IN-0377','IN-0377',NULL,'Narendra Modi Stadium Heliport','Ahmedabad','heliport',23.09627,72.60104,NULL,false,false,'ourairports','IN-GJ'),
('IN-0378','IN-0378',NULL,'Gandhinagar Heliport','Nashik','heliport',19.96588,73.80910,NULL,false,false,'ourairports','IN-MM'),
('IN-0379','IN-0379',NULL,'[Duplicate] Gandhinagar Heliport','Nashik','heliport',19.96588,73.80910,NULL,false,false,'ourairports','IN-MM'),
('IN-0380','IN-0380',NULL,'Mehna Heliport','Bhatinda','heliport',30.23379,75.00880,NULL,false,false,'ourairports','IN-PB'),
('IN-0382','VANR',NULL,'Gandhinagar Airfield','Nashik','airstrip',19.96370,73.80760,4520,false,false,'ourairports','IN-MM'),
('IN-0383','IN-0383',NULL,'Nilgrar Heliport','Sonamarg','heliport',34.28701,75.32843,NULL,false,false,'ourairports','IN-JK'),
('IN-0384','IN-0384',NULL,'Sonamarg Heliport','Sonamarg','heliport',34.30261,75.28678,NULL,false,false,'ourairports','IN-JK'),
('IN-0385','IN-0385',NULL,'Sonamarg (Namrose Resorts) Heliport','Sonamarg','heliport',34.30778,75.27828,NULL,false,false,'ourairports','IN-JK'),
('IN-0386','IN-0386',NULL,'Pahalgam Heliport','Pahalgam','heliport',34.01434,75.31333,NULL,false,false,'ourairports','IN-JK'),
('IN-0387','IN-0387',NULL,'Sindhu Ghat Heliport','Shey','heliport',34.08247,77.61225,NULL,false,false,'ourairports','IN-LA'),
('IN-0388','IN-0388',NULL,'Army Hospital Leh Heliport','Leh','heliport',34.16080,77.56775,NULL,false,false,'ourairports','IN-LA'),
('IN-0389','IN-0389',NULL,'INS Dronacharya Heliport','Kochi','heliport',9.95214,76.23960,NULL,false,false,'ourairports','IN-KL'),
('IN-0390','IN-0390',NULL,'Kannur Heliport','Kannur','airstrip',11.86252,75.36651,NULL,false,false,'ourairports','IN-KL'),
('IN-0391','IN-0391',NULL,'PRSU Heliport','Raipur','heliport',21.24828,81.59984,NULL,false,false,'ourairports','IN-CT'),
('IN-0392','VIND','DXN','Noida International Airport','Gautam Buddha Nagar','airport',28.17987,77.61184,12975,true,false,'ourairports','IN-UP'),
('IN-0393','VEAP','AHA','Maa Mahamaya Airport','Ambikapur','airport',22.98753,83.19612,6299,true,false,'ourairports','IN-CT'),
('IN-0394','IN-0394',NULL,'Clement Town Heliport','Clement Town','heliport',30.25962,78.01434,NULL,false,false,'ourairports','IN-UT'),
('IN-0396','IN-0396',NULL,'Paradeep Sea Beach Heliport','Paradeep','heliport',20.26002,86.66278,NULL,false,false,'ourairports','IN-OR'),
('IN-0397','IN-0397',NULL,'Paradeep Fshing Harbor Heliport','Paradeep','heliport',20.28733,86.70177,NULL,false,false,'ourairports','IN-OR'),
('IN-0398','IN-0398',NULL,'Paradeep Arcelor Mittal Nippon Steel India Heliport','Paradeep','heliport',20.31809,86.64601,NULL,false,false,'ourairports','IN-OR'),
('IN-0399','IN-0399',NULL,'Dhamara Heliport','Sabitrisarai','heliport',20.78732,86.95413,NULL,false,false,'ourairports','IN-OR'),
('IN-0400','IN-0400',NULL,'Dhamara Port Heliport','Dosinga','heliport',20.81809,86.94654,NULL,false,false,'ourairports','IN-OR'),
('IN-0401','IN-0401',NULL,'Chandipur Range Heliport','Chandipur','heliport',21.43836,87.01749,NULL,false,false,'ourairports','IN-OR'),
('IN-0402','IN-0402',NULL,'Haldia Heliport','Haldia','heliport',22.02820,88.06500,NULL,false,false,'ourairports','IN-OR'),
('IN-0403','IN-0403',NULL,'Sahastradhara Heliport','Dehradun','heliport',30.37580,78.09828,NULL,false,false,'ourairports','IN-UT'),
('IN-0404','IN-0404',NULL,'Hadapsar Gliding Centre','Pune','airstrip',18.49243,73.94128,NULL,false,false,'ourairports','IN-MM'),
('IN-0405','IN-0405',NULL,'Manjri Heliport','Haveli','heliport',18.51208,73.96192,NULL,false,false,'ourairports','IN-MM'),
('IN-0406','IN-0406',NULL,'Kadam Helipad (Varad Aviation)','Chhatrapati Sambhajinagar','heliport',19.93541,75.42470,NULL,false,false,'ourairports','IN-MM'),
('IN-0407','IN-0407',NULL,'Gadchiroli Police Helipad','Gadchiroli','heliport',20.17468,79.97784,NULL,false,false,'ourairports','IN-MM'),
('IN-0408','IN-0408',NULL,'Surjagarh - Lloyds Metals and Energy Helipad','Surjagarh , Gadchiroli','heliport',19.61778,80.36296,NULL,false,false,'ourairports','IN-MM'),
('IN-0409','IN-0409',NULL,'Konsari - Lloyds Metals and Energy Helipad','Konsari , Gadchiroli','heliport',19.77342,79.81614,NULL,false,false,'ourairports','IN-MM'),
('IN-0410','VIDT','DPP','Datia Airport','Datia','airstrip',25.64997,78.50317,NULL,false,false,'ourairports','IN-MP'),
('IN-0411','IN-0411',NULL,'Jawai Helipad','Sumerpur','heliport',25.13929,73.09421,NULL,false,false,'ourairports','IN-RJ'),
('IN-0412','IN-0412',NULL,'Jaisalmer Indira Helipad','Jaisalmer','heliport',26.92293,70.93908,NULL,false,false,'ourairports','IN-RJ'),
('IN-0413','IN-0413',NULL,'KP Annex Helipad','Koregaon Park, Pune','heliport',18.53776,73.92037,NULL,false,false,'ourairports','IN-MM'),
('IN-JGB','VEJR','JGB','Jagdalpur Airport','Jagdalpur','airstrip',19.07430,82.03680,NULL,false,false,'ourairports','IN-CT'),
('IN-RJI','IN-RJI','RJI','Rajouri Airport','Rajouri','airstrip',33.37790,74.31520,NULL,false,false,'ourairports','IN-JK'),
('IN-VA38','VA38',NULL,'Sirohi Airport',NULL,'airstrip',24.89510,72.84590,5780,false,false,'ourairports','IN-RJ'),
('IN-VA51','IN-VA51',NULL,'Banswara Airport',NULL,'airstrip',23.58926,74.31405,4135,false,false,'ourairports','IN-RJ'),
('OMN','OMN',NULL,'Osmanabad Airport','Osmanabad','airstrip',18.28100,76.05740,NULL,false,false,'ourairports','IN-MM'),
('VA1B','VA1B',NULL,'Chanda Airport',NULL,'airstrip',19.99470,79.22250,3128,false,false,'ourairports','IN-MM'),
('VA1C','VA1C',NULL,'Birlagram Airport',NULL,'airstrip',23.44690,75.42030,4887,false,false,'ourairports','IN-MP'),
('VA1D','VA1D',NULL,'Muirpur Airport',NULL,'airstrip',24.12520,83.04060,4665,false,false,'ourairports','IN-UP'),
('VA1E','VA1E',NULL,'Bhilai Airport',NULL,'airstrip',21.29420,81.37950,3900,false,false,'ourairports','IN-CT'),
('VA1F','VA1F',NULL,'Sidhi Airstrip','Sidhi','heliport',24.40230,81.81480,3540,false,false,'ourairports','IN-MP'),
('VA1G','VERW','REW','Rewa Airport, Chorhata, REWA','Rewa','airport',24.50340,81.22030,5905,true,false,'ourairports','IN-MP'),
('VA1H','VA1H',NULL,'Ondwa Airport',NULL,'airstrip',25.14150,74.61150,3895,false,false,'ourairports','IN-RJ'),
('VA1J','VA1J',NULL,'Dhana Airport',NULL,'airstrip',23.75360,78.85580,3260,false,false,'ourairports','IN-MP'),
('VA1K','VANY',NULL,'Naliya Air Force Station','Naliya','airstrip',23.22230,68.89130,9000,false,false,'ourairports','IN-GJ'),
('VA1L','VA1L',NULL,'Amla Airport','Amla','airstrip',21.92640,78.11360,2279,false,false,'ourairports','IN-MP'),
('VA1M','VA1M',NULL,'Karad Airport',NULL,'airstrip',17.28590,74.15810,4200,false,false,'ourairports','IN-MM'),
('VA1N','VA1N',NULL,'Nimach Airport',NULL,'airstrip',24.43080,74.86780,3610,false,false,'ourairports','IN-MP'),
('VA1O','VA1O',NULL,'Burhar Airport',NULL,'airstrip',23.23520,81.50370,3670,false,false,'ourairports','IN-MP'),
('VA1P','VADU','DIU','Diu Airport','Diu','airstrip',20.71419,70.92185,5980,false,false,'ourairports','IN-DH'),
('VA2A','VA2A',NULL,'Phalodi Airport',NULL,'airstrip',27.11290,72.38900,3565,false,false,'ourairports','IN-RJ'),
('VA2B','VA2B',NULL,'Dr. Bhimrao Ambedkar Airstrip','Meerut','airstrip',28.90493,77.67752,5124,false,false,'ourairports','IN-UP'),
('VA2C','VAGD','GDB','Gondia Airport','Gondia','airport',21.52682,80.29035,7500,true,false,'ourairports','IN-MM'),
('VA2D','VA2D',NULL,'Ratlam Airport',NULL,'airstrip',23.38140,75.02560,3753,false,false,'ourairports','IN-MP'),
('VAAH','VAAH','AMD','Sardar Vallabh Patel International Airport','Ahmedabad','airport',23.07720,72.63470,11499,true,false,'ourairports','IN-GJ'),
('VAAK','VAAK','AKD','Akola Airport','Akola','airport',20.69893,77.05688,4600,true,false,'ourairports','IN-MM'),
('VAAU','VAAU','IXU','Aurangabad Airport','Aurangabad','airport',19.86287,75.39631,9314,true,false,'ourairports','IN-MM'),
('VABB','VABB','BOM','Chhatrapati Shivaji Maharaj International Airport','Mumbai','airport',19.08870,72.86790,11511,true,false,'ourairports','IN-MM'),
('VABJ','VABJ','BHJ','Bhuj Airport','Bhuj','airport',23.28780,69.67020,8205,true,false,'ourairports','IN-GJ'),
('VABM','VOBM','IXG','Belagavi Airport','Belgaum','airport',15.85930,74.61830,7546,true,false,'ourairports','IN-KA'),
('VABO','VABO','BDQ','Vadodara International Airport','Vadodara','airport',22.33620,73.22630,8100,true,false,'ourairports','IN-GJ'),
('VABP','VABP','BHO','Raja Bhoj International Airport','Bhopal','airport',23.28750,77.33740,9022,true,false,'ourairports','IN-MP'),
('VABV','VABV','BHU','Bhavnagar Airport','Bhavnagar','airport',21.75220,72.18520,6300,true,false,'ourairports','IN-GJ'),
('VADN','VADN','NMB','Daman Airport','Daman','airport',20.43440,72.84320,5909,true,false,'ourairports','IN-DH'),
('VADS','VADS',NULL,'Deesa Airport','Deesa','airstrip',24.26790,72.20440,3300,false,false,'ourairports','IN-GJ'),
('VAGN','VAGN','GUX','Guna Airport',NULL,'airstrip',24.65470,77.34730,3000,false,false,'ourairports','IN-MP'),
('VAHB','VOHB','HBX','Hubballi Airport','Hubballi','airport',15.36108,75.08210,5479,true,false,'ourairports','IN-KA'),
('VAHS','VAHS','HSR','Rajkot International Airport','Rajkot','airport',22.37882,71.03939,9974,true,false,'ourairports','IN-GJ'),
('VAID','VAID','IDR','Devi Ahilya Bai Holkar International Airport','Indore','airport',22.72140,75.80051,9035,true,false,'ourairports','IN-MP'),
('VAJB','VAJB','JLR','Jabalpur Airport','Jabalpur','airport',23.17780,80.05200,9022,true,false,'ourairports','IN-MP'),
('VAJJ','VAJJ',NULL,'Juhu Aerodrome','Mumbai','airstrip',19.09810,72.83420,3750,false,false,'ourairports','IN-MM'),
('VAJL','VAJL','JLG','Jalgaon Airport','Jalgaon','airstrip',20.96268,75.62749,5577,false,false,'ourairports','IN-MM'),
('VAJM','VAJM','JGA','Jamnagar Airport','Jamnagar','airport',22.46550,70.01260,8242,true,false,'ourairports','IN-GJ'),
('VAKE','VAKE','IXY','Kandla Airport','Kandla','airport',23.11270,70.10030,4997,true,false,'ourairports','IN-GJ'),
('VAKJ','VEKO','HJR','Khajuraho Airport','Khajuraho','airport',24.81720,79.91860,7460,true,false,'ourairports','IN-MP'),
('VAKP','VAKP','KLH','Kolhapur Airport','Kolhapur','airport',16.66470,74.28940,6332,true,false,'ourairports','IN-MM'),
('VAKS','VAKS','IXK','Keshod Airport','Keshod','airport',21.31710,70.27040,4500,true,false,'ourairports','IN-GJ'),
('VALT','VALT','LTU','Murod Kond Airport','Latur','airport',18.41150,76.46470,7546,true,false,'ourairports','IN-MM'),
('VAMA','VAMA',NULL,'Mundra Airport','Mundra','airstrip',22.83479,69.76541,NULL,false,false,'ourairports','IN-GJ'),
('VAND','VAND','NDC','Nanded Airport','Nanded','airport',19.18330,77.31670,7546,true,false,'ourairports','IN-MM'),
('VANP','VANP','NAG','Dr. Babasaheb Ambedkar International Airport','Nagpur','airport',21.09220,79.04720,10500,true,false,'ourairports','IN-MM'),
('VAOZ','VAOZ','ISK','Nashik International Airport','Nashik','airport',20.11910,73.91290,9843,true,false,'ourairports','IN-MM'),
('VAPO','VAPO','PNQ','Pune International Airport','Pune','airport',18.58210,73.91970,10000,true,false,'ourairports','IN-MM'),
('VAPR','VAPR','PBD','Porbandar Airport','Porbandar','airport',21.64952,69.65641,4500,true,false,'ourairports','IN-GJ'),
('VARG','VARG','RTC','Ratnagiri Airport',NULL,'airport',17.01360,73.32780,6890,true,false,'ourairports','IN-MM'),
('VARK','VARK','RAJ','Rajkot Airport','Rajkot','airport',22.30920,70.77950,6040,true,false,'ourairports','IN-GJ'),
('VARP','VERP','RPR','Swami Vivekananda Airport','Raipur','airport',21.18040,81.73880,6414,true,false,'ourairports','IN-CT'),
('VASD','VASD','SAG','Shirdi International Airport','Kakadi','airport',19.68921,74.37365,8202,true,false,'ourairports','IN-MM'),
('VASL','VASL','SSE','Solapur Airport','Solapur','airport',17.62800,75.93480,6591,true,false,'ourairports','IN-MM'),
('VASU','VASU','STV','Surat International Airport','Surat','airport',21.11553,72.74325,9530,true,false,'ourairports','IN-GJ'),
('VAUD','VAUD','UDR','Maharana Pratap Airport','Udaipur','airport',24.61770,73.89610,7484,true,false,'ourairports','IN-RJ'),
('VE23','VE23',NULL,'Burnpur Airport',NULL,'airstrip',23.63150,86.97550,4010,false,false,'ourairports','IN-WB'),
('VE24','VE24',NULL,'Sookerating (Doomdooma) Airport','Sokriting T.E.','airstrip',27.55290,95.57060,6595,false,false,'ourairports','IN-AS'),
('VE36','VE36',NULL,'Nuagaon Airport',NULL,'airstrip',20.51170,83.44810,4200,false,false,'ourairports','IN-OR'),
('VE41','VE41',NULL,'Giridih Airport',NULL,'airstrip',24.20190,86.28980,3015,false,false,'ourairports','IN-BR'),
('VE54','VE54',NULL,'Daltonganj Airport',NULL,'airstrip',24.01930,84.09510,3000,false,false,'ourairports','IN-BR'),
('VE62','VE62',NULL,'Cuttack Airport / Charbatia Air Force Station','Bandalo','airstrip',20.54960,85.88630,9000,false,false,'ourairports','IN-OR'),
('VE67','VE67',NULL,'Mechuka Advanced Landing Ground','Kargong','airstrip',28.60246,94.12614,4395,false,false,'ourairports','IN-AR'),
('VE85','VE85',NULL,'Bentayan Airport','Ujjain','airstrip',23.09510,75.88530,3491,false,false,'ourairports','IN-MP'),
('VE91','VE91',NULL,'Vijaynagar Advanced Landing Ground',NULL,'airstrip',27.19360,97.00370,3980,false,false,'ourairports','IN-AR'),
('VE96','VE96',NULL,'Thuniabhand Airport',NULL,'airstrip',22.00160,78.91720,3785,false,false,'ourairports','IN-MP'),
('VEAH','VEAH','AZH','Azamgarh Airport','Azamgarh','airstrip',26.15333,83.11833,NULL,false,false,'ourairports','IN-UP'),
('VEAN','VEAN','IXV','Along Airport',NULL,'airport',28.17530,94.80200,3675,true,false,'ourairports','IN-AR'),
('VEAT','VEAT','IXA','Agartala - Maharaja Bir Bikram Airport','Agartala','airport',23.88700,91.24040,7500,true,false,'ourairports','IN-TR'),
('VEAZ','VEAZ',NULL,'Tuirial Airfield','Aizawl','airstrip',23.74621,92.80285,3755,false,false,'ourairports','IN-MZ'),
('VEBA','VEBA',NULL,'Behala Airport','Kolkata','airstrip',22.50423,88.29343,2830,false,false,'ourairports','IN-WB'),
('VEBD','VEBD','IXB','Bagdogra Airport','Siliguri','airport',26.68120,88.32860,9035,true,false,'ourairports','IN-WB'),
('VEBG','VEBG','RGH','Balurghat Airport','Balurghat','airstrip',25.26170,88.79560,4906,false,false,'ourairports','IN-WB'),
('VEBI','VEBI','SHL','Shillong Airport','Shillong','airport',25.70360,91.97870,6000,true,false,'ourairports','IN-ML'),
('VEBK','VEBK',NULL,'Bokaro Airport',NULL,'airstrip',23.64350,86.14890,5300,false,false,'ourairports','IN-BR'),
('VEBM','VEBP',NULL,'Berhampur Rangeilunda Airport','Berhampur (Brahmapur)','airstrip',19.29750,84.87694,NULL,false,false,'ourairports','IN-OR'),
('VEBN','VEBN','VNS','Lal Bahadur Shastri International Airport','Varanasi','airport',25.45217,82.86255,9006,true,false,'ourairports','IN-UP'),
('VEBS','VEBS','BBI','Biju Patnaik International Airport','Bhubaneswar','airport',20.25102,85.81475,9003,true,false,'ourairports','IN-OR'),
('VEBU','VEBU','PAB','Bilaspur Airport','Bilaspur','airport',21.98840,82.11100,5035,true,false,'ourairports','IN-CT'),
('VECA','VECA',NULL,'Chabua Air Force Station','Chabua','airstrip',27.46220,95.11770,9003,false,false,'ourairports','IN-AS'),
('VECC','VECC','CCU','Netaji Subhash Chandra Bose International Airport','Kolkata','airport',22.65401,88.44765,11919,true,false,'ourairports','IN-WB'),
('VECK','VECK',NULL,'Chakulia Airport',NULL,'airstrip',22.46363,86.70522,NULL,false,false,'ourairports','IN-JH'),
('VECO','VECO','COH','Cooch Behar Airport','Cooch Behar','airstrip',26.33050,89.46720,3500,false,false,'ourairports','IN-WB'),
('VECT','VECT','CWK','Chitrakoot Airport','Chitrakoot','airstrip',25.16769,80.93580,NULL,false,false,'ourairports','IN-UP'),
('VEDB','VEDB','DBD','Dhanbad Airport',NULL,'airport',23.83400,86.42530,3728,true,false,'ourairports','IN-BR'),
('VEDG','VEDG','RDP','Kazi Nazrul Islam Airport','Durgapur','airport',23.62250,87.24300,9186,true,false,'ourairports','IN-WB'),
('VEDH','VEDH','DBR','Darbhanga Airport','Darbhanga','airport',26.19280,85.91690,9000,true,false,'ourairports','IN-BR'),
('VEDO','VEDO','DGH','Deoghar Airport','Deoghar','airstrip',24.44684,86.70495,2398,false,false,'ourairports','IN-JH'),
('VEDX','VEDX',NULL,'Kharagpur Airport / Kalaikunda Air Force Station','Doarkhol','airstrip',22.33950,87.21450,9000,false,false,'ourairports','IN-WB'),
('VEDZ','VEDZ','DEP','Daporijo Airport','Daporijo','airstrip',27.98550,94.22280,3030,false,false,'ourairports','IN-AR'),
('VEGK','VEGK','GOP','Gorakhpur Airport','Gorakhpur','airport',26.73970,83.44970,9000,true,false,'ourairports','IN-UP'),
('VEGT','VEGT','GAU','Lokpriya Gopinath Bordoloi International Airport','Guwahati','airport',26.10665,91.58523,9000,true,false,'ourairports','IN-AS'),
('VEGY','VEGY','GAY','Gaya Airport','Gaya','airport',24.74430,84.95120,7500,true,false,'ourairports','IN-BR'),
('VEHK','VEHK',NULL,'Hirakud Airport','Sambalpur','airstrip',21.58020,84.00570,4185,false,false,'ourairports','IN-OR'),
('VEHX','VEHX',NULL,'Hashimara Air Force Station','Jalpaiguri','airport',26.69830,89.36910,9000,true,false,'ourairports','IN-WB'),
('VEIM','VEIM','IMF','Bir Tikendrajit International Airport','Imphal','airport',24.76000,93.89670,9009,true,false,'ourairports','IN-MN'),
('VEJH','VEJH','JRG','Jharsuguda Airport',NULL,'airstrip',21.91350,84.05040,7844,false,false,'ourairports','IN-OR'),
('VEJP','VEJP','PYB','Jeypore Airport','Jeypore','airstrip',18.87955,82.55248,3937,false,false,'ourairports','IN-OR'),
('VEJS','VEJS','IXW','Sonari Airport','Jamshedpur','airport',22.81371,86.16898,4010,true,false,'ourairports','IN-JH'),
('VEJT','VEJT','JRH','Jorhat Airport','Jorhat','airport',26.73046,94.17542,9000,true,false,'ourairports','IN-AS'),
('VEKG','VEKG',NULL,'Kishanganj Airport','Kishanganj','airstrip',26.07584,87.93965,NULL,false,false,'ourairports','IN-BR'),
('VEKH','VEKH',NULL,'Katihar Heliport',NULL,'heliport',25.61460,87.55538,NULL,false,false,'ourairports','IN-BR'),
('VEKI','VEKI','KBK','Kushinagar International Airport','Kushinagar','airport',26.77653,83.88921,10500,true,false,'ourairports','IN-UP'),
('VEKJ','VEKJ',NULL,'Kendujhar Airport','Gopinathapur','airstrip',21.69667,85.58167,NULL,false,false,'ourairports','IN-OR'),
('VEKM','VEKM','IXQ','Kamalpur Airport','Manik Bhandar','airstrip',24.13433,91.81077,4500,false,false,'ourairports','IN-TR'),
('VEKR','VEKR','IXH','Kailashahar Airport','Kailashahar','airport',24.30866,92.00768,3300,true,false,'ourairports','IN-TR'),
('VEKU','VEKU','IXS','Silchar Airport','Silchar','airport',24.91290,92.97870,5993,true,false,'ourairports','IN-AS'),
('VEKW','VEKW','IXN','Khowai Airport','Khowai','airstrip',24.06190,91.60390,3000,false,false,'ourairports','IN-TR'),
('VELP','VELP','AJL','Lengpui Airport','Aizawl (Lengpui)','airport',23.84060,92.61970,8202,true,false,'ourairports','IN-MZ'),
('VELR','VELR','IXI','Lilabari North Lakhimpur Airport','Lilabari','airport',27.29568,94.09727,7500,true,false,'ourairports','IN-AS'),
('VEMH','VEMH','LDA','Malda Airport','Malda','airstrip',25.01018,88.12692,3600,false,false,'ourairports','IN-WB'),
('VEMN','VEMN','DIB','Dibrugarh Airport','Dibrugarh','airport',27.48390,95.01690,6000,true,false,'ourairports','IN-AS'),
('VEMR','VEMR','DMU','Dimapur Airport','Dimapur','airport',25.88390,93.77110,7513,true,false,'ourairports','IN-NL'),
('VEMZ','VEMZ','MZU','Muzaffarpur Airport','Muzaffarpur','airport',26.11910,85.31370,3990,true,false,'ourairports','IN-BR'),
('VENP','VENP',NULL,'Nawapara Airport','Nawapara','airstrip',20.87000,82.51960,3380,false,false,'ourairports','IN-OR'),
('VEPG','VEPG','IXT','Pasighat Airport','Pasighat','airstrip',28.06479,95.33695,3300,false,false,'ourairports','IN-AR'),
('VEPH','VEPH',NULL,'Panagarh Air Force Station',NULL,'airport',23.47430,87.42750,9000,true,false,'ourairports','IN-WB'),
('VEPI','VEPI',NULL,'Barrackpore Air Force Station','Barrackpore','airstrip',22.78100,88.35920,6116,false,false,'ourairports','IN-WB'),
('VEPT','VEPT','PAT','Jay Prakash Narayan Airport','Patna','airport',25.59130,85.08800,6410,true,false,'ourairports','IN-BR'),
('VEPU','VEPU',NULL,'Purnea Airport',NULL,'airstrip',25.75960,87.41000,8700,false,false,'ourairports','IN-BR'),
('VERC','VERC','IXR','Birsa Munda Airport','Ranchi','airport',23.31430,85.32170,8855,true,false,'ourairports','IN-JH'),
('VERK','VERK','RRK','Rourkela Airport','Rourkela','airport',22.25657,84.81519,5987,true,false,'ourairports','IN-OR'),
('VERL','VERL',NULL,'Raxaul Airport',NULL,'airstrip',26.96670,84.83330,NULL,false,false,'ourairports','IN-BR'),
('VERU','VERU','RUP','Rupsi Airport','Rupsi','airstrip',26.14187,89.90789,NULL,false,false,'ourairports','IN-AS'),
('VETJ','VETJ','TEI','Tezu Airport','Tezu','airstrip',27.94120,96.13440,4500,false,false,'ourairports','IN-AR'),
('VETZ','VETZ','TEZ','Tezpur Airport',NULL,'airport',26.70910,92.78470,9010,true,false,'ourairports','IN-AS'),
('VEUK','VEUK','UKE','Utkela Airport','Bhawanipatna','airport',20.09778,83.18333,3000,true,false,'ourairports','IN-OR'),
('VEVZ','VOVZ',NULL,'INS Dega Airport (visakhapatnam international airport)','Visakhapatnam','airport',17.72351,83.22773,10007,true,false,'ourairports','IN-AP'),
('VEZO','VEZO','ZER','Ziro Airport','Ziro','airport',27.58830,93.82810,4010,true,false,'ourairports','IN-AR'),
('VI00','VI00',NULL,'Saifai Airport','Barauli Khurd','airstrip',26.92020,79.06277,8202,false,false,'ourairports','IN-UP'),
('VI20','VINL',NULL,'Narnaul Airport',NULL,'airstrip',28.07710,76.20500,3480,false,false,'ourairports','IN-HR'),
('VI40','VI40',NULL,'Karnal Airport','Niawal','airstrip',29.71466,77.03744,3000,false,false,'ourairports','IN-HR'),
('VI43','VI43',NULL,'Suratgarh New Airport',NULL,'airstrip',29.38780,73.90390,8990,false,false,'ourairports','IN-RJ'),
('VI57','VI57',NULL,'Thoise Airport','Nubra','airstrip',34.65260,77.37580,10000,false,false,'ourairports','IN-LA'),
('VI65','VI65',NULL,'Kargil Airport','Kargil','airstrip',34.52430,76.15590,6004,false,false,'ourairports','IN-LA'),
('VI66','VI66',NULL,'Fukche Advanced Landing Ground','Koyul','airstrip',32.93740,79.21320,9002,false,false,'ourairports','IN-LA'),
('VI69','VI69',NULL,'Jhunjhunu Airport',NULL,'airstrip',28.10670,75.37560,4567,false,false,'ourairports','IN-RJ'),
('VI70','VI70',NULL,'Pilani New Airport',NULL,'airstrip',28.34880,75.59370,3825,false,false,'ourairports','IN-RJ'),
('VI71','VI71',NULL,'Pinjore Airfield and Flying Club','Gannan','airstrip',30.82457,76.88365,3068,false,false,'ourairports','IN-HR'),
('VI73','VI73',NULL,'Nagaur Airport',NULL,'airstrip',27.20830,73.71140,3853,false,false,'ourairports','IN-RJ'),
('VI75','VI75',NULL,'IIT Kanpur Airport','Kanpur','airstrip',26.52040,80.23290,2880,false,false,'ourairports','IN-UP'),
('VI76','VI76',NULL,'Band Tal Airport',NULL,'airstrip',26.00010,78.26180,4027,false,false,'ourairports','IN-MP'),
('VI82','VI82',NULL,'Maa Ganga Airport Uttarkashi','Chinyalisour','airstrip',30.58258,78.32316,3285,false,false,'ourairports','IN-UT'),
('VI88','VI88',NULL,'Beas Airport','Bhaini','airstrip',31.56000,75.34130,4010,false,false,'ourairports','IN-PB'),
('VI90','VI90',NULL,'Akbarpur Mahamaya Rajkiya Airport','Akbarpur','airstrip',26.44760,82.56820,4260,false,false,'ourairports','IN-UP'),
('VIAG','VIAG','AGR','Agra Airport / Agra Air Force Station','Agra','airport',27.15798,77.96103,9000,true,false,'ourairports','IN-UP'),
('VIAH','VIAH','HRH','Aligarh Airport','Aligarh','airstrip',27.86144,78.14540,4882,false,false,'ourairports','IN-UP'),
('VIAL','VEAB','IXD','Prayagraj Airport','Allahabad','airport',25.44010,81.73390,8400,true,false,'ourairports','IN-UP'),
('VIAM','VIAM',NULL,'Ambala Air Force Station','Ambala','airport',30.36810,76.81670,9224,true,false,'ourairports','IN-HR'),
('VIAR','VIAR','ATQ','Sri Guru Ram Das Ji International Airport','Amritsar','airport',31.70960,74.79730,12000,true,false,'ourairports','IN-PB'),
('VIAW','VIAW',NULL,'Awantipura Air Force Station','Awantipura','airstrip',33.87660,74.97570,10500,false,false,'ourairports','IN-JK'),
('VIAX','VIAX','AIP','Adampur Airport','Adampur','airstrip',31.43380,75.75880,9039,false,false,'ourairports','IN-PB'),
('VIBK','VIBK','BKB','Nal Airport','Bikaner','airport',28.07060,73.20720,8960,true,false,'ourairports','IN-RJ'),
('VIBL','VIBL',NULL,'Bakshi Ka Talab Air Force Station','Lucknow','airstrip',26.98830,80.89310,8990,false,false,'ourairports','IN-UP'),
('VIBR','VIBR','KUU','Kullu Manali Airport','Bhuntar','airport',31.87670,77.15440,3690,true,false,'ourairports','IN-HP'),
('VIBT','VIBT','BUP','Bhatinda Air Force Station',NULL,'airport',30.27010,74.75580,9200,true,false,'ourairports','IN-PB'),
('VIBW','VIBW',NULL,'Bhiwani Airport','Bhiwani','airstrip',28.83700,76.17910,4200,false,false,'ourairports','IN-HR'),
('VIBY','VIBY','BEK','Bareilly Air Force Station','Bareilly','airport',28.42210,79.45080,9000,true,false,'ourairports','IN-UP'),
('VICG','VICG','IXC','Shaheed Bhagat Singh International Airport','Chandigarh','airport',30.67350,76.78850,12467,true,false,'ourairports','IN-CH'),
('VICX','VECX','KNU','Kanpur Airport','Kanpur','airport',26.40430,80.41010,9000,true,false,'ourairports','IN-UP'),
('VIDD','VIDD',NULL,'Safdarjung Airport','New Delhi','airport',28.58545,77.20356,4520,true,false,'ourairports','IN-DL'),
('VIDF','VIPG',NULL,'Pithoragarh Airport','Pithoragarh','airstrip',29.59360,80.23920,4335,false,false,'ourairports','IN-UT'),
('VIDN','VIDN','DED','Dehradun Jolly Grant Airport','Dehradun (Jauligrant)','airport',30.18924,78.17665,7000,true,false,'ourairports','IN-UT'),
('VIDP','VIDP','DEL','Indira Gandhi International Airport','New Delhi','airport',28.55563,77.09519,14534,true,false,'ourairports','IN-DL'),
('VIDX','VIDX','HDO','Hindon Airport / Hindon Air Force Station','Ghaziabad','airstrip',28.70770,77.35890,9000,false,false,'ourairports','IN-UP'),
('VIGG','VIGG','DHM','Kangra Airport','Kangra','airport',32.16490,76.26302,4620,true,false,'ourairports','IN-HP'),
('VIGR','VIGR','GWL','Gwalior Airport','Gwalior','airport',26.29330,78.22780,9000,true,false,'ourairports','IN-MP'),
('VIHR','VIHR','HSS','Maharaja Agrasen International Airport','Hisar','airport',29.18606,75.74142,10236,true,false,'ourairports','IN-HR'),
('VIHX','VIHX','HWR','Halwara International Airport','Halwara','airport',30.74850,75.62980,10007,true,false,'ourairports','IN-PB'),
('VIJN','VIJN',NULL,'Jhansi Airport',NULL,'airstrip',25.49120,78.55840,3630,false,false,'ourairports','IN-UP'),
('VIJO','VIJO','JDH','Jodhpur Airport','Jodhpur','airport',26.25110,73.04890,9005,true,false,'ourairports','IN-RJ'),
('VIJP','VIJP','JAI','Jaipur International Airport','Jaipur','airport',26.82420,75.81220,9177,true,false,'ourairports','IN-RJ'),
('VIJR','VIJR','JSA','Jaisalmer Airport',NULL,'airport',26.88870,70.86500,9000,true,false,'ourairports','IN-RJ'),
('VIJU','VIJU','IXJ','Jammu Airport','Jammu','airport',32.68885,74.83815,6700,true,false,'ourairports','IN-JK'),
('VIKA','VIKA',NULL,'Kanpur Civil Airport (Old)','Kanpur','airstrip',26.44086,80.36503,3685,false,false,'ourairports','IN-UP'),
('VIKG','VIKG','KQH','Kishangarh Airport Ajmer','Ajmer (Kishangarh)','airport',26.59101,74.81296,7060,true,false,'ourairports','IN-RJ'),
('VIKO','VIKO','KTU','Kota Airport','Kota','airport',25.16020,75.84560,4078,true,false,'ourairports','IN-RJ'),
('VILD','VILD','LUH','Ludhiana Airport',NULL,'airport',30.85470,75.95260,4800,true,false,'ourairports','IN-PB'),
('VILH','VILH','IXL','Leh Kushok Bakula Rimpochee Airport','Leh','airport',34.13590,77.54650,9040,true,false,'ourairports','IN-LA'),
('VILK','VILK','LKO','Chaudhary Charan Singh International Airport','Lucknow','airport',26.76060,80.88930,8996,true,false,'ourairports','IN-UP'),
('VILP','VILP',NULL,'Lalitpur Airport','Lalitpur','airstrip',24.71700,78.41700,NULL,false,false,'ourairports','IN-UP'),
('VIMB','VIMB','MZS','Moradabad Airport','Moradabad','airport',28.81746,78.92187,NULL,true,false,'ourairports','IN-UP'),
('VIPK','VIPK','IXP','Pathankot Airport','Pathankot','airport',32.23361,75.63444,8970,true,false,'ourairports','IN-PB'),
('VIPL','VIPL',NULL,'Patiala Airport',NULL,'airstrip',30.31480,76.36450,3830,false,false,'ourairports','IN-PB'),
('VIPT','VIPT','PGH','Pantnagar Airport','Pantnagar','airport',29.03340,79.47370,4500,true,false,'ourairports','IN-UP'),
('VIPX','VIPX',NULL,'Phalodi Air Force Station',NULL,'airstrip',27.10487,72.21289,NULL,false,false,'ourairports','IN-RJ'),
('VIRB','VERB',NULL,'Fursatganj Airport','Tarauna','airstrip',26.24908,81.38130,6069,false,false,'ourairports','IN-UP'),
('VISA','VISA',NULL,'Sirsa Air Force Station',NULL,'airport',29.56060,75.00610,8987,true,false,'ourairports','IN-HR'),
('VISM','VISM','SLV','Shimla Airport','Jubbarhatti','airstrip',31.08180,77.06800,4035,false,false,'ourairports','IN-HP'),
('VISP','VISP','SWN','Sarsawa Air Force Station','Sherpur Naqeebpur','airstrip',29.99430,77.42456,9000,false,false,'ourairports','IN-UP'),
('VISR','VISR','SXR','Srinagar International Airport','Srinagar','airport',33.98710,74.77420,12090,true,false,'ourairports','IN-JK'),
('VIST','VEST','TNI','Satna Airport',NULL,'airstrip',24.56262,80.85293,6093,false,false,'ourairports','IN-MP'),
('VISV','VISV','VSV','Shravasti Airport','Shravasti','airstrip',27.49973,82.03293,5019,false,false,'ourairports','IN-UP'),
('VIUT','VIUT',NULL,'Uttarlai Airport',NULL,'airstrip',25.81300,71.48230,9002,false,false,'ourairports','IN-RJ'),
('VIUX','VIUX',NULL,'Udhampur Air Force Station','Udhampur','airport',32.90215,75.15571,9000,true,false,'ourairports','IN-JK'),
('VO26','VO26',NULL,'Kovilpatti Airport','Nallatinputhur','airstrip',9.15389,77.82120,3967,false,false,'ourairports','IN-TN'),
('VO52','VO52',NULL,'Harihar Airport','Harihar','airstrip',14.53453,75.78688,4893,false,false,'ourairports','IN-KA'),
('VO94','VOBX',NULL,'Campbell Bay Airport / INS Baaz','Campbell Bay','airport',7.01304,93.92280,3445,true,false,'ourairports','IN-AN'),
('VO95','VO95',NULL,'Hosur Airport',NULL,'airstrip',12.66130,77.76720,7200,false,false,'ourairports','IN-TN'),
('VOAR','VOAR',NULL,'INS Rajali / Arakkonam Naval Air Station','Arakkonam','airstrip',13.07120,79.69120,13460,false,false,'ourairports','IN-TN'),
('VOAT','VOAT','AGX','Agatti Airport','Agatti','airport',10.82370,72.17600,4235,true,false,'ourairports','IN-LD'),
('VOBG','VOBG',NULL,'HAL Airport','Bangalore','airport',12.95000,77.66820,10850,true,false,'ourairports','IN-KA'),
('VOBI','VOBI','BEP','Bellary Airport','Bellary','airport',15.16280,76.88280,3630,true,false,'ourairports','IN-KA'),
('VOBL','VOBL','BLR','Kempegowda International Airport Bengaluru','Bengaluru','airport',13.19790,77.70630,13123,true,false,'ourairports','IN-KA'),
('VOBR','VOBR','IXX','Bidar Airport / Bidar Air Force Station','Bidar','airport',17.90810,77.48710,6955,true,false,'ourairports','IN-KA'),
('VOBZ','VOBZ','VGA','Vijayawada International Airport','Vijayawada','airport',16.53001,80.80489,11023,true,false,'ourairports','IN-AP'),
('VOCB','VOCB','CJB','Coimbatore International Airport','Coimbatore','airport',11.03000,77.04340,8480,true,false,'ourairports','IN-TN'),
('VOCC','VOCC',NULL,'INS Garuda / Willingdon Island Naval Air Station','Kochi','airstrip',9.94606,76.27195,5960,false,false,'ourairports','IN-KL'),
('VOCI','VOCI','COK','Cochin International Airport','Kochi','airport',10.15105,76.40084,11155,true,false,'ourairports','IN-KL'),
('VOCL','VOCL','CCJ','Calicut International Airport','Calicut','airport',11.13600,75.95515,9383,true,false,'ourairports','IN-KL'),
('VOCP','VOCP','CDP','Kadapa Airport','Kadapa','airport',14.51315,78.76918,6562,true,false,'ourairports','IN-AP'),
('VOCX','VOCX','CBD','Car Nicobar Air Force Base','IAF Camp','airport',9.15306,92.81927,8914,true,false,'ourairports','IN-AN'),
('VODG','VODG',NULL,'Dundigul Air Force Academy','Hyderabad','airport',17.62720,78.40340,8250,true,false,'ourairports','IN-TG'),
('VOGA','VOGA','GOX','Manohar International Airport','Mopa','airport',15.74426,73.86062,11483,true,false,'ourairports','IN-GA'),
('VOGB','VOGB','GBI','Kalaburagi Airport','Kalaburagi','airstrip',17.30815,76.96525,10417,false,false,'ourairports','IN-KA'),
('VOGO','VOGO','GOI','Goa Dabolim International Airport','Vasco da Gama','airport',15.38006,73.83333,11345,true,false,'ourairports','IN-GA'),
('VOHK','VOHK',NULL,'Hakimpet Airport','Secunderabad','airstrip',17.55350,78.52490,6873,false,false,'ourairports','IN-TG'),
('VOHS','VOHS','HYD','Rajiv Gandhi International Airport','Hyderabad','airport',17.23132,78.42986,13976,true,false,'ourairports','IN-TG'),
('VOHY','VOHY','BPM','Begumpet Airport','Hyderabad','airport',17.45310,78.46760,10600,true,false,'ourairports','IN-TG'),
('VOJV','VOJV','VDY','Jindal Vijaynagar Airport','Toranagallu','airstrip',15.17592,76.63303,5049,false,false,'ourairports','IN-KA'),
('VOKN','VOKN','CNN','Kannur International Airport','Kannur','airport',11.91634,75.54498,10007,true,false,'ourairports','IN-KL'),
('VOKP','VOKP',NULL,'Baldota Koppal Aerodrome','Basapur','airstrip',15.35948,76.21941,6000,false,false,'ourairports','IN-KA'),
('VOKU','VOKU','KJB','Kurnool Airport','Orvakal','airport',15.71629,78.16923,6562,true,false,'ourairports','IN-AP'),
('VOMD','VOMD','IXM','Madurai Airport','Madurai','airport',9.83451,78.09340,5990,true,false,'ourairports','IN-TN'),
('VOML','VOML','IXE','Mangaluru International Airport','Mangaluru','airport',12.95471,74.88681,8035,true,false,'ourairports','IN-KA'),
('VOMM','VOMM','MAA','Chennai International Airport','Chennai','airport',12.99001,80.16930,12011,true,false,'ourairports','IN-TN'),
('VOMY','VOMY','MYQ','Mysore Airport','Mysore','airport',12.22975,76.65368,5709,true,false,'ourairports','IN-KA'),
('VONS','VONS',NULL,'Nagarjuna Sagar Airport','Nagarjuna Sagar','airstrip',16.54157,79.31650,5050,false,false,'ourairports','IN-AP'),
('VONV','VONV','NVY','Neyveli Airport','Neyveli','airstrip',11.61296,79.52738,NULL,false,false,'ourairports','IN-TN'),
('VOPB','VOPB','IXZ','Veer Savarkar International Airport / INS Utkrosh','Port Blair','airport',11.64019,92.72902,10795,true,false,'ourairports','IN-AN'),
('VOPC','VOPC','PNY','Pondicherry Airport','Puducherry (Pondicherry)','airport',11.96800,79.81200,4921,true,false,'ourairports','IN-PY'),
('VOPN','VOPN','PUT','Sri Sathya Sai Airport','Puttaparthi','airport',14.14930,77.79110,7315,true,false,'ourairports','IN-AP'),
('VORG','VORG','RMD','Basanth Nagar Airport','Ramagundam','airstrip',18.70100,79.39230,NULL,false,false,'ourairports','IN-TG'),
('VORM','VORM',NULL,'Ramnad Naval Air Station','Ramnad','airstrip',9.32509,78.97150,2385,false,false,'ourairports','IN-TN'),
('VORR','VORR',NULL,'Raichur Airport',NULL,'airstrip',16.27972,77.36028,NULL,false,false,'ourairports','IN-KA'),
('VORY','VORY','RJA','Rajahmundry Airport','Madhurapudi','airport',17.10580,81.81320,10384,true,false,'ourairports','IN-AP'),
('VOSM','VOSM','SXV','Salem Airport','Salem','airport',11.78330,78.06560,5925,true,false,'ourairports','IN-TN'),
('VOSX','VOSX',NULL,'Coimbatore Air Force Station','Sulur','airstrip',11.01360,77.15970,8255,false,false,'ourairports','IN-TN'),
('VOTJ','VOTJ','TJV','Thanjavur Air Force Station','Thanjavur','airstrip',10.72383,79.10946,5680,false,false,'ourairports','IN-TN'),
('VOTK','VOTK','TCR','Tuticorin Airport','Vagaikulam','airstrip',8.72424,78.02580,4434,false,false,'ourairports','IN-TN'),
('VOTP','VOTP','TIR','Tirupati International Airport','Tirupati','airport',13.63199,79.53987,12500,true,false,'ourairports','IN-AP'),
('VOTR','VOTR','TRZ','Tiruchirappalli International Airport','Tiruchirappalli','airport',10.76291,78.71774,6115,true,false,'ourairports','IN-TN'),
('VOTV','VOTV','TRV','Thiruvananthapuram International Airport','Thiruvananthapuram','airport',8.48189,76.92003,11148,true,false,'ourairports','IN-KL'),
('VOTX','VOTX',NULL,'Tambaram Air Force Station','Chennai','airstrip',12.90720,80.12190,5965,false,false,'ourairports','IN-TN'),
('VOVI','VOVI','VTZ','Alluri Sitarama Raju International Airport (Vizag)','Visakhapatnam','airport',17.97151,83.50362,12467,true,false,'ourairports','IN-AP'),
('VOVR','VOVR',NULL,'Vellore Airport','Vellore','airstrip',12.90880,79.06680,NULL,false,false,'ourairports','IN-TN'),
('VOWA','VOWA','WGC','Warangal Airport','Warangal','airstrip',17.91440,79.60220,6000,false,false,'ourairports','IN-TG'),
('VOYK','VOYK',NULL,'Yelahanka Air Force Station','Yelahanka','airstrip',13.13550,77.60600,7205,false,false,'ourairports','IN-KA'),
('BMC-KDN','BMC-KDN',NULL,'Kedarnath Helipad','Kedarnath','heliport',30.7296,79.0646,NULL,false,true,'approximate','IN-UT'),
('BMC-PHT','BMC-PHT',NULL,'Phata Helipad','Phata','heliport',30.577,79.043,NULL,false,true,'approximate','IN-UT'),
('BMC-SRS','BMC-SRS',NULL,'Sirsi Helipad','Sirsi','heliport',30.595,79.027,NULL,false,true,'approximate','IN-UT'),
('BMC-GPK','BMC-GPK',NULL,'Guptkashi Helipad','Guptkashi','heliport',30.524,79.079,NULL,false,true,'approximate','IN-UT'),
('BMC-BDR','BMC-BDR',NULL,'Badrinath Helipad','Badrinath','heliport',30.745,79.494,NULL,false,true,'approximate','IN-UT'),
('BMC-KHS','BMC-KHS',NULL,'Kharsali Helipad (Yamunotri)','Kharsali','heliport',30.955,78.45,NULL,false,true,'approximate','IN-UT'),
('BMC-HRS','BMC-HRS',NULL,'Harsil Helipad (Gangotri)','Harsil','heliport',31.038,78.744,NULL,false,true,'approximate','IN-UT')
ON CONFLICT (ident) DO UPDATE SET code = EXCLUDED.code, iata = EXCLUDED.iata, name = EXCLUDED.name, city = EXCLUDED.city, kind = EXCLUDED.kind,
  lat = CASE WHEN fleet_place.edited THEN fleet_place.lat ELSE EXCLUDED.lat END, lon = CASE WHEN fleet_place.edited THEN fleet_place.lon ELSE EXCLUDED.lon END,
  runway_ft = EXCLUDED.runway_ft, major = EXCLUDED.major, state = EXCLUDED.state;

SELECT public.svc_fleet_rebuild_homes();
