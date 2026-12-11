-- Aviation auctions (migration 165) tests. Run by run.sh on a throwaway database after the Supabase stub and 161-163.
\set ON_ERROR_STOP 1
SET client_min_messages = notice;
CREATE OR REPLACE FUNCTION pg_temp.ok(c boolean, name text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF c THEN RAISE NOTICE 'PASS %', name; ELSE RAISE NOTICE 'FAIL %', name; END IF; END $$;
CREATE OR REPLACE FUNCTION pg_temp.as_user(uid uuid) RETURNS void LANGUAGE plpgsql AS $$
BEGIN PERFORM set_config('request.jwt.claim.sub', coalesce(uid::text, ''), false); END $$;
CREATE OR REPLACE FUNCTION pg_temp.err(q text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE q; RETURN 'none'; EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE; END $$;

INSERT INTO public.employee (id, name, department, auth_user_id) VALUES
  ('00000000-0000-0000-0000-0000000000a1', 'Admin One', 'Admin', '10000000-0000-0000-0000-0000000000a1'),
  ('00000000-0000-0000-0000-0000000000b1', 'Staff Granted', 'Sales', '10000000-0000-0000-0000-0000000000b1'),
  ('00000000-0000-0000-0000-0000000000c1', 'Staff Plain', 'Sales', '10000000-0000-0000-0000-0000000000c1');
INSERT INTO public.td_access (employee_id) VALUES ('00000000-0000-0000-0000-0000000000b1');
INSERT INTO public.amazon_push_subs (employee_id, endpoint, p256dh, auth) VALUES ('00000000-0000-0000-0000-0000000000b1', 'https://push.example/1', 'k', 'a');

DO $$ DECLARE r jsonb; rid bigint; today date := crm_private.td_today(); BEGIN
  r := public.svc_av_run_begin('official'); rid := (r->>'run_id')::bigint;
  PERFORM pg_temp.ok(rid IS NOT NULL, 'A01 official run starts');
  PERFORM pg_temp.ok((public.svc_av_run_begin('official')->>'skip')::boolean, 'A02 second run while one is running is skipped');
  r := public.svc_av_save(rid, 'gsa', jsonb_build_array(
    jsonb_build_object('source_key', '4-1-QSC-I-27-116/001', 'title', '1983 Cessna U206G, SN: U20606755 (N9934Z)', 'asset_type', 'aircraft',
      'country', 'US', 'location', 'Fort Worth, TX', 'seller', 'Drug Enforcement Administration', 'seller_type', 'government',
      'closes_on', (today + 13)::text, 'official_url', 'https://www.gsaauctions.gov/auctions/preview/1', 'dedup_key', 'N9934Z',
      'contact_email', 'officer@dea.gov', 'verified', true),
    jsonb_build_object('source_key', '3-1-QSC-I-27-120/013', 'title', 'Aircraft Tow Bars 2EA', 'asset_type', 'ground_equipment',
      'country', 'US', 'seller', 'Air Force', 'closes_on', (today + 5)::text, 'official_url', 'https://www.gsaauctions.gov/auctions/preview/2',
      'verified', false),
    jsonb_build_object('source_key', 'bad', 'title', 'no link', 'official_url', 'ftp://x')));
  PERFORM pg_temp.ok((r->>'new')::int = 2, 'A03 two new auctions saved, item without an http link ignored');
  r := public.svc_av_save(rid, 'gsa', jsonb_build_array(
    jsonb_build_object('source_key', '4-1-QSC-I-27-116/001', 'title', '1983 Cessna U206G, SN: U20606755 (N9934Z)', 'asset_type', 'aircraft',
      'closes_on', (today + 15)::text, 'official_url', 'https://www.gsaauctions.gov/auctions/preview/1', 'verified', true)));
  PERFORM pg_temp.ok((r->>'new')::int = 0 AND (r->>'updated')::int = 1, 'A04 seeing it again updates, no duplicate');
  PERFORM pg_temp.ok(EXISTS (SELECT 1 FROM public.av_history h JOIN public.av_auction a ON a.id = h.auction_id
                              WHERE a.source_key = '4-1-QSC-I-27-116/001' AND h.field = 'closes_on'), 'A05 closing-date change is kept in history');
  r := public.svc_av_save(rid, 'web', jsonb_build_array(
    jsonb_build_object('source_key', 'https://example-auctions.com/lot/9', 'title', 'Cessna 206 N9934Z', 'asset_type', 'aircraft',
      'closes_on', (today + 14)::text, 'official_url', 'https://example-auctions.com/lot/9', 'dedup_key', 'n-9934z')));
  PERFORM pg_temp.ok((r->>'new')::int = 0 AND (SELECT duplicate_of IS NOT NULL FROM public.av_auction WHERE source = 'web'),
    'A06 same aircraft from another site is linked as a duplicate, not a new auction');
  r := public.svc_av_save(rid, 'ibbi', jsonb_build_array(
    jsonb_build_object('source_key', 'LiqAN_old', 'title', 'Aircraft parts inventory', 'asset_type', 'parts', 'country', 'IN',
      'seller', 'Jet Airways (India) Limited (in liquidation)', 'closes_on', (today - 1)::text, 'reserve_price', 85714546, 'currency', 'INR',
      'official_url', 'https://ibbi.gov.in/uploads/x.pdf', 'verified', true)));
  r := public.svc_av_run_finish(rid, 'ok');
  PERFORM pg_temp.ok((r->>'new_verified')::int = 1 AND r->'push'->>'title' = 'New aviation auction'
    AND jsonb_array_length(r->'push'->'subs') = 1, 'A07 push only for new, verified, live auctions, to Tenders people');
  PERFORM pg_temp.ok((public.svc_av_run_begin('official')->>'skip')::boolean, 'A08 official check runs once a day');
  PERFORM pg_temp.ok((public.svc_av_run_begin('manual')->>'run_id') IS NOT NULL, 'A09 manual check still allowed');
END $$;

-- browser side
SELECT pg_temp.as_user('10000000-0000-0000-0000-0000000000c1');
SELECT pg_temp.ok(pg_temp.err('SELECT public.api_av_list()') = 'PT403', 'A10 staff without Tenders access cannot list');
SELECT pg_temp.as_user('10000000-0000-0000-0000-0000000000b1');
SELECT pg_temp.ok((public.api_av_list()->>'total')::int = 2, 'A11 live list: 2 (duplicate hidden, closed hidden)');
SELECT pg_temp.ok((public.api_av_list('{"status":"all"}')->>'total')::int = 3, 'A12 all: closed one shows');
SELECT pg_temp.ok((public.api_av_list('{"verified":true}')->>'total')::int = 1, 'A13 verified-only filter');
SELECT pg_temp.ok((public.api_av_list('{"region":"USA","asset_type":"aircraft"}')->>'total')::int = 1, 'A14 region + type filter');
SELECT pg_temp.ok((public.api_av_list('{"within":7}')->>'total')::int = 1, 'A15 closing-within filter');
SELECT pg_temp.ok((public.api_av_list('{"q":"cessna"}')->'rows'->0->>'also_listed')::int = 1, 'A16 search, and the card knows it is also listed elsewhere');
SELECT pg_temp.ok((public.api_av_meta()->>'live')::int = 2 AND (public.api_av_meta()->'by_region'->>'USA')::int = 2, 'A17 meta counts');
SELECT pg_temp.ok((public.api_av_summary()->>'new_today')::int = 3, 'A18 Home summary');
DO $$ DECLARE aid bigint := (SELECT x.id FROM public.av_auction x WHERE x.source_key = '4-1-QSC-I-27-116/001'); r jsonb; BEGIN
  PERFORM pg_temp.ok((public.api_av_get(aid)->'duplicates'->0->>'source') = 'web', 'A19 detail shows the other listing');
  PERFORM pg_temp.ok(NOT (crm_private.av_row((SELECT a FROM public.av_auction a WHERE a.id = aid))->>'is_new')::boolean, 'A20 opened = no longer new for me');
  PERFORM pg_temp.ok(pg_temp.err(format('SELECT public.api_av_save(%s, ''{"stage":"skipped"}'')', aid)) = 'PT422', 'A21 skipping needs a reason');
  r := public.api_av_save(aid, '{"stage":"interested"}');
  PERFORM pg_temp.ok((r->>'task_created')::boolean AND (SELECT count(*) FROM public.task) = 1, 'A22 Interested creates a reminder task');
  PERFORM pg_temp.ok(pg_temp.err(format('SELECT public.api_av_draft_save(%s, ''not-an-email'', ''Hi'', ''Body'')', aid)) = 'PT422', 'A23 bad email rejected');
  r := public.api_av_draft_save(aid, 'officer@dea.gov', 'Inquiry: Cessna U206G', 'Dear Sir/Madam, ...');
  PERFORM pg_temp.ok((SELECT count(*) FROM public.av_draft) = 1
    AND (SELECT last_draft_at IS NOT NULL FROM public.av_contact WHERE org = 'Drug Enforcement Administration'), 'A24 draft stored, contact marked');
  PERFORM pg_temp.ok(jsonb_array_length(public.api_av_contacts()) = 3 AND public.api_av_contacts()->0->>'org' = 'Drug Enforcement Administration',
    'A25 contacts list, latest drafted first');
END $$;
SELECT pg_temp.ok(pg_temp.err('SELECT public.api_av_refresh_claim()') = 'PT403', 'A26 only managers can check now');
SELECT pg_temp.ok(pg_temp.err('SELECT public.api_av_gsa_key_save(''abc'')') = 'PT403', 'A27 only Admin can save the GSA key');
SELECT pg_temp.as_user('10000000-0000-0000-0000-0000000000a1');
SELECT pg_temp.ok(pg_temp.err('SELECT public.api_av_refresh_claim()') = 'PT429', 'A28 check now at most once an hour');
SELECT pg_temp.ok(pg_temp.err('SELECT public.api_av_gsa_key_save(''short'')') = 'PT422', 'A29 malformed key rejected');
SELECT public.api_av_gsa_key_save('abcdefghijklmnopqrstuvwxyz0123456789ABCD');
SELECT pg_temp.ok((public.api_vault_overview()->'aviation_auctions'->'gsa_key'->>'set')::boolean
  AND (public.svc_av_secrets()->>'gsa_key') LIKE 'abcd%' AND public.api_vault_overview() ? 'tenderdetail', 'A30 key on the Vault page, earlier entries kept');
SELECT public.api_av_gsa_key_remove();
SELECT pg_temp.ok(NOT (public.api_vault_overview()->'aviation_auctions'->'gsa_key'->>'set')::boolean, 'A31 key removed');
DO $$ DECLARE r jsonb; rid bigint; BEGIN
  rid := (SELECT max(id) FROM public.av_run);
  PERFORM public.svc_av_save(rid, 'news', '[{"source_key":"g1","title":"Bangladesh to sell five ATR 72 as scrap","asset_type":"aircraft","official_url":"https://news.google.com/a1","verified":false,"verify_note":"Unverified lead (news): X","extra":{"lead":true,"news":true,"outlet":"X"}}]');
  PERFORM pg_temp.ok(NOT EXISTS (SELECT 1 FROM public.av_contact WHERE org IS NULL OR org = 'X') AND (SELECT count(*) FROM public.av_auction WHERE source = 'news') = 1,
    'A34 news lead saved, not added as a seller');
  PERFORM public.svc_av_save(rid, 'web', '[{"source_key":"https://caab.gov.bd/sale/1","title":"Sale of five ATR 72 aircraft as scrap","official_url":"https://caab.gov.bd/sale/1","verified":true,"extra":{"news_url":"https://news.google.com/a1"}}]');
  PERFORM pg_temp.ok((SELECT duplicate_of IS NOT NULL FROM public.av_auction WHERE source = 'news'), 'A35 official notice found for a news lead: the lead folds into it');
END $$;
SELECT pg_temp.ok(crm_private.av_region('ae') = 'Middle East & Asia' AND crm_private.av_region('GB') = 'UK & Europe'
  AND crm_private.av_region(NULL) = 'Other', 'A32 regions');
SET ROLE anon;
SELECT pg_temp.ok(pg_temp.err('SELECT public.svc_av_run_begin(''official'')') = '42501', 'A33 browser roles cannot call svc functions');
RESET ROLE;
DO $$ BEGIN RAISE NOTICE 'ALL AVIATION TESTS RAN'; END $$;
