#!/usr/bin/env bash
# Runs the MEBAA SQL tests on a throwaway local Postgres database.
# Usage: PGHOST=... PGPORT=... PGUSER=postgres ./run.sh
set -euo pipefail
cd "$(dirname "$0")"
M=../../../backend/migrations
DB=mebaa_test_$$
psql -q -c "CREATE DATABASE $DB" >/dev/null
trap 'psql -q -c "DROP DATABASE IF EXISTS $DB" >/dev/null' EXIT
for f in ../amazon/00_supabase_stub.sql $M/159_mebaa.sql $M/159b_mebaa_seed.sql $M/159_mebaa.sql $M/159b_mebaa_seed.sql; do   # twice: must be re-runnable
  psql -q -X -v ON_ERROR_STOP=1 -d $DB -f "$f" >/dev/null 2>&1 || { echo "FAILED applying $f"; psql -X -v ON_ERROR_STOP=1 -d $DB -f "$f" 2>&1 | grep -m3 ERROR; exit 1; }
done
psql -X -q -t -v ON_ERROR_STOP=1 -d $DB -f 10_mebaa_tests.sql 2>&1 | grep -E "PASS|FAIL|ERROR|ALL MEBAA" | sed 's/^.*NOTICE:  //'
psql -q -X -v ON_ERROR_STOP=1 -d $DB -f $M/159_mebaa_down.sql >/dev/null 2>&1 || { echo "FAILED down migration"; exit 1; }
psql -X -q -t -d $DB -c "SELECT CASE WHEN to_regclass('public.mebaa_companies') IS NULL AND to_regclass('public.employee') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname LIKE '%mebaa%') THEN 'PASS M99 down migration removes MEBAA only' ELSE 'FAIL M99 down migration' END"
# The seed alone first (as on production, where 159b may have run before 159), then 159: must still work.
DB2=mebaa_test2_$$
psql -q -c "CREATE DATABASE $DB2" >/dev/null
trap 'psql -q -c "DROP DATABASE IF EXISTS $DB" >/dev/null; psql -q -c "DROP DATABASE IF EXISTS $DB2" >/dev/null' EXIT
for f in ../amazon/00_supabase_stub.sql $M/159b_mebaa_seed.sql $M/159_mebaa.sql; do
  psql -q -X -v ON_ERROR_STOP=1 -d $DB2 -f "$f" >/dev/null 2>&1 || { echo "FAILED applying $f after the seed"; psql -X -v ON_ERROR_STOP=1 -d $DB2 -f "$f" 2>&1 | grep -m3 ERROR; exit 1; }
done
psql -X -q -t -d $DB2 -c "SELECT CASE WHEN (SELECT count(*) FROM public.mebaa_companies) = 128
  AND EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'mebaa_email_log_status_check' AND pg_get_constraintdef(oid) LIKE '%sending%')
  AND NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'mebaa_meetings_meet_date_check')
  THEN 'PASS M98 seed first, then 159: upgrades in place' ELSE 'FAIL M98 seed first, then 159' END"
