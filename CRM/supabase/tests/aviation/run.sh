#!/usr/bin/env bash
# Runs the Aviation auctions SQL tests (migration 165) on a throwaway local Postgres database.
# Usage: PGHOST=... PGPORT=... PGUSER=postgres ./run.sh
set -euo pipefail
cd "$(dirname "$0")"
M=../../../backend/migrations
DB=aviation_test_$$
psql -q -c "CREATE DATABASE $DB" >/dev/null
trap 'psql -q -c "DROP DATABASE IF EXISTS $DB" >/dev/null' EXIT
psql -q -X -v ON_ERROR_STOP=1 -d $DB -f ../amazon/00_supabase_stub.sql >/dev/null
# What production already has and 161 uses: tasks, phone subscriptions, Vault page helpers.
psql -q -X -v ON_ERROR_STOP=1 -d $DB >/dev/null <<'SQL'
CREATE TABLE public.task (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), title text, description text, assigned_to uuid, created_by uuid,
  status text, due_date timestamptz, created_at timestamptz DEFAULT now());
CREATE TABLE public.amazon_push_subs (id bigserial PRIMARY KEY, employee_id uuid, endpoint text, p256dh text, auth text);
CREATE FUNCTION crm_private.vault_meta(p_name text, p_reveal boolean DEFAULT false) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT coalesce((SELECT jsonb_build_object('set', true, 'last4', right(d.decrypted_secret, 4)) || CASE WHEN p_reveal THEN jsonb_build_object('value', d.decrypted_secret) ELSE '{}'::jsonb END
    FROM vault.decrypted_secrets d WHERE d.name = p_name LIMIT 1), jsonb_build_object('set', false)) $$;
CREATE FUNCTION public.api_vault_overview() RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$ SELECT '{"old_entry": true}'::jsonb $$;
GRANT EXECUTE ON FUNCTION public.api_vault_overview() TO authenticated;
GRANT SELECT ON public.task TO authenticated;   -- only so the test can read the reminder it checks
SQL
for f in $M/161_tenders.sql $M/162_tenders_ux.sql $M/163_tenders_list.sql $M/165_aviation_auctions.sql $M/165_aviation_auctions.sql; do   # 165 twice: re-runnable
  psql -q -X -v ON_ERROR_STOP=1 -d $DB -f "$f" >/dev/null 2>&1 || { echo "FAILED applying $f"; psql -X -v ON_ERROR_STOP=1 -d $DB -f "$f" 2>&1 | grep -m3 ERROR; exit 1; }
done
psql -X -q -t -v ON_ERROR_STOP=1 -d $DB -f 10_aviation_tests.sql 2>&1 | grep -E "PASS|FAIL|ERROR|ALL AVIATION" | sed 's/^.*NOTICE:  //'
psql -q -X -v ON_ERROR_STOP=1 -d $DB -f $M/165_aviation_auctions_down.sql >/dev/null 2>&1 || { echo "FAILED down"; psql -X -d $DB -f $M/165_aviation_auctions_down.sql 2>&1 | grep -m3 ERROR; exit 1; }
psql -X -q -t -d $DB -c "SELECT CASE WHEN to_regclass('public.av_auction') IS NULL AND to_regclass('public.td_tender') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname LIKE '%\_av\_%' OR proname LIKE 'av\_%') AND (public.api_vault_overview() ? 'tenderdetail')
  AND NOT (public.api_vault_overview() ? 'aviation_auctions') THEN 'PASS A99 down migration removes Aviation auctions only' ELSE 'FAIL A99 down migration' END"
