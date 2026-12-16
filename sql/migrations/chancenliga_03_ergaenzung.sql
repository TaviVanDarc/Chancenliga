-- =====================================================================
-- Chancenliga – Schritt 2b: Ergänzung
-- Ein Verein darf an einem Spieltag nur ein Spiel haben (weder zweimal
-- als Heim- noch einmal als Heim- und einmal als Auswärtsmannschaft).
-- Voraussetzung: Schritt 1 und 2 sind eingespielt.
-- =====================================================================

create or replace function public.guard_one_match_per_matchday()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  -- Sperre auf den Spieltag: gleichzeitige Einträge werden nacheinander geprüft
  perform 1 from public.matchdays where id = new.matchday_id for update;
  if exists (
    select 1 from public.matches m
     where m.matchday_id = new.matchday_id
       and m.id <> new.id
       and (m.home_club_id in (new.home_club_id, new.away_club_id)
         or m.away_club_id in (new.home_club_id, new.away_club_id))
  ) then
    raise exception 'Ein Verein ist an diesem Spieltag bereits angesetzt';
  end if;
  return new;
end $$;

create trigger one_match_per_matchday
  before insert or update of matchday_id, home_club_id, away_club_id on public.matches
  for each row execute function public.guard_one_match_per_matchday();

revoke execute on function public.guard_one_match_per_matchday() from public, anon, authenticated;
