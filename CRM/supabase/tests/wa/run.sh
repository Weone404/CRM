#!/usr/bin/env bash
# Runs the WhatsApp SQL tests on a throwaway local Postgres database.
# Usage: PGHOST=... PGPORT=... PGUSER=postgres ./run.sh      (KEEP=1 keeps the database for debugging)
set -euo pipefail
cd "$(dirname "$0")"
DB=wa_test_$$
psql -q -c "CREATE DATABASE $DB" >/dev/null
if [ "${KEEP:-}" = 1 ]; then echo "database: $DB"; else trap 'psql -q -c "DROP DATABASE IF EXISTS $DB" >/dev/null' EXIT; fi
M=../../../backend/migrations
for f in ../amazon/00_supabase_stub.sql 01_wa_stub.sql $M/150_whatsapp.sql $M/150_whatsapp.sql \
         $M/166_wa_connect.sql $M/166_wa_connect.sql $M/167_wa_templates_v2.sql $M/167_wa_templates_v2.sql \
         $M/168_wa_free_first.sql $M/168_wa_free_first.sql \
         $M/169_wa_profiles.sql $M/169_wa_profiles.sql \
         $M/170_wa_go_live.sql $M/170_wa_go_live.sql \
         $M/171_wa_bot_brain.sql $M/171_wa_bot_brain.sql \
         $M/172_wa_bot_database.sql $M/172_wa_bot_database.sql \
         $M/173_wa_shared_key.sql $M/173_wa_shared_key.sql; do   # each twice: must be re-runnable
  psql -q -X -v ON_ERROR_STOP=1 -d $DB -f "$f" >/dev/null 2>&1 || { echo "FAILED applying $f"; psql -X -v ON_ERROR_STOP=1 -d $DB -f "$f" 2>&1 | grep -m3 ERROR; exit 1; }
done
psql -X -q -t -v ON_ERROR_STOP=1 -d $DB -f 10_wa_tests.sql 2>&1 | grep -E "PASS|FAIL|ERROR|ALL SQL" | sed 's/^.*NOTICE:  //'
psql -X -q -t -v ON_ERROR_STOP=1 -d $DB -f 20_wa_connect_tests.sql 2>&1 | grep -E "PASS|FAIL|ERROR|ALL CONNECT" | sed 's/^.*NOTICE:  //'
psql -X -q -t -v ON_ERROR_STOP=1 -d $DB -f 30_wa_templates_v2_tests.sql 2>&1 | grep -E "PASS|FAIL|ERROR|ALL V2" | sed 's/^.*NOTICE:  //'
psql -X -q -t -v ON_ERROR_STOP=1 -d $DB -f 40_wa_free_first_tests.sql 2>&1 | grep -E "PASS|FAIL|ERROR|ALL FREE" | sed 's/^.*NOTICE:  //'
psql -X -q -t -v ON_ERROR_STOP=1 -d $DB -f 50_wa_profiles_tests.sql 2>&1 | grep -E "PASS|FAIL|ERROR|ALL PROFILE" | sed 's/^.*NOTICE:  //'
psql -X -q -t -v ON_ERROR_STOP=1 -d $DB -f 60_wa_bot_tests.sql 2>&1 | grep -E "PASS|FAIL|ERROR|ALL BOT" | sed 's/^.*NOTICE:  //'
psql -X -q -t -v ON_ERROR_STOP=1 -d $DB -f 70_wa_database_tests.sql 2>&1 | grep -E "PASS|FAIL|ERROR|ALL DATABASE" | sed 's/^.*NOTICE:  //'
psql -X -q -t -v ON_ERROR_STOP=1 -d $DB -f 80_wa_shared_key_tests.sql 2>&1 | grep -E "PASS|FAIL|ERROR|ALL KEY" | sed 's/^.*NOTICE:  //'
psql -q -X -v ON_ERROR_STOP=1 -d $DB -f $M/173_wa_shared_key_down.sql >/dev/null 2>&1 || { echo "FAILED 173 down migration"; exit 1; }
psql -q -X -v ON_ERROR_STOP=1 -d $DB -f $M/172_wa_bot_database_down.sql >/dev/null 2>&1 || { echo "FAILED 172 down migration"; psql -X -d $DB -f $M/172_wa_bot_database_down.sql 2>&1 | grep -m3 ERROR; exit 1; }
psql -q -X -v ON_ERROR_STOP=1 -d $DB -f $M/171_wa_bot_brain_down.sql >/dev/null 2>&1 || { echo "FAILED 171 down migration"; psql -X -d $DB -f $M/171_wa_bot_brain_down.sql 2>&1 | grep -m3 ERROR; exit 1; }
psql -q -X -v ON_ERROR_STOP=1 -d $DB -f $M/170_wa_go_live_down.sql >/dev/null 2>&1 || { echo "FAILED 170 down migration"; exit 1; }
psql -q -X -v ON_ERROR_STOP=1 -d $DB -f $M/169_wa_profiles_down.sql >/dev/null 2>&1 || { echo "FAILED 169 down migration"; psql -X -d $DB -f $M/169_wa_profiles_down.sql 2>&1 | grep -m3 ERROR; exit 1; }
psql -q -X -v ON_ERROR_STOP=1 -d $DB -f $M/168_wa_free_first_down.sql >/dev/null 2>&1 || { echo "FAILED 168 down migration"; psql -X -d $DB -f $M/168_wa_free_first_down.sql 2>&1 | grep -m3 ERROR; exit 1; }
psql -q -X -v ON_ERROR_STOP=1 -d $DB -f $M/167_wa_templates_v2_down.sql >/dev/null 2>&1 || { echo "FAILED 167 down migration"; exit 1; }
# 166's down migration brings back the 150 versions of the functions it replaced; then 150's removes everything.
psql -q -X -v ON_ERROR_STOP=1 -d $DB -f $M/166_wa_connect_down.sql >/dev/null 2>&1 || { echo "FAILED 166 down migration"; psql -X -v ON_ERROR_STOP=1 -d $DB -f $M/166_wa_connect_down.sql 2>&1 | grep -m3 ERROR; exit 1; }
psql -X -q -t -d $DB -c "SELECT CASE WHEN to_regprocedure('public.svc_wa_secrets()') IS NOT NULL AND to_regprocedure('public.svc_wa_connect_save(jsonb)') IS NULL
  AND NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'wa_number' AND column_name = 'token_name') THEN 'PASS C35 166 down migration restores 150' ELSE 'FAIL C35 166 down migration' END"
psql -q -X -v ON_ERROR_STOP=1 -d $DB -f $M/150_whatsapp_down.sql >/dev/null 2>&1 || { echo "FAILED down migration"; exit 1; }
psql -X -q -t -d $DB -c "SELECT CASE WHEN to_regclass('public.wa_contact') IS NULL AND to_regclass('public.lead') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname IN ('wa_lead_in', 'wa_ads_lead_in')) THEN 'PASS W95 down migration removes WhatsApp, keeps Leads' ELSE 'FAIL W95 down migration' END"
