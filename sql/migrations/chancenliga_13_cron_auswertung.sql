-- Chancenliga 0.9: zeitgesteuerte Auswertung (pg_cron)
-- Aus der Supabase-Migrationshistorie übernommen (Version 20261209060840).
-- 18:05 und 19:05 UTC; die Funktion wertet nur aus, wenn es in Berlin 20 Uhr ist (Sommer-/Winterzeit).
-- Lokal ohne pg_cron nicht ausführbar; die lokalen Tests rufen public._cron_evaluate(true) direkt auf.
create extension if not exists pg_cron;
select cron.schedule('chancenliga_auswertung', '5 18,19 * * *', 'select public._cron_evaluate()');
