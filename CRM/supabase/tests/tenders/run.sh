#!/usr/bin/env bash
# Runs the Tenders SQL tests (migration 161) on a throwaway local Postgres database.
# Usage: PGHOST=... PGPORT=... PGUSER=postgres ./run.sh
set -euo pipefail
cd "$(dirname "$0")"
M=../../../backend/migrations
DB=tenders_test_$$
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
for f in $M/161_tenders.sql $M/162_tenders_ux.sql $M/163_tenders_list.sql $M/161_tenders.sql $M/162_tenders_ux.sql $M/163_tenders_list.sql; do   # twice: must be re-runnable
  psql -q -X -v ON_ERROR_STOP=1 -d $DB -f "$f" >/dev/null 2>&1 || { echo "FAILED applying $f"; psql -X -v ON_ERROR_STOP=1 -d $DB -f "$f" 2>&1 | grep -m3 ERROR; exit 1; }
done
for t in 10_tenders_tests.sql 20_tenders_ux_tests.sql 30_tenders_list_tests.sql; do
  psql -X -q -t -v ON_ERROR_STOP=1 -d $DB -f $t 2>&1 | grep -E "PASS|FAIL|ERROR|ALL TENDERS" | sed 's/^.*NOTICE:  //'
done
for f in $M/162_tenders_ux_down.sql $M/161_tenders.sql $M/161_tenders_down.sql; do
  psql -q -X -v ON_ERROR_STOP=1 -d $DB -f $f >/dev/null 2>&1 || { echo "FAILED down step $f"; psql -X -v ON_ERROR_STOP=1 -d $DB -f $f 2>&1 | grep -m3 ERROR; exit 1; }
done
psql -X -q -t -d $DB -c "SELECT CASE WHEN to_regclass('public.td_tender') IS NULL AND to_regclass('public.task') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname LIKE '%\_td\_%' OR proname LIKE 'td\_%') AND public.api_vault_overview() = '{\"old_entry\": true}'
  THEN 'PASS T99 down migration removes Tenders only and restores the Vault page' ELSE 'FAIL T99 down migration' END"
