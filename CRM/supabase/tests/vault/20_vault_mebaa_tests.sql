-- 159 MEBAA on the Vault page: VT-MB01-03. Runs after 10_vault_tests.sql on the same database (159 applied after 111).
\set QUIET on
SET client_min_messages = warning;
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean, name text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAIL %', name; END IF; RAISE NOTICE 'PASS %', name; END $$;
CREATE OR REPLACE FUNCTION pg_temp.as_(who text) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-00000000000' || who, false) $$;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA pg_temp TO authenticated;
SET client_min_messages = notice;
SET ROLE authenticated; SELECT pg_temp.as_('a');
SELECT pg_temp.ok(NOT (public.api_vault_overview()->'mebaa'->'smtp_password'->>'set')::boolean, 'VT-MB01 MEBAA group listed, password not saved yet');
SELECT public.api_mebaa_sender_save('{"username": "nitin@weoneaviation.in", "host": "host2.dnsinweb.com"}', 'mebaa-pass-7788');
SELECT pg_temp.ok(public.api_vault_overview()->'mebaa'->'smtp_password'->>'last4' = '7788' AND public.api_vault_overview()->'mebaa'->>'username' = 'nitin@weoneaviation.in'
  AND position('mebaa-pass' IN public.api_vault_overview()::text) = 0, 'VT-MB02 MEBAA mailbox password shows as last 4 only');
RESET ROLE;   -- the previous overview is private; same signed-in Admin
SELECT pg_temp.ok((SELECT count(*) FROM jsonb_object_keys(public.api_vault_overview() - 'mebaa')) = (SELECT count(*) FROM jsonb_object_keys(public.api_vault_overview_pre159()))
  AND (public.api_vault_overview() - 'mebaa') = public.api_vault_overview_pre159(), 'VT-MB03 every existing group is unchanged');
RESET ROLE;
SELECT 'ALL VAULT MEBAA CHECKS PASSED';
