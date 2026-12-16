-- Version 0.9.5: Kommentare, Archiv, Korrekturmeldung, Mitglieder, Zeitung leeren
do $$
declare s uuid; s2 uuid; m uuid; x text; v_id text; n int; nid bigint; pid bigint;
begin
  update public.seasons set status = 'beendet' where status = 'laufend';
  s := t.new_season('K-095', array['BMG', 'S04', 'BVB', 'KOE']);
  perform t.submit(s, 1, 'BMG', 2); perform t.fill_zero(s, 1, 'BMG');
  perform t.eval(s, 1);
  m := t.m(s, 1, 'BMG');

  -- Kommentare
  x := t.as_('bmg', format('select public.add_comment(%L, %L, %L)::text', 'bericht', m, 'Starker Auftakt!'));
  perform t.check('K1 Kommentar zum Bericht', x ~ '^\d+$', x);
  v_id := x;
  x := t.as_('s04', format('select public.add_comment(%L, %L, %L)::text', 'bericht', m, '   '));
  perform t.check('K2 leerer Kommentar abgelehnt', x like 'ERR%', x);
  x := t.as_('s04', format('select public.add_comment(%L, %L, %L)::text', 'bericht', gen_random_uuid(), 'x'));
  perform t.check('K3 unbekannter Bericht abgelehnt', x like 'ERR%', x);
  x := t.as_('s04', format('select count(*)::text from public.comments_list(%L, array[%L])', 'bericht', m));
  perform t.check('K4 andere sehen den Kommentar', x = '1', x);
  x := t.as_('s04', format('select (select author || %L || coalesce(club_id::text, %L) || %L || can_delete from public.comments_list(%L, array[%L]))', '|', '-', '|', 'bericht', m));
  perform t.check('K5 Autor, Verein, nicht löschbar für andere', x = 'bmg|' || t.c('BMG') || '|false', x);
  x := t.as_('s04', format('select public.delete_comment(%s)', v_id));
  perform t.check('K6 fremden Kommentar löschen abgelehnt', x like 'ERR%', x);
  x := t.as_('s04', 'select count(*)::text from public.comments');
  perform t.check('K7 Tabelle nicht direkt lesbar', x like 'ERR%', x);
  x := t.as_('bmg', format('select public.delete_comment(%s)', v_id));
  perform t.check('K8 eigenen Kommentar löschen', x = 'OK' and not exists (select 1 from public.comments where id = v_id::bigint), x);
  x := t.as_('bmg', format('select public.add_comment(%L, %L, %L)::text', 'bericht', m, 'Nochmal'));
  x := t.as_('admin', format('select public.delete_comment(%s)', x));
  perform t.check('K9 Admin löscht fremden Kommentar', x = 'OK' and not exists (select 1 from public.comments where target_id = m::text), x);

  -- Meldung, Umfrage: Kommentare verschwinden mit dem Ziel
  nid := t.as_('admin', format('select public.admin_save_news(null, %L, %L, %L)::text', 'Test', 'Text', 'dauerhaft'))::bigint;
  x := t.as_('koe', format('select public.add_comment(%L, %L, %L)::text', 'meldung', nid, 'Gut zu wissen'));
  perform t.check('K10 Kommentar zur Meldung', x ~ '^\d+$', x);
  perform t.as_('admin', format('select public.admin_delete_news(%s)', nid));
  perform t.check('K11 Kommentare gehen mit der Meldung', not exists (select 1 from public.comments where target_kind = 'meldung' and target_id = nid::text));
  pid := t.as_('admin', format('select public.admin_save_poll(%L, %L, false, %L, null, %L, null, %L)::text', 'Frage?', '{Ja,Nein}', 'dauerhaft', 'dauerhaft', s))::bigint;
  x := t.as_('bvb', format('select public.add_comment(%L, %L, %L)::text', 'umfrage', pid, 'Klar ja'));
  perform t.check('K12 Kommentar zur Umfrage', x ~ '^\d+$', x);
  perform t.as_('admin', format('select public.admin_delete_poll(%s)', pid));
  perform t.check('K13 Kommentare gehen mit der Umfrage', not exists (select 1 from public.comments where target_kind = 'umfrage'));

  -- Archiv: Tabelle nach Spieltag
  perform t.submit(s, 2, 'S04', 3); perform t.fill_zero(s, 2, 'S04');
  perform t.eval(s, 2);
  perform t.check('K14 Tabelle nach Spieltag 1', (select points from public.league_table_at(s, 1) where short_name = 'S04') = (select case when t.goals(s, 1, 'S04') > coalesce((select case when m2.home_club_id = t.c('S04') then m2.away_goals else m2.home_goals end from public.matches m2 where m2.id = t.m(s, 1, 'S04')), 0) then 3 when t.goals(s, 1, 'S04') = (select case when m2.home_club_id = t.c('S04') then m2.away_goals else m2.home_goals end from public.matches m2 where m2.id = t.m(s, 1, 'S04')) then 1 else 0 end),
     (select string_agg(short_name || '=' || points, ',') from public.league_table_at(s, 1)));
  perform t.check('K15 Tabelle nach letztem Spieltag = aktuelle Tabelle',
     (select string_agg(short_name || points, ',' order by short_name) from public.league_table_at(s, 2)) =
     (select string_agg(short_name || points, ',' order by short_name) from public.league_table(s)));
  perform t.check('K16 nach Spieltag 1 je ein Spiel', (select max(played) from public.league_table_at(s, 1)) = 1);

  -- Ergebniskorrektur erzeugt Meldung für 2 Spieltage
  x := t.as_('admin', format('select public.admin_correct_result(%L, 1, 0, %L)', t.m(s, 1, 'S04'), 'Tippfehler'));
  perform t.check('K17 Korrektur möglich', x = 'OK', x);
  perform t.check('K18 Korrekturmeldung erzeugt', exists (select 1 from public.news where title = 'Ergebnis korrigiert: Spieltag 1'
     and body like '%wird zu 1:0.%' and body like '%Grund: Tippfehler' and until_kind = 'spieltag' and until_number = 4),
     (select title || ' / ' || body || ' / ' || until_kind || coalesce(until_number::text, '') from public.news order by id desc limit 1));

  -- Mitglieder
  x := t.as_('admin', 'select count(*)::text from public.admin_members()');
  perform t.check('K19 Mitgliederliste für Admin', x::int >= 8, x);
  x := t.as_('admin', format('select email || %L || coalesce(clubs, %L) from public.admin_members() where display_name = %L', '|', '-', 'bmg'));
  perform t.check('K20 E-Mail und Verein in der Liste', x like 'bmg@x.de|%' and x like '%' || (select name from public.clubs where short_name = 'BMG') || '%', x);
  x := t.as_('bmg', 'select count(*)::text from public.admin_members()');
  perform t.check('K21 Mitgliederliste nicht für Spieler', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_set_password(%L, %L)', t.u('bmg'), 'abc'));
  perform t.check('K22 zu kurzes Passwort abgelehnt', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_set_password(%L, %L)', t.u('bmg'), 'Neu123'));
  perform t.check('K23 Passwort gesetzt', x = 'OK' and (select encrypted_password = extensions.crypt('Neu123', encrypted_password) from auth.users where id = t.u('bmg')), x);
  x := t.as_('s04', format('select public.admin_set_password(%L, %L)', t.u('bmg'), 'Hack123'));
  perform t.check('K24 Spieler darf kein Passwort setzen', x like 'ERR%', x);
  perform t.check('K25 Passwort steht nicht im Protokoll', not exists (select 1 from public.change_log where coalesce(reason, '') || coalesce(new_values::text, '') like '%Neu123%'));

  -- Meisterbericht-Kommentar und Zeitung leeren beim Saisonstart
  update public.seasons set status = 'beendet' where id = s;
  insert into public.season_reports (season_id, headline, body) values (s, 'Meister!', 'Text') on conflict do nothing;
  x := t.as_('t1', format('select public.add_comment(%L, %L, %L)::text', 'meister', s, 'Glückwunsch'));
  perform t.check('K26 Kommentar zum Meisterbericht', x ~ '^\d+$', x);
  x := t.as_('t1', format('select public.add_comment(%L, %L, %L)::text', 'bericht', t.m(s, 2, 'S04'), 'Alter Bericht'));
  s2 := t.new_season('K-095b', array['BMG', 'S04', 'BVB', 'KOE']);
  perform t.check('K27 alte Spielberichte beim Saisonstart gelöscht', not exists (select 1 from public.match_reports where season_id = s));
  perform t.check('K28 ihre Kommentare auch', not exists (select 1 from public.comments where target_kind = 'bericht'));
  perform t.check('K29 Ergebnisse bleiben', (select count(*) from public.matches m2 join public.matchdays d on d.id = m2.matchday_id where d.season_id = s and m2.home_goals is not null) > 0);
  perform t.check('K30 Meister-Kommentar bleibt bis zur ersten Auswertung', exists (select 1 from public.comments where target_kind = 'meister'));
  perform t.fill_zero(s2, 1, '---');
  perform t.eval(s2, 1);
  perform t.check('K31 Meister-Kommentar danach weg', not exists (select 1 from public.comments where target_kind = 'meister'));
  update public.seasons set status = 'beendet' where id = s2;
end $$;
