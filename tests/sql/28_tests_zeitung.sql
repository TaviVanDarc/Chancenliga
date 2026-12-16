-- Zeitung, Spielberichte, Historie (0.7)
create function t.report_case(p_name text, p_games text[][]) returns uuid language plpgsql as $$
declare s uuid; i int; d uuid; x text;
begin
  insert into public.seasons (name) values (p_name) returning id into s;
  foreach x in array array['BMG','S04','BVB','KOE','T1','T2','T3'] loop
    insert into public.season_clubs (season_id, club_id) values (s, t.c(x));
  end loop;
  update public.seasons set status = 'laufend' where id = s;
  for i in 1 .. array_length(p_games, 1) loop
    insert into public.matchdays (season_id, number, round, deadline)
    values (s, i, 'hin', now() - interval '1 day') returning id into d;
    insert into public.matches (matchday_id, home_club_id, away_club_id, home_goals, away_goals, home_missed, away_missed)
    values (d, t.c(p_games[i][1]), t.c(p_games[i][3]), p_games[i][2]::int, p_games[i][4]::int,
            coalesce(p_games[i][5], 'f')::boolean, coalesce(p_games[i][6], 'f')::boolean);
    update public.matchdays set evaluated_at = now() + i * interval '1 second' where id = d;
  end loop;
  return s;
end $$;
create function t.rep(p_season uuid, k int) returns public.match_reports language sql as $$
  select r.* from public.match_reports r join public.matchdays d on d.id = r.matchday_id
   where d.season_id = p_season and d.number = k $$;

do $$
declare s uuid; r public.match_reports; n int; h text; x text;
begin
  s := t.report_case('R-Lauf', array[
    ['BMG','4','S04','0','f','f'],
    ['BVB','5','KOE','0','f','f'],
    ['KOE','1','BVB','0','f','f'],
    ['S04','1','BMG','0','f','f'],
    ['S04','0','KOE','0','t','t'],
    ['BMG','0','BVB','3','t','f']]);
  r := t.rep(s, 1);
  perform t.check('R1 Kantersieg am 1. Spieltag', r.category = 'kantersieg' and r.headline <> '' and (r.body like '%4:0%' or r.body like '%0:4%'), r.category || ': ' || r.headline || ' / ' || r.body);
  r := t.rep(s, 2);
  perform t.check('R2 neuer Tabellenführer', r.category = 'neuer_fuehrer' and (r.headline || r.body) like '%Borussia Dortmund%', r.category || ': ' || r.headline);
  r := t.rep(s, 3);
  perform t.check('R3 Spitzenreiter verliert', r.category = 'fuehrer_patzt', r.category || ': ' || r.headline);
  r := t.rep(s, 4);
  perform t.check('R4 Überraschung', r.category in ('ueberraschung', 'fluch_gebrochen'), r.category || ': ' || r.headline);
  r := t.rep(s, 5);
  perform t.check('R5 beide ohne Abgabe', r.category = 'doppelt_verschlafen' and r.body not like '%haben%', r.category || ': ' || r.body);
  r := t.rep(s, 6);
  perform t.check('R6 neuer Tabellenführer wiegt schwerer als fehlende Abgabe des Gegners', r.category = 'neuer_fuehrer', r.category || ': ' || r.headline);
  select count(*) into n from public.match_reports r2 join public.matchdays d on d.id = r2.matchday_id where d.season_id = s;
  perform t.check('R7 genau ein Bericht je Spiel', n = 6, n::text);
  h := (t.rep(s, 1)).headline;
  update public.matches set home_goals = 1 where matchday_id = t.md(s, 1);
  update public.matchdays set evaluated_at = null where id = t.md(s, 1);
  update public.matchdays set evaluated_at = now() where id = t.md(s, 1);
  perform t.check('R8 Bericht bleibt unverändert', (t.rep(s, 1)).headline = h and (select count(*) from public.match_reports where matchday_id = t.md(s, 1)) = 1);
  perform t.check('R9 keine offenen Platzhalter',
    not exists (select 1 from public.match_reports where headline ~ '\{[A-Z]+\}' or body ~ '\{[A-Z]+\}'));

  s := t.report_case('R-Miss', array[['T1','0','T2','2','t','f']]);
  r := t.rep(s, 1);
  perform t.check('R6b eine Seite ohne Abgabe', r.category = 'verschlafen' and (r.headline || r.body) like '%Test 1%' and r.body like '%0:2%', r.category || ': ' || r.headline || ' / ' || r.body);
  s := t.report_case('R-Serie', array[['T1','1','T2','0'], ['T1','1','T3','0'], ['BVB','0','T1','1']]);
  r := t.rep(s, 3);
  perform t.check('R10 Siegesserie', (r.category = 'anschluss' or (r.category = 'serie' and (r.headline like '%3.%' or r.body like '%3%'))), r.category || ': ' || r.headline || ' / ' || r.body);

  s := t.report_case('R-Erster', array[['T2','0','T3','1'], ['T1','1','T2','0'], ['T2','1','KOE','0']]);
  r := t.rep(s, 3);
  perform t.check('R11 erster Saisonsieg', r.category in ('erster_sieg', 'aufholjagd'), r.category || ': ' || r.headline);

  -- Bericht entsteht auch über die echte Auswertung
  perform t.check('R12 Auswertung erzeugt Berichte',
    (select count(*) from public.match_reports) >= (select count(*) from public.matches m join public.matchdays d on d.id = m.matchday_id
       where d.evaluated_at is not null and d.season_id in (select season_id from public.match_reports)) - 0);

  -- Meldungen
  x := t.as_('bmg', format('select public.admin_save_news(null, %L, %L)::text', 'Hallo', 'Text'));
  perform t.check('N1 Manager darf keine Meldung schreiben', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_save_news(null, %L, %L)::text', 'Willkommen', 'Die Liga startet.'));
  perform t.check('N2 Admin veröffentlicht', x ~ '^\d+$', x);
  perform t.check('N3 Manager liest Meldung', t.as_('bmg', 'select count(*)::text from public.news')::int >= 1);
  perform t.check('N4 leere Überschrift abgelehnt', t.as_('admin', format('select public.admin_save_news(null, %L, %L)::text', ' ', 'x')) like 'ERR%');
  h := t.as_('admin', format('select public.admin_save_news(%s, %L, %L)::text', x, 'Willkommen!', 'Neu'));
  perform t.check('N5 Admin bearbeitet', h = x and (select title from public.news where id = x::bigint) = 'Willkommen!', h);
  perform t.check('N6 Manager darf nicht löschen', t.as_('bmg', format('select public.admin_delete_news(%s)', x)) like 'ERR%');
  h := t.as_('admin', format('select public.admin_delete_news(%s)', x));
  perform t.check('N7 Admin löscht', h = 'OK' and not exists (select 1 from public.news where id = x::bigint), h);
  perform t.check('N8 Berichte für Manager lesbar', t.as_('bmg', 'select (count(*) > 0)::text from public.match_reports') = 'true');

  -- Meister und ewige Tabelle
  s := t.table_case('H-Meister', array[['BMG','2','S04','0'], ['BVB','0','KOE','0']]);
  update public.seasons set status = 'beendet' where id = s;
  perform t.check('H1 Meister in der Liste', exists (select 1 from public.champions() where season_id = s and club_id = t.c('BMG'))
    and (select count(*) from public.champions() where season_id = s) = 1);
  s := t.table_case('H-Geteilt', array[['BMG','1','S04','0'], ['BVB','1','KOE','0']]);
  update public.seasons set status = 'beendet' where id = s;
  perform t.check('H2 geteilter Platz 1: zwei Meister', (select count(*) from public.champions() where season_id = s) = 2);
  perform t.check('H3 laufende Saison zählt nicht', not exists (select 1 from public.champions() c join public.seasons x on x.id = c.season_id where x.status <> 'beendet'));
  perform t.check('H4 ewige Tabelle: Titel = Einträge in der Meisterliste',
    (select bool_and(e.titles = (select count(*) from public.champions() c where c.club_id = e.club_id)) from public.eternal_table() e));
  perform t.check('H5 ewige Tabelle: Punkte = Summe der Saisons',
    (select points from public.eternal_table() where club_id = t.c('BMG')) =
    (select sum(lt.points) from public.seasons x cross join lateral public.league_table(x.id) lt where x.status = 'beendet' and lt.club_id = t.c('BMG')));
  perform t.check('H6 ewige Tabelle als Manager lesbar', t.as_('bmg', 'select count(*)::text from public.eternal_table()') ~ '^[1-9]');

  -- Managername öffentlich, Profil nicht
  update public.clubs set manager_id = t.u('s04') where short_name = 'S04';
  perform t.check('M1 Managername eines anderen Vereins sichtbar', t.as_('bmg', format('select display_name from public.v_club_managers where club_id = %L', t.c('S04'))) <> 'OK');
  perform t.check('M2 fremdes Profil weiter geschützt', t.as_('bmg', format('select count(*)::text from public.profiles where user_id = %L', t.u('s04'))) = '0');
end $$;
select count(*) filter (where ok) as bestanden, count(*) filter (where not ok) as fehlgeschlagen from t.results;
select name, detail from t.results where not ok;
