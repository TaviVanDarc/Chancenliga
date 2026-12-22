#!/usr/bin/env bash
# Oberflächentest: startet den lokalen Testserver (bildet Supabase gegen die lokale DB nach)
# und klickt die Seite mit Playwright/Chromium als Admin und Manager durch.
# Voraussetzung: tests/run_sql_tests.sh-Umgebung, Python 3, playwright (pip) + chromium.
# Aufruf: tests/web/run_web_test.sh [ordner-mit-index.html]   Standard: vorbereitet/0.9.7
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${PGHOST:=/tmp/pg}"; : "${PGUSER:=postgres}"; export PGHOST PGUSER
export TESTDB=chancenliga_web
WEB="${1:-vorbereitet/0.9.7}"
P="psql -v ON_ERROR_STOP=1 -q -d $TESTDB"
psql -q -d postgres -c "drop database if exists $TESTDB" -c "create database $TESTDB"
$P -f tests/sql/00_supabase_mock.sql
for f in sql/migrations/chancenliga_*.sql; do
  case "$(basename "$f" | cut -d_ -f2)" in 06|13) continue ;; esac
  $P -f "$f" >/dev/null
done
# icons liegen im Hauptordner; für den Test in den Webordner verlinken
[ -e "$WEB/icons" ] || ln -s "$(pwd)/icons" "$WEB/icons"
python3 tests/web/server.py "$TESTDB" "$WEB" > /tmp/chancenliga_server.log 2>&1 &
SRV=$!; trap 'kill $SRV 2>/dev/null; rm -f "$WEB/icons"' EXIT
sleep 1
case "$WEB" in *1.0*) export EXPECT_VERSION=1.0 EXPECT_VERSION_TEXT=1.0.2 ;; *1.5*) export EXPECT_VERSION=1.5 ;; *2.0*) export EXPECT_VERSION=2.0 ;; *) export EXPECT_VERSION=0.9.7 ;; esac
python3 tests/web/flow.py
