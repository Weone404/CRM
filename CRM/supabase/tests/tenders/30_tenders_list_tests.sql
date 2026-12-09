-- Tenders 163 tests: tiles and list agree.
\set ON_ERROR_STOP 1
CREATE OR REPLACE FUNCTION pg_temp.ok(c boolean, name text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF c THEN RAISE NOTICE 'PASS %', name; ELSE RAISE NOTICE 'FAIL %', name; END IF; END $$;
UPDATE public.td_tender SET first_seen = now() - interval '3 days' WHERE tdr = 58868641;
INSERT INTO public.td_tender (tdr, title, closing_date, stage, skip_reason) VALUES (70000003, 'Closing soon but skipped', crm_private.td_today() + 1, 'skipped', 'x');
SELECT set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-0000000000a1', false);
SET ROLE authenticated;
DO $$ DECLARE m jsonb := public.api_td_meta(); BEGIN
  PERFORM pg_temp.ok((public.api_td_list('{"new_today":true,"show_hidden":true}')->>'total')::int = (m->'counts'->>'new_today')::int
    OR (m->'counts'->>'new_today')::int = (public.api_td_list('{"new_today":true}')->>'total')::int, 'L01 New today tile = list');
  PERFORM pg_temp.ok((public.api_td_list('{"within":2,"open_only":true}')->>'total')::int = (m->'counts'->>'closing_48h')::int, 'L02 Closing in 48h tile = list');
  PERFORM pg_temp.ok((public.api_td_list('{"auction":true}')->>'total')::int = (m->'counts'->>'auctions')::int, 'L03 Auctions tile = list');
  PERFORM pg_temp.ok((public.api_td_list('{"new_only":true}')->>'total')::int = (m->'counts'->>'unseen')::int, 'L04 Not opened yet tile = list');
  PERFORM pg_temp.ok((public.api_td_list('{}')->>'total')::int = (m->'counts'->>'live')::int, 'L05 Live tile = list');
END $$;
RESET ROLE;
SELECT 'ALL TENDERS LIST TESTS RAN';
