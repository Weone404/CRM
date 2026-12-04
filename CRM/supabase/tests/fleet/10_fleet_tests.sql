-- Fleet (migration 156 + seed 156b) SQL tests. Run by run.sh on a throwaway database.
-- Each check prints "PASS <name>"; the first failure stops the run with "FAIL <name>".
\set QUIET on
SET client_min_messages = warning;
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean, name text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAIL %', name; END IF;
  RAISE NOTICE 'PASS %', name;
END $$;
CREATE OR REPLACE FUNCTION pg_temp.fails(p_sql text, p_like text, name text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN EXECUTE p_sql;
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM ILIKE p_like THEN RAISE NOTICE 'PASS %', name; RETURN; END IF;
    RAISE EXCEPTION 'FAIL % (wrong error: %)', name, SQLERRM;
  END;
  RAISE EXCEPTION 'FAIL % (no error)', name;
END $$;
CREATE OR REPLACE FUNCTION pg_temp.as_(who text) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-00000000000' || who, false) $$;
-- one adsb.lol aircraft object
CREATE OR REPLACE FUNCTION pg_temp.ac(r text, lat float8, lon float8, alt text, gs int, seen int DEFAULT 1) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('r', r, 'hex', '80' || substr(md5(r), 1, 4), 'lat', lat, 'lon', lon,
    'alt_baro', CASE WHEN alt = 'ground' THEN to_jsonb('ground'::text) ELSE to_jsonb(alt::int) END, 'gs', gs, 'seen', seen, 'seen_pos', seen,
    'flight', replace(r, '-', '') || '  ', 't', 'C56X') $$;
CREATE OR REPLACE FUNCTION pg_temp.aid(r text) RETURNS uuid LANGUAGE sql SECURITY DEFINER AS $$ SELECT id FROM public.fleet_aircraft WHERE reg = r $$;
CREATE OR REPLACE FUNCTION pg_temp.opid(r text) RETURNS uuid LANGUAGE sql SECURITY DEFINER AS $$ SELECT operator_id FROM public.fleet_aircraft WHERE reg = r $$;
CREATE OR REPLACE FUNCTION pg_temp.lastoffer() RETURNS bigint LANGUAGE sql SECURITY DEFINER AS $$ SELECT max(id) FROM public.fleet_offer $$;
CREATE OR REPLACE FUNCTION pg_temp.st(r text) RETURNS text LANGUAGE sql SECURITY DEFINER AS $$
  SELECT a.state || '@' || coalesce(p.code, '-') FROM public.fleet_aircraft a LEFT JOIN public.fleet_place p ON p.id = a.place_id WHERE a.reg = r $$;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA pg_temp TO authenticated, anon, service_role;
SET client_min_messages = notice;

INSERT INTO public.employee (id, name, department, auth_user_id) VALUES
  ('00000000-0000-0000-0000-00000000000a', 'Admin', 'Admin', '10000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-00000000000b', 'Desk', 'Sales', '10000000-0000-0000-0000-00000000000b'),
  ('00000000-0000-0000-0000-00000000000d', 'Outsider', 'IT', '10000000-0000-0000-0000-00000000000d');

-- ---------------------------------------------------------------- seed
SELECT pg_temp.ok((SELECT count(*) FROM public.fleet_operator) = 142, 'F01 seed: 142 operators (DGCA list 31.10.2026)');
SELECT pg_temp.ok((SELECT count(*) FROM public.fleet_aircraft) = 471, 'F02 seed: 471 aircraft');
SELECT pg_temp.ok((SELECT o.name FROM public.fleet_aircraft a JOIN public.fleet_operator o ON o.id = a.operator_id WHERE a.reg = 'VT-JVV')
  = 'Air Charters Services Pvt. Ltd.', 'F03 seed: page-break rows belong to the right operator (VT-JVV -> Air Charters Services)');
SELECT pg_temp.ok((SELECT count(*) FROM public.fleet_aircraft a JOIN public.fleet_operator o ON o.id = a.operator_id WHERE o.name = 'Pawan Hans Ltd.') = 36,
  'F04 seed: Pawan Hans has 36 aircraft');
SELECT pg_temp.ok((SELECT class || '/' || coalesce(seats_note, '') FROM public.fleet_aircraft WHERE reg = 'VT-AFO') = 'jet/cargo'
  AND (SELECT class FROM public.fleet_aircraft WHERE reg = 'VT-RRP') = 'helicopter'
  AND (SELECT class FROM public.fleet_aircraft WHERE reg = 'VT-FLO') = 'balloon'
  AND (SELECT class FROM public.fleet_aircraft WHERE reg = 'VT-YUD') = 'turboprop', 'F05 seed: aircraft classes and cargo flag');
SELECT pg_temp.ok((SELECT count(*) FROM public.fleet_aircraft WHERE home_source = 'operator_city') > 400
  AND (SELECT p.code FROM public.fleet_aircraft a JOIN public.fleet_place p ON p.id = a.home_place_id WHERE a.reg = 'VT-CVV') = 'VIDP',
  'F06 seed: starting base = main airport of the operator''s city (VT-CVV -> VIDP)');
SELECT pg_temp.ok((SELECT count(*) FROM public.fleet_operator WHERE cardinality(emails) = 0 OR cardinality(phones) = 0 OR aop_valid_until IS NULL) = 0,
  'F07 seed: every operator has phone, e-mail and permit date');

-- ---------------------------------------------------------------- access
SET ROLE authenticated;
SELECT pg_temp.as_('d');
SELECT pg_temp.fails('SELECT public.api_fleet_board()', '%do not have access to Fleet%', 'F10 outsider cannot open Fleet');
SELECT pg_temp.as_('b');
SELECT pg_temp.fails('SELECT public.api_fleet_board()', '%do not have access to Fleet%', 'F11 staff without a grant cannot open Fleet');
SELECT pg_temp.fails('SELECT public.api_fleet_access_set(''00000000-0000-0000-0000-00000000000b'', true)', '%Only Admin%', 'F12 only Admin grants access');
SELECT pg_temp.as_('a');
SELECT public.api_fleet_access_set('00000000-0000-0000-0000-00000000000b', true, false);
SELECT pg_temp.as_('b');
SELECT pg_temp.ok(jsonb_array_length(public.api_fleet_board() -> 'aircraft') = 471 AND (public.api_fleet_access() ->> 'can_manage')::boolean = false,
  'F13 granted desk staff see the board, cannot manage');
SELECT pg_temp.fails('SELECT public.api_fleet_settings_save(''{"sweep_minutes": 15}'')', '%permission%', 'F14 desk staff cannot change settings');
RESET ROLE;
SELECT pg_temp.fails('SET ROLE authenticated; SELECT public.svc_fleet_ingest(''[]'', 0, true)', '%permission denied%', 'F15 svc functions are not callable from the browser');
RESET ROLE;

-- ---------------------------------------------------------------- places
SET ROLE authenticated; SELECT pg_temp.as_('b');
SELECT pg_temp.ok(public.api_fleet_place_search('delhi') -> 0 ->> 'code' = 'VIDP', 'F20 "delhi" finds Indira Gandhi International first');
SELECT pg_temp.ok(public.api_fleet_place_search('BOM') -> 0 ->> 'code' = 'VABB' AND public.api_fleet_place_search('kedarnath') -> 0 ->> 'kind' = 'heliport',
  'F21 IATA code and Char Dham helipads are searchable');
RESET ROLE;

-- ---------------------------------------------------------------- live tracking
SET ROLE service_role;
SELECT pg_temp.ok((SELECT (p ->> 'due')::boolean AND jsonb_array_length(p -> 'circles') = 10 FROM (SELECT public.svc_fleet_plan(true) p) x), 'F31 plan: forced sweep is due, 10 circles');
SELECT pg_temp.ok((SELECT public.svc_fleet_plan(true) ->> 'reason') = 'sweep running', 'F32 plan: a second sweep waits for the running one');
UPDATE public.fleet_settings SET calls_today = daily_calls - 5, calls_day = (now() AT TIME ZONE 'Asia/Kolkata')::date, sweep_pending_since = NULL;
SELECT pg_temp.ok(public.svc_fleet_plan(true) ->> 'reason' = 'daily budget used', 'F33 plan: stops when the daily call budget is used');
UPDATE public.fleet_settings SET calls_today = 0, last_sweep_at = now() - interval '1 hour';
SELECT pg_temp.ok(public.svc_fleet_plan(false) ->> 'reason' = 'checked in the last 2 hours' AND (public.svc_fleet_plan(true) ->> 'due')::boolean,
  'F33b morning job skips only right after a check; Refresh still works');
UPDATE public.fleet_settings SET sweep_pending_since = NULL, last_sweep_at = now() - interval '17 hours';
SELECT pg_temp.ok((public.svc_fleet_plan(false) ->> 'due')::boolean, 'F33c a Refresh in the afternoon does not cancel the next morning check');
UPDATE public.fleet_settings SET calls_today = 0;

-- parked at Delhi, then airborne, then lands at Mumbai
SELECT public.svc_fleet_ingest(jsonb_build_array(pg_temp.ac('VT-CVV', 28.5562, 77.1000, 'ground', 0, 30), pg_temp.ac('AI-101', 28, 77, '30000', 450)), 10, true, NULL, 900);
SELECT pg_temp.ok(pg_temp.st('VT-CVV') = 'ground@VIDP', 'F34 first sighting on the ground: parked at VIDP');
SELECT pg_temp.ok((SELECT last_seen = 1 AND last_matched = 1 AND calls_today = 10 FROM public.fleet_settings), 'F35 only VT- aircraft are kept; calls are counted');
SELECT public.svc_fleet_ingest(jsonb_build_array(pg_temp.ac('VT-CVV', 27.0, 76.0, '35000', 420)), 10, true);
SELECT pg_temp.ok(pg_temp.st('VT-CVV') = 'air@-' AND (SELECT count(*) FROM public.fleet_flight f WHERE f.aircraft_id = pg_temp.aid('VT-CVV') AND f.on_at IS NULL) = 1,
  'F36 takeoff opens a flight');
SELECT public.svc_fleet_ingest(jsonb_build_array(pg_temp.ac('VT-CVV', 24.0, 74.5, '36000', 430)), 10, true);
SELECT pg_temp.ok((SELECT jsonb_array_length(trail) FROM public.fleet_aircraft WHERE reg = 'VT-CVV') = 2, 'F37 trail grows while flying');
SELECT public.svc_fleet_ingest(jsonb_build_array(pg_temp.ac('VT-CVV', 19.0890, 72.8680, 'ground', 12)), 10, true);
SELECT pg_temp.ok(pg_temp.st('VT-CVV') = 'ground@VABB'
  AND (SELECT fp.code || '>' || tp.code FROM public.fleet_flight f JOIN public.fleet_place fp ON fp.id = f.from_place_id JOIN public.fleet_place tp ON tp.id = f.to_place_id
        WHERE f.aircraft_id = pg_temp.aid('VT-CVV') ORDER BY f.off_at DESC LIMIT 1) = 'VIDP>VABB'
  AND (SELECT trail = '[]' AND hex IS NOT NULL AND icao_type = 'C56X' FROM public.fleet_aircraft WHERE reg = 'VT-CVV'),
  'F38 landing closes the flight VIDP > VABB, learns hex and type');
-- the same message again is ignored (not newer)
SELECT public.svc_fleet_ingest(jsonb_build_array(pg_temp.ac('VT-CVV', 19.0890, 72.8680, 'ground', 12, 3600)), 1, true);
SELECT pg_temp.ok(pg_temp.st('VT-CVV') = 'ground@VABB', 'F39 older messages never move an aircraft back');

-- goes quiet low near Juhu -> landed there; another goes quiet over open country -> out of coverage
SELECT public.svc_fleet_ingest(jsonb_build_array(pg_temp.ac('VT-BVV', 23.0, 72.6, '30000', 400), pg_temp.ac('VT-HVV', 21.0, 79.0, '38000', 450),
  pg_temp.ac('VT-RRP', 18.53, 73.85, '2500', 90)), 10, true);
UPDATE public.fleet_aircraft SET seen_at = now() - interval '25 minutes', lat = 19.0980, lon = 72.8340, alt_ft = 1200 WHERE reg = 'VT-BVV';
UPDATE public.fleet_aircraft SET seen_at = now() - interval '25 minutes' WHERE reg = 'VT-HVV';
SELECT public.svc_fleet_settle();
SELECT pg_temp.ok(pg_temp.st('VT-BVV') LIKE 'ground@VA%' AND pg_temp.st('VT-HVV') LIKE 'lost@%', 'F40 quiet near an airport = landed; quiet en route = out of coverage');
SELECT pg_temp.ok((SELECT ended FROM public.fleet_flight WHERE aircraft_id = pg_temp.aid('VT-HVV') ORDER BY off_at DESC LIMIT 1) = 'lost', 'F41 lost flights are marked, not guessed');

-- usual base learned from overnight stays
INSERT INTO public.fleet_flight (aircraft_id, from_place_id, to_place_id, off_at, on_at, ended)
SELECT pg_temp.aid('VT-DVV'), (SELECT id FROM public.fleet_place WHERE code = 'VIDP'), (SELECT id FROM public.fleet_place WHERE code = 'VOBL'),
       now() - make_interval(days => d, hours => 30), now() - make_interval(days => d, hours => 28), 'landed' FROM generate_series(3, 12, 3) d;
SELECT public.svc_fleet_rebuild_homes();
SELECT pg_temp.ok((SELECT p.code || '/' || a.home_source FROM public.fleet_aircraft a JOIN public.fleet_place p ON p.id = a.home_place_id WHERE a.reg = 'VT-DVV') = 'VOBL/learned',
  'F42 base learned from where it spends its nights');
-- empty leg: VT-DVV lands far from its base
SELECT public.svc_fleet_ingest(jsonb_build_array(pg_temp.ac('VT-DVV', 15.38, 73.83, '20000', 300)), 1, true);
SELECT public.svc_fleet_ingest(jsonb_build_array(pg_temp.ac('VT-DVV', 15.3808, 73.8314, 'ground', 10)), 1, true);
RESET ROLE;
SET ROLE authenticated; SELECT pg_temp.as_('b');
SELECT pg_temp.ok(EXISTS (SELECT 1 FROM jsonb_array_elements(public.api_fleet_board() -> 'alerts') x WHERE x ->> 'kind' = 'empty_leg' AND x -> 'd' ->> 'reg' = 'VT-DVV'),
  'F43 landing far from base raises a possible empty leg');
SELECT pg_temp.ok(EXISTS (SELECT 1 FROM jsonb_array_elements(public.api_fleet_board() -> 'alerts') x WHERE x ->> 'kind' = 'aop'), 'F44 permits expiring within 120 days are flagged');
RESET ROLE;

-- one check a day: parked sightings on two days teach the base; an old "in the air" is not treated as live
INSERT INTO public.fleet_sighting (aircraft_id, day, place_id)
SELECT pg_temp.aid('VT-SNP'), current_date - d, (SELECT id FROM public.fleet_place WHERE code = 'VOHS') FROM generate_series(2, 3) d;
SELECT public.svc_fleet_rebuild_homes();
SELECT pg_temp.ok((SELECT p.code || '/' || a.home_source FROM public.fleet_aircraft a JOIN public.fleet_place p ON p.id = a.home_place_id WHERE a.reg = 'VT-SNP') = 'VOHS/learned',
  'F45 base learned from days seen parked (daily check)');
SELECT public.svc_fleet_ingest(jsonb_build_array(pg_temp.ac('VT-TBT', 22.6547, 88.4467, 'ground', 0, 5)), 1, true);
SELECT pg_temp.ok(EXISTS (SELECT 1 FROM public.fleet_sighting WHERE aircraft_id = pg_temp.aid('VT-TBT')), 'F46 a parked sighting is recorded once per day');
RESET ROLE;
-- ---------------------------------------------------------------- matching
UPDATE public.fleet_aircraft SET seen_at = now() - interval '5 hours' WHERE reg = 'VT-AYV';
SELECT public.svc_fleet_ingest(jsonb_build_array(pg_temp.ac('VT-AYV', 19.3, 73.0, '20000', 400)), 1, true);
UPDATE public.fleet_aircraft SET seen_at = now() - interval '5 hours' WHERE reg = 'VT-AYV';
SET ROLE authenticated; SELECT pg_temp.as_('b');
SELECT pg_temp.ok((SELECT r ->> 'source' FROM jsonb_array_elements(public.api_fleet_match('Mumbai', NULL, 2, ARRAY['jet'], 30) -> 'results') r WHERE r ->> 'reg' = 'VT-AYV') = 'lost',
  'F49 an "in the air" sighting hours old is shown as last seen, not live');
SELECT pg_temp.ok((SELECT public.api_fleet_match('Mumbai', 'Delhi', 6, ARRAY['jet']) -> 'results' -> 0 ->> 'reg') = 'VT-CVV',
  'F50 match: the jet parked at Mumbai comes first for a Mumbai pickup');
SELECT pg_temp.ok((SELECT bool_and(r ->> 'cls' = 'helicopter') FROM jsonb_array_elements(public.api_fleet_match('Dehradun', 'Kedarnath', 4, NULL, 20) -> 'results') r),
  'F51 match: a helipad destination only offers helicopters');
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM jsonb_array_elements(public.api_fleet_match('Delhi', NULL, 12, NULL, 30) -> 'results') r WHERE (r ->> 'seats')::int < 12),
  'F52 match: never offers fewer seats than passengers');
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM jsonb_array_elements(public.api_fleet_match('Delhi', NULL, 2, NULL, 30) -> 'results') r WHERE r ->> 'reg' IN ('VT-AFO', 'VT-FLO')),
  'F53 match: cargo and balloons are left out unless asked');
SELECT public.api_fleet_status_set(pg_temp.aid('VT-CVV'), 'busy', NULL, 'On a 3-day trip');
SELECT pg_temp.ok((SELECT public.api_fleet_match('Mumbai', 'Delhi', 6, ARRAY['jet']) -> 'results' -> 0 ->> 'reg') <> 'VT-CVV', 'F54 desk status "busy" pushes it down');
SELECT public.api_fleet_status_set(pg_temp.aid('VT-CVV'), 'clear');
SELECT public.api_fleet_status_set(pg_temp.aid('VT-YVV'), 'available', 'VABB', 'Operator confirmed: parked at Mumbai till Sunday');
SELECT pg_temp.ok((SELECT r ->> 'source' FROM jsonb_array_elements(public.api_fleet_match('Mumbai', NULL, 6, ARRAY['jet'], 5) -> 'results') r WHERE r ->> 'reg' = 'VT-YVV') = 'desk',
  'F55 desk-confirmed position wins over everything else');
SELECT pg_temp.ok((public.api_fleet_match('Delhi', 'Kedarnath', 4, ARRAY['helicopter'], 3) -> 'results' -> 0 ->> 'ferry_min') IS NOT NULL, 'F56 match: ferry time estimate');
SELECT pg_temp.fails('SELECT public.api_fleet_match(''Zzzzqq'')', '%not found%', 'F57 match: unknown pickup is a clear error');

-- ---------------------------------------------------------------- desk memory
SELECT public.api_fleet_note_add(pg_temp.opid('VT-CVV'), 'quote', 'Delhi-Mumbai one way', pg_temp.aid('VT-CVV'), 650000, 'DEL-BOM');
SELECT pg_temp.ok((public.api_fleet_aircraft(pg_temp.aid('VT-CVV')) -> 'score' ->> 'quotes')::int = 1
  AND public.api_fleet_aircraft(pg_temp.aid('VT-CVV')) -> 'notes' -> 0 ->> 'by' = 'Desk', 'F60 notes and scorecard per operator');
SELECT pg_temp.fails('SELECT public.api_fleet_note_add(pg_temp.opid(''VT-CVV''), ''note'', '' '')', '%Write the note%', 'F61 empty notes are refused');
SELECT pg_temp.fails('SELECT public.api_fleet_note_add(pg_temp.opid(''VT-CVV''), ''call'', NULL, pg_temp.aid(''VT-RRP''))',
  '%not with this operator%', 'F62 a note cannot point at another operator''s aircraft');
SELECT public.api_fleet_operator_save(pg_temp.opid('VT-CVV'), '{"desk_phone": "9810000000", "partner": true}');
SELECT pg_temp.ok((SELECT r ->> 'phone' FROM jsonb_array_elements(public.api_fleet_match('Mumbai', NULL, 6, ARRAY['jet'], 10) -> 'results') r WHERE r ->> 'reg' = 'VT-CVV') = '9810000000',
  'F63 desk phone replaces the DGCA office number');
RESET ROLE;


-- ---------------------------------------------------------------- desk workflow (ask, shortlist, quote memory, lead loop)
CREATE TABLE public.lead (id uuid PRIMARY KEY, segment text, charter_details jsonb, closed boolean, status text, created_at timestamptz DEFAULT now());
INSERT INTO public.lead VALUES ('20000000-0000-0000-0000-000000000001', 'charter',
  '{"from": "Mumbai (BOM) — Chhatrapati Shivaji Maharaj International Airport", "to": "Delhi NCR (DEL) — Indira Gandhi International Airport", "passengers": 5}', false, 'new', now()),
  ('20000000-0000-0000-0000-000000000002', 'charter', '{"from": "Goa (GOI) — Dabolim", "to": "Bengaluru (BLR) — Kempegowda"}', true, 'new', now());
SET ROLE authenticated; SELECT pg_temp.as_('b');
SELECT public.api_fleet_pick_set('20000000-0000-0000-0000-000000000001', pg_temp.aid('VT-CVV'));
SELECT public.api_fleet_note_add(pg_temp.opid('VT-CVV'), 'call', 'Asked on WhatsApp', pg_temp.aid('VT-CVV'), NULL, NULL, '20000000-0000-0000-0000-000000000001', 'VABB', 'VIDP', 'midsize');
SELECT pg_temp.ok((SELECT public.api_fleet_lead('20000000-0000-0000-0000-000000000001') -> 'picks' -> 0 ->> 'state') = 'asked', 'F80 asking an operator moves the lead''s pick to "asked"');
SELECT public.api_fleet_pick_set('20000000-0000-0000-0000-000000000001', pg_temp.aid('VT-CVV'));
SELECT pg_temp.ok((SELECT public.api_fleet_lead('20000000-0000-0000-0000-000000000001') -> 'picks' -> 0 ->> 'state') = 'asked', 'F81 re-shortlisting never moves a pick backwards');
SELECT public.api_fleet_note_add(pg_temp.opid('VT-CVV'), 'quote', NULL, pg_temp.aid('VT-CVV'), 720000, NULL, '20000000-0000-0000-0000-000000000001', 'VABB', 'VIDP', 'midsize');
RESET ROLE;
SELECT pg_temp.ok((SELECT route = 'BOM-DEL' AND km BETWEEN 1100 AND 1200 AND size = 'midsize' FROM public.fleet_note ORDER BY id DESC LIMIT 1), 'F83 quote stores route and distance for the quote memory');
SET ROLE authenticated; SELECT pg_temp.as_('b');
SELECT pg_temp.fails('SELECT public.api_fleet_note_add(pg_temp.opid(''VT-CVV''), ''quote'', NULL, pg_temp.aid(''VT-CVV''))', '%quoted amount%', 'F84 a quote needs an amount');
SELECT public.api_fleet_note_add(pg_temp.opid('VT-CVV'), 'quote', NULL, pg_temp.aid('VT-CVV'), 680000, NULL, NULL, 'VABB', 'VIDP', 'midsize');
SELECT pg_temp.ok((SELECT (r ->> 'n')::int = 2 AND r ->> 'basis' = 'size' AND (r ->> 'min')::int = 680000 AND (r ->> 'max')::int = 720000 FROM (SELECT public.api_fleet_rates('jet', 'midsize', 1140) r) x),
  'F85 quote memory: similar trips by size and distance');
SELECT pg_temp.ok((SELECT (public.api_fleet_rates('jet', 'heavy', 1140) ->> 'basis') = 'class'), 'F86 quote memory falls back to all jets when the size has too few quotes');
SELECT pg_temp.ok((SELECT (public.api_fleet_rates('helicopter', NULL, 200) ->> 'n')::int = 0), 'F87 quote memory is honest when there is nothing to compare');
SELECT public.api_fleet_note_add(pg_temp.opid('VT-CVV'), 'won', 'Booked', pg_temp.aid('VT-CVV'), 700000, NULL, '20000000-0000-0000-0000-000000000001');
SELECT public.api_fleet_note_add(pg_temp.opid('VT-CVV'), 'call', NULL, pg_temp.aid('VT-CVV'), NULL, NULL, '20000000-0000-0000-0000-000000000001');
SELECT pg_temp.ok((SELECT public.api_fleet_lead('20000000-0000-0000-0000-000000000001') -> 'picks' -> 0 ->> 'state') = 'won', 'F88 a later call does not undo "won"');
SELECT pg_temp.ok((SELECT (o -> 'score' ->> 'won')::int >= 1 AND jsonb_array_length(o -> 'aircraft') >= 1 FROM (SELECT public.api_fleet_operator(pg_temp.opid('VT-CVV')) o) x), 'F89 operator page: fleet and scorecard');
SELECT public.api_fleet_note_add(pg_temp.opid('VT-DVV'), 'no_answer', NULL, pg_temp.aid('VT-DVV'), NULL, NULL, '20000000-0000-0000-0000-000000000002');
SELECT pg_temp.ok((SELECT x ->> 'state' = 'asked' FROM jsonb_array_elements(public.api_fleet_lead('20000000-0000-0000-0000-000000000002') -> 'picks') x WHERE x ->> 'reg' = 'VT-DVV'), 'F103 "no answer" still records that the operator was asked');
SELECT public.api_fleet_note_add(pg_temp.opid('VT-DVV'), 'quote', NULL, pg_temp.aid('VT-DVV'), 300000, NULL, '20000000-0000-0000-0000-000000000002');
SELECT public.api_fleet_note_add(pg_temp.opid('VT-DVV'), 'call', NULL, pg_temp.aid('VT-DVV'), NULL, NULL, '20000000-0000-0000-0000-000000000002');
SELECT pg_temp.ok((SELECT x ->> 'state' = 'quoted' AND (x ->> 'amount')::int = 300000 FROM jsonb_array_elements(public.api_fleet_lead('20000000-0000-0000-0000-000000000002') -> 'picks') x WHERE x ->> 'reg' = 'VT-DVV'), 'F104 a follow-up call keeps the quote');

-- ---------------------------------------------------------------- morning brief
SELECT pg_temp.ok((SELECT jsonb_array_length(b -> 'leads') = 1 AND b -> 'leads' -> 0 ->> 'from_code' = 'VABB' AND (b -> 'leads' -> 0 ->> 'near')::int >= 1
  FROM (SELECT public.api_fleet_brief() b) x), 'F90 brief: open charter enquiries only, with aircraft near the pickup');

-- ---------------------------------------------------------------- empty-leg offers
SELECT pg_temp.fails('SELECT public.api_fleet_offer_save(jsonb_build_object(''aircraft_id'', pg_temp.aid(''VT-DVV''), ''from'', ''VOGO'', ''to'', ''VOGO''))', '%same place%', 'F91 offer: from and to must differ');
SELECT public.api_fleet_offer_save(jsonb_build_object('aircraft_id', pg_temp.aid('VT-DVV'), 'from', 'VOGO', 'to', 'VOBL', 'price', 250000));
SELECT pg_temp.fails('SELECT public.api_fleet_offer_save(jsonb_build_object(''id'', pg_temp.lastoffer(), ''status'', ''published''))', '%Confirm with the operator first%', 'F92 offer: cannot publish before the operator confirms');
RESET ROLE;
SELECT pg_temp.ok((SELECT public.api_public_empty_legs()) = '[]', 'F93 public list is empty while offers are drafts');
SET ROLE authenticated; SELECT pg_temp.as_('b');
SELECT public.api_fleet_offer_save(jsonb_build_object('id', pg_temp.lastoffer(), 'status', 'confirmed'));
SELECT public.api_fleet_offer_save(jsonb_build_object('id', pg_temp.lastoffer(), 'status', 'published'));
RESET ROLE;
SET ROLE anon;
SELECT pg_temp.ok((SELECT x ->> 'from_code' = 'GOI' AND NOT (x ? 'reg') AND NOT (x ? 'operator') FROM jsonb_array_elements(public.api_public_empty_legs()) x LIMIT 1),
  'F94 public list: published offers only, no registration or operator');
RESET ROLE;
SELECT pg_temp.fails('SET ROLE anon; SELECT public.api_fleet_offers()', '%permission denied%', 'F95 the desk''s offer list is not public');
SET ROLE authenticated; SELECT pg_temp.as_('b');
SELECT public.api_fleet_offer_save(jsonb_build_object('aircraft_id', pg_temp.aid('VT-DVV'), 'from', 'BMC-KDN', 'to', 'VIDN'));
SELECT pg_temp.ok((SELECT x -> 'from' ->> 'ident' = 'BMC-KDN' FROM jsonb_array_elements(public.api_fleet_offers()) x WHERE (x ->> 'id')::bigint = pg_temp.lastoffer()), 'F105 offers carry the place id, so helipad offers can be edited');
SELECT pg_temp.ok(public.api_fleet_offer_save(jsonb_build_object('id', pg_temp.lastoffer(), 'from', 'BMC-KDN', 'price', '90000')) = pg_temp.lastoffer(), 'F106 editing a helipad offer works');
RESET ROLE;
RESET ROLE;

-- ---------------------------------------------------------------- retry, inactive, weather cache, data checks
UPDATE public.fleet_settings SET last_ok_at = now(), sweep_pending_since = NULL, calls_today = 0;
SELECT pg_temp.ok(public.svc_fleet_plan(false, NULL, true) ->> 'reason' = 'morning check already succeeded', 'F96 06:30 retry does nothing when 05:30 worked');
UPDATE public.fleet_settings SET last_ok_at = now() - interval '2 days', last_sweep_at = now() - interval '1 hour', sweep_pending_since = NULL;
SELECT pg_temp.ok((public.svc_fleet_plan(false, NULL, true) ->> 'due')::boolean, 'F97 06:30 retry runs when 05:30 failed');
UPDATE public.fleet_settings SET sweep_pending_since = NULL, tracking_since = now() - interval '90 days';
UPDATE public.fleet_aircraft SET seen_at = now() - interval '70 days', state = 'ground' WHERE reg = 'VT-MVV';
SET ROLE authenticated; SELECT pg_temp.as_('b');
SELECT pg_temp.ok((SELECT (x ->> 'inact')::boolean FROM jsonb_array_elements(public.api_fleet_board() -> 'aircraft') x WHERE x ->> 'reg' = 'VT-MVV')
  AND (SELECT (x ->> 'inact') IS NULL FROM jsonb_array_elements(public.api_fleet_board() -> 'aircraft') x WHERE x ->> 'reg' = 'VT-CVV'), 'F98 "possibly inactive" after 60 days unseen');
SELECT pg_temp.ok((SELECT jsonb_array_length(q -> 'approx_places') = 7 AND jsonb_array_length(q -> 'no_mobile') > 10 FROM (SELECT public.api_fleet_quality() q) x), 'F100 data checks find guessed helipads and operators without a mobile');
SELECT pg_temp.fails('SELECT public.api_fleet_place_save(''BMC-KDN'', 30.73, 79.06)', '%permission%', 'F101 only managers correct positions');
RESET ROLE;
SET ROLE service_role;
SELECT public.svc_fleet_metar_put(ARRAY['VIDP'], '{"VIDP": {"rawOb": "METAR VIDP"}}');
SELECT pg_temp.ok((SELECT m -> 'fresh' ? 'VIDP' AND m -> 'stale' = '["VABB"]' FROM (SELECT public.svc_fleet_metar_get(ARRAY['VIDP', 'VABB', 'bad!']) m) x), 'F102 weather cache: fresh vs to-fetch, junk codes ignored');
RESET ROLE;

-- ---------------------------------------------------------------- localities, callbacks, route memory, utilisation
SET ROLE authenticated; SELECT pg_temp.as_('b');
SELECT pg_temp.ok((SELECT n -> 'airport' ->> 'code' = 'VIDP' AND (n -> 'airport' ->> 'km')::int BETWEEN 10 AND 30 FROM (SELECT public.api_fleet_nearest(28.6814, 77.2054) n) x),
  'F107 a Delhi neighbourhood (Kamla Nagar) maps to its nearest airport');
SELECT pg_temp.ok((SELECT n -> 'helipad' ->> 'ident' = 'BMC-PHT' FROM (SELECT public.api_fleet_nearest(30.58, 79.04) n) x), 'F108 a hill village maps to its nearest helipad');
SELECT pg_temp.fails('SELECT public.api_fleet_nearest(51.5, -0.12)', '%outside India%', 'F109 nearest refuses places outside India');
SELECT pg_temp.fails('SELECT public.api_fleet_callback_add(pg_temp.opid(''VT-CVV''), now() - interval ''1 day'')', '%next 60 days%', 'F110 a reminder cannot be in the past');
SELECT public.api_fleet_callback_add(pg_temp.opid('VT-CVV'), now() + interval '10 minutes', NULL, pg_temp.aid('VT-CVV'));
SELECT public.api_fleet_callback_add(pg_temp.opid('VT-CVV'), now() + interval '20 days', 'Ask about Diwali rates');
SELECT pg_temp.ok((SELECT jsonb_array_length(c -> 'due') = 1 AND (c ->> 'later')::int = 1 AND c -> 'due' -> 0 ->> 'body' = 'Call back' AND c -> 'due' -> 0 ->> 'reg' = 'VT-CVV'
  FROM (SELECT public.api_fleet_callbacks() c) x), 'F111 callbacks due today vs later');
SELECT pg_temp.ok((SELECT jsonb_array_length(b -> 'callbacks' -> 'due') = 1 FROM (SELECT public.api_fleet_brief() b) x), 'F112 the Home brief shows callbacks due');
SELECT public.api_fleet_callback_done((SELECT (public.api_fleet_callbacks() -> 'due' -> 0 ->> 'id')::bigint));
SELECT pg_temp.ok((SELECT jsonb_array_length(public.api_fleet_callbacks() -> 'due')) = 0, 'F113 ticking a callback clears it');
SELECT pg_temp.ok((SELECT jsonb_array_length(r) >= 2 AND r -> 0 ->> 'kind' IN ('quote', 'won') AND NOT (r -> 0 ->> 'reverse')::boolean FROM (SELECT public.api_fleet_route('VABB', 'VIDP') r) x)
  AND (SELECT (public.api_fleet_route('VIDP', 'VABB') -> 0 ->> 'reverse')::boolean), 'F114 route memory finds earlier quotes, both directions');
SELECT pg_temp.ok((SELECT public.api_fleet_route('VABB', 'nowhere')) = '[]', 'F115 route memory with an unknown place is empty, not an error');
RESET ROLE;
INSERT INTO public.fleet_flight (aircraft_id, off_at, on_at, ended) VALUES (pg_temp.aid('VT-CVV'), now() - interval '3 days', now() - interval '3 days' + interval '2 hours', 'landed'),
  (pg_temp.aid('VT-CVV'), now() - interval '40 days', now() - interval '40 days' + interval '1 hour', 'landed');
SET ROLE authenticated; SELECT pg_temp.as_('b');
SELECT pg_temp.ok((SELECT (x ->> 'f30')::int >= 1 FROM jsonb_array_elements(public.api_fleet_board() -> 'aircraft') x WHERE x ->> 'reg' = 'VT-CVV')
  AND (SELECT x ? 'ph' FROM jsonb_array_elements(public.api_fleet_board() -> 'operators') x LIMIT 1), 'F116 board carries flights in 30 days and operator phone (CSV)');
RESET ROLE;
INSERT INTO public.fleet_area (id, name, alt, district, state, kind, pop, lat, lon) VALUES (1, 'Kamlānagar', NULL, 'Central Delhi', 'Delhi', 'PPLX', 0, 28.6807, 77.2040),
  (2, 'Kamla Nagar', NULL, 'Ghāziābād', 'Uttar Pradesh', 'PPLX', 0, 28.67, 77.44), (3, 'Mumbai', 'Bombay', 'Mumbai', 'Maharashtra', 'PPLA', 12691836, 19.07, 72.88),
  (4, 'Kedārnāth', 'Kedarnath', 'Rudraprayag', 'Uttarakhand', 'PPL', 0, 30.73, 79.07), (5, 'Old Kamla', NULL, NULL, 'Delhi', 'PPLQ', 0, 28.6, 77.2);
SET ROLE authenticated; SELECT pg_temp.as_('b');
SELECT pg_temp.ok((SELECT jsonb_array_length(r) = 2 AND r @> '[{"name": "Kamlanagar", "area": "Central Delhi"}]' AND r @> '[{"area": "Ghaziabad"}]'
  FROM (SELECT public.api_fleet_area_search(' Kamla  nagar ') r) x), 'F117 area search: "kamla nagar" finds Kamlānagar (accents, spaces, case ignored), shown without accents');
SELECT pg_temp.ok((SELECT public.api_fleet_area_search('kedarnath') -> 0 ->> 'name') = 'Kedarnath' AND (SELECT jsonb_array_length(public.api_fleet_area_search('old kamla'))) = 0,
  'F117b accented hill names found; abandoned places hidden');
SELECT pg_temp.ok((SELECT public.api_fleet_area_search('bombay') -> 0 ->> 'name') = 'Mumbai' AND (SELECT public.api_fleet_area_search('nagar') -> 0 ->> 'name') = 'Kamla Nagar'
  AND (SELECT public.api_fleet_area_search('ka')) = '[]', 'F118 area search: old names, word starts, needs 3 letters');
RESET ROLE;
SELECT pg_temp.fails('SET ROLE anon; SELECT public.api_fleet_area_search(''kamla'')', '%permission denied%', 'F119 area search needs Fleet access');
RESET ROLE;

-- ---------------------------------------------------------------- list update
CREATE TEMP TABLE rows_ AS SELECT jsonb_agg(jsonb_build_object('sno', o.dgca_sno, 'name', o.name, 'address', o.address, 'city', o.city,
    'phones', to_jsonb(o.phones), 'emails', to_jsonb(o.emails), 'aop', o.aop_no, 'valid', o.aop_valid_until,
    'aircraft', (SELECT jsonb_agg(jsonb_build_object('reg', a.reg, 'kind', a.kind, 'model', a.model, 'class', a.class, 'seats', a.seats, 'seats_note', a.seats_note))
                   FROM public.fleet_aircraft a WHERE a.operator_id = o.id AND a.reg <> 'VT-TUS'))) AS r
  FROM public.fleet_operator o;
GRANT SELECT ON rows_ TO authenticated;
SET ROLE authenticated; SELECT pg_temp.as_('a');
SELECT pg_temp.ok((SELECT public.api_fleet_import_preview(r) -> 'gone_aircraft' FROM rows_) = '["VT-TUS"]', 'F70 list update preview shows what left the list');
SELECT public.api_fleet_import_apply(r, '2026-11-30', 'test list') FROM rows_;
RESET ROLE;
SELECT pg_temp.ok((SELECT NOT on_dgca_list FROM public.fleet_aircraft WHERE reg = 'VT-TUS') AND (SELECT count(*) FROM public.fleet_aircraft) = 471
  AND (SELECT count(*) FROM public.fleet_note) >= 1, 'F71 list update keeps history and notes; aircraft that left are marked, not deleted');
RESET ROLE;
