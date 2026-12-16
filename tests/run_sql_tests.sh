#!/usr/bin/env bash
# Baut eine frische lokale Testdatenbank aus allen Migrationen und führt die SQL-Tests aus.
# Voraussetzung: lokaler PostgreSQL-Server (getestet mit 16) mit Erweiterung pgcrypto.
# Aufruf: tests/run_sql_tests.sh [bis]   bis = höchste Migrationsnummer (Standard: 18 = alles)
set -euo pipefail
cd "$(dirname "$0")/.."
: "${PGHOST:=/tmp/pg}"; : "${PGUSER:=postgres}"; : "${TESTDB:=chancenliga_test}"; BIS="${1:-18}"
export PGHOST PGUSER
P="psql -v ON_ERROR_STOP=1 -q -d $TESTDB"
psql -q -d postgres -c "drop database if exists $TESTDB" -c "create database $TESTDB"
$P -f tests/sql/00_supabase_mock.sql
for f in sql/migrations/chancenliga_*.sql; do
  n=$(basename "$f" | cut -d_ -f2)
  [ "$((10#$n))" -gt "$BIS" ] && continue
  case "$n" in
    06|13) continue ;;   # 06 braucht Supabase Storage, 13 braucht pg_cron (beide nur in Supabase)
  esac
  $P -f "$f" >/dev/null
  # ab 04 sind die Migrationen wiederholbar; zweiter Lauf prüft das (01–03 sind es nicht)
  [ "$((10#$n))" -ge 4 ] && $P -f "$f" >/dev/null
done
$P -f tests/sql/10_helpers.sql
for t in tests/sql/2*_tests*.sql tests/sql/3*_tests*.sql; do
  n=$(basename "$t" | cut -d_ -f1)
  # 34 testet Migration 16, 35 Migration 17, 36 Migration 18
  case "$n" in 34) need=16 ;; 35) need=17 ;; 36) need=18 ;; *) need=0 ;; esac
  [ "$BIS" -lt "$need" ] && continue
  $P -f "$t" 2>&1 | grep -E "FAIL" || true
done
psql -d "$TESTDB" -tAX -c "select 'bestanden: ' || count(*) filter (where ok) || ', fehlgeschlagen: ' || count(*) filter (where not ok) from t.results"
test "$(psql -d "$TESTDB" -tAX -c "select count(*) from t.results where not ok")" = "0"
