#!/usr/bin/env bash
# Runs the Fleet SQL tests on a throwaway local Postgres database.
# Usage: PGHOST=... PGPORT=... PGUSER=postgres ./run.sh
set -euo pipefail
cd "$(dirname "$0")"
DB=fleet_test_$$
psql -q -c "CREATE DATABASE $DB" >/dev/null
trap 'psql -q -c "DROP DATABASE IF EXISTS $DB" >/dev/null' EXIT
for f in ../amazon/00_supabase_stub.sql ../../../backend/migrations/156_fleet.sql ../../../backend/migrations/156_fleet.sql \
         ../../../backend/migrations/156b_fleet_seed.sql ../../../backend/migrations/156b_fleet_seed.sql; do   # both twice: must be re-runnable
  psql -q -X -v ON_ERROR_STOP=1 -d $DB -f "$f" >/dev/null 2>&1 || { echo "FAILED applying $f"; psql -X -v ON_ERROR_STOP=1 -d $DB -f "$f" 2>&1 | grep -m3 ERROR; exit 1; }
done
psql -X -q -t -v ON_ERROR_STOP=1 -d $DB -f 10_fleet_tests.sql 2>&1 | grep -E "PASS|FAIL|ERROR" | sed 's/^.*NOTICE:  //'
psql -q -X -v ON_ERROR_STOP=1 -d $DB -f ../../../backend/migrations/156_fleet_down.sql >/dev/null 2>&1 || { echo "FAILED down migration"; exit 1; }
psql -X -q -t -d $DB -c "SELECT CASE WHEN to_regclass('public.fleet_aircraft') IS NULL AND to_regclass('public.employee') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname LIKE 'api_fleet_%') THEN 'PASS F99 down migration removes Fleet only' ELSE 'FAIL F99 down migration' END"
