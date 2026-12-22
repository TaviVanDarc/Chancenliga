#!/usr/bin/env bash
# Baut eine frische lokale Testdatenbank aus allen Migrationen und führt die SQL-Tests aus.
# Voraussetzung: lokaler PostgreSQL-Server (getestet mit 16) mit Erweiterung pgcrypto.
# Aufruf: tests/run_sql_tests.sh [bis]   bis = höchste Migrationsnummer (Standard: 31 = alles)
set -euo pipefail
cd "$(dirname "$0")/.."
: "${PGHOST:=/tmp/pg}"; : "${PGUSER:=postgres}"; : "${TESTDB:=chancenliga_test}"; BIS="${1:-32}"
export PGHOST PGUSER
P="psql -v ON_ERROR_STOP=1 -q -d $TESTDB"
psql -q -d postgres -c "drop database if exists $TESTDB" -c "create database $TESTDB"
$P -f tests/sql/00_supabase_mock.sql
# Jede Testdatei läuft direkt nach der Migration, deren Stand sie prüft
# (20–33: bis 15, 34: 16, 35: 17, 36: 18, 37: 19, 38: 20, 39: 21, 40: 22, 41: 23, 42: 24, 43: 25, 44: 26, 45: 27, 46: 28, 47: 29, 48: 30, 49: 31). So prüfen ältere Tests das Verhalten
# ihrer Version, auch wenn spätere Migrationen es bewusst ändern (z. B. Schlagzeilen ab 1.0).
need_of() { case "$1" in 34) echo 16 ;; 35) echo 17 ;; 36) echo 18 ;; 37) echo 19 ;; 38) echo 20 ;; 39) echo 21 ;; 40) echo 22 ;; 41) echo 23 ;; 42) echo 24 ;; 43) echo 25 ;; 44) echo 26 ;; 45) echo 27 ;; 46) echo 28 ;; 47) echo 29 ;; 48) echo 30 ;; 49) echo 31 ;; 50) echo 32 ;; 51) echo 19b ;; *) echo 15 ;; esac; }
run_tests_for() {
  for t in tests/sql/[2-9]*_tests*.sql; do
    n=$(basename "$t" | cut -d_ -f1)
    [ "$(need_of "$n")" = "$1" ] || continue
    $P -f "$t" 2>&1 | grep -E "FAIL|ERROR" || true
  done
}
helpers_loaded=0
for f in sql/migrations/chancenliga_*.sql; do
  key=$(basename "$f" | cut -d_ -f2); n=${key%%[a-z]*}; n=$((10#$n))
  [ "$n" -gt "$BIS" ] && continue
  case "$n" in
    6|13) continue ;;   # 06 braucht Supabase Storage, 13 braucht pg_cron (beide nur in Supabase)
  esac
  $P -f "$f" >/dev/null
  # ab 04 sind die Migrationen wiederholbar; zweiter Lauf prüft das (01–03 sind es nicht)
  [ "$n" -ge 4 ] && $P -f "$f" >/dev/null
  if [ "$n" -ge 15 ]; then
    [ "$helpers_loaded" = 1 ] || { $P -f tests/sql/10_helpers.sql; helpers_loaded=1; }
    run_tests_for "$key"
  fi
done
psql -d "$TESTDB" -tAX -c "select 'bestanden: ' || count(*) filter (where ok) || ', fehlgeschlagen: ' || count(*) filter (where not ok) from t.results"
test "$(psql -d "$TESTDB" -tAX -c "select count(*) from t.results where not ok")" = "0"
