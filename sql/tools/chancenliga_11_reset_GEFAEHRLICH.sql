-- Chancenliga: alles auf null setzen. Nur das Admin-Konto bleibt.
-- ACHTUNG: nicht rückgängig zu machen.
begin;
truncate public.submissions, public.match_reports, public.matches, public.matchdays,
         public.season_reports, public.budget_ledger, public.season_clubs, public.news,
         public.change_log, public.club_derbies, public.seasons, public.clubs
  restart identity cascade;
delete from public.profiles where not is_admin;
delete from auth.users u where not exists (select 1 from public.profiles p where p.user_id = u.id and p.is_admin);
-- Logo-Dateien: per SQL gesperrt, im Supabase-Dashboard unter Storage > logos löschen.
commit;
select (select count(*) from public.clubs) vereine, (select count(*) from public.seasons) saisons,
       (select count(*) from auth.users) konten;
