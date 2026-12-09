-- Tenders 162 tests (files, changed badge, hide words, auctions). Runs after 10_tenders_tests.sql data.
\set ON_ERROR_STOP 1
CREATE OR REPLACE FUNCTION pg_temp.ok(c boolean, name text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF c THEN RAISE NOTICE 'PASS %', name; ELSE RAISE NOTICE 'FAIL %', name; END IF; END $$;
SELECT pg_temp.ok(crm_private.td_url_decode('https%3A%2F%2Fwww.tenderfiles.com%2F%2FA%3FFileName%3Dx.pdf') = 'https://www.tenderfiles.com//A?FileName=x.pdf', 'U01 url decode');
SELECT pg_temp.ok((crm_private.td_docs('[{"name":"scan.JPG","path":"/RegisterUser/DownloadDocument/1?servicetypeid=1&userid=9&filepath=https%3A%2F%2Fwww.tenderfiles.com%2F%2FT%2F1%3FFileName%3Dscan.JPG"},
  {"name":"b.pdf","path":"/RegisterUser/DownloadDocument/1?filepath=https%3A%2F%2Fevil.example%2Fb.pdf"}]')) =
  '[{"url": "https://www.tenderfiles.com//T/1?FileName=scan.JPG", "kind": "image", "name": "scan.JPG", "description": null}]'::jsonb, 'U02 direct file links, kind, other hosts dropped');
INSERT INTO public.td_tender (tdr, title, closing_date, bidding_type) VALUES (70000001, 'E-Auction Of Scrap Aircraft Parts', crm_private.td_today() + 5, 'Auction'),
  (70000002, 'Book Isbn 978 Aircraft Monograph', crm_private.td_today() + 5, 'Open Tender');
INSERT INTO public.td_tender_history (tdr, field, old_value, new_value) VALUES (70000001, 'value', '1 Lakh', '2 Lakh');
SELECT pg_temp.ok((SELECT changed_at IS NOT NULL FROM public.td_tender WHERE tdr = 70000001), 'U03 TenderDetail change marks changed_at');
SELECT set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-0000000000a1', false);
SET ROLE authenticated;
DO $$ DECLARE r jsonb; BEGIN
  PERFORM public.api_td_mute_save(ARRAY['isbn', ' Book ', 'x']);
  PERFORM pg_temp.ok(public.api_td_meta()->'mute_words' = '["book", "isbn"]'::jsonb, 'U04 hide words saved, trimmed, too short dropped');
  r := public.api_td_list('{"status":"all"}');
  PERFORM pg_temp.ok(NOT (r->'rows')::text LIKE '%70000002%' AND (r->>'hidden')::int = 1, 'U05 hidden tender out of list, counted as hidden');
  PERFORM pg_temp.ok((public.api_td_list('{"status":"all","show_hidden":true}')->>'hidden')::int = 0, 'U06 show hidden');
  PERFORM pg_temp.ok((public.api_td_list('{"q":"isbn"}')->>'total')::int = 1, 'U07 search still finds hidden ones');
  r := public.api_td_list('{"auction":true}');
  PERFORM pg_temp.ok((r->>'total')::int = 1 AND (r->'rows'->0->>'auction')::boolean, 'U08 auctions only');
  PERFORM pg_temp.ok((r->'rows'->0->>'is_new')::boolean AND NOT (r->'rows'->0->>'changed')::boolean, 'U09 never opened = new, not changed');
  PERFORM public.api_td_tender(70000001);
  PERFORM pg_temp.ok(NOT (public.api_td_list('{"auction":true}')->'rows'->0->>'is_new')::boolean, 'U10 opened = not new');
END $$;
RESET ROLE;
UPDATE public.td_seen SET seen_at = now() - interval '1 hour' WHERE tdr = 70000001;
INSERT INTO public.td_tender_history (tdr, field, old_value, new_value) VALUES (70000001, 'closing_date', '2030-01-01', '2030-01-05');
SET ROLE authenticated;
DO $$ BEGIN
  PERFORM pg_temp.ok((public.api_td_list('{"auction":true}')->'rows'->0->>'changed')::boolean, 'U11 change after last open = Changed badge');
  PERFORM pg_temp.ok(public.api_td_tender(70000001)->>'changed_since' IS NOT NULL, 'U12 panel says since when');
  PERFORM pg_temp.ok(NOT (public.api_td_list('{"auction":true}')->'rows'->0->>'changed')::boolean, 'U13 opening clears Changed');
END $$;
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-0000000000b1', false);
SET ROLE authenticated;
DO $$ BEGIN
  BEGIN PERFORM public.api_td_mute_save(ARRAY['abc']); PERFORM pg_temp.ok(false, 'U14');
  EXCEPTION WHEN OTHERS THEN PERFORM pg_temp.ok(SQLSTATE = 'PT403', 'U14 view-only staff cannot change hide words'); END;
END $$;
RESET ROLE;
SELECT 'ALL TENDERS UX TESTS RAN';
