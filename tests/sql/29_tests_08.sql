-- Version 0.8
do $$
declare s uuid; s2 uuid; r public.match_reports; x text; v jsonb; d uuid; mt uuid; n int; sr public.season_reports;
begin
  -- Spitzname
  update public.clubs set nick = null, nick_genus = null;
  x := t.as_('bmg', format('select public.set_club_nick(%L, %L, %L)', t.c('BMG'), 'Die Fohlen', 'pl'));
  perform t.check('S1 Artikel im Namen abgelehnt', x like 'ERR%Artikel%', x);
  x := t.as_('bmg', format('select public.set_club_nick(%L, %L, null)', t.c('BMG'), 'Fohlen'));
  perform t.check('S2 ohne Artikelwahl abgelehnt', x like 'ERR%', x);
  x := t.as_('bmg', format('select public.set_club_nick(%L, %L, %L)', t.c('BMG'), 'Fohlen', 'pl'));
  perform t.check('S3 Manager setzt Spitznamen', x = 'OK', x);
  x := t.as_('bmg', format('select public.set_club_nick(%L, %L, %L)', t.c('BMG'), 'Borussen', 'pl'));
  perform t.check('S4 Manager kann nicht ändern', x like 'ERR%Administrator%', x);
  x := t.as_('s04', format('select public.set_club_nick(%L, %L, %L)', t.c('BMG'), 'Fremd', 'm'));
  perform t.check('S5 fremder Manager abgelehnt', x like 'ERR%', x);
  x := t.as_('admin', format('select public.set_club_nick(%L, %L, %L)', t.c('BVB'), 'BVB', 'm'));
  perform t.check('S6 Admin setzt Spitznamen', x = 'OK', x);
  perform t.check('S7 Mehrzahl', public._fill('{^Wn} {W:steht|stehen} vor {Wd}, Sieg {Wg}', public._club_vars('W', t.c('BMG'))) = 'Die Fohlen stehen vor den Fohlen, Sieg der Fohlen');
  perform t.check('S8 männlich', public._fill('{^Wn} {W:steht|stehen}, gegen {Wa}, mit {Wd}, Trainer {Wg}', public._club_vars('W', t.c('BVB'))) = 'Der BVB steht, gegen den BVB, mit dem BVB, Trainer des BVB');
  update public.clubs set nick = 'Geißböcke', nick_genus = 'pl' where short_name = 'KOE';
  update public.clubs set nick = 'Elf', nick_genus = 'f' where short_name = 'T3';
  perform t.check('S9 weiblich', public._fill('{^Xn} {X:gewinnt|gewinnen} gegen {Xa} bei {Xd}', public._club_vars('X', t.c('T3'))) = 'Die Elf gewinnt gegen die Elf bei der Elf');
  update public.clubs set nick = 'Team', nick_genus = 'n' where short_name = 'T2';
  perform t.check('S10 sächlich', public._fill('{^Xn} {X:gewinnt|gewinnen} mit {Xd}, Trainer {Xg}', public._club_vars('X', t.c('T2'))) = 'Das Team gewinnt mit dem Team, Trainer des Teams');
  perform t.check('S10b Dativ Mehrzahl', public._fill('mit {Xd}', public._club_vars('X', t.c('KOE'))) = 'mit den Geißböcken');
  perform t.check('S11 ohne Spitzname voller Name, Einzahl', public._fill('{^Xn} {X:steht|stehen}, Trainer {Xg}', public._club_vars('X', t.c('S04'))) = 'FC Schalke 04 steht, Trainer von FC Schalke 04');
  update public.clubs set nick = null, nick_genus = null where short_name = 'T2';
  s := t.report_case('S-Bericht', array[['S04','0','BMG','1']]);
  r := t.rep(s, 1);
  perform t.check('S12 Spitzname im Bericht', r.body like '%Die Fohlen stehen jetzt auf Platz 1.%', r.body);
  perform t.check('S13 keine offenen Platzhalter', not exists (select 1 from public.match_reports where headline ~ '[{}]' or body ~ '[{}]'));

  -- Derbys
  x := t.as_('t1', format('select public.admin_set_derbies(%L, %L, %L)', t.c('T1'), t.c('T2'), t.c('T3')));
  perform t.check('D1 Nicht-Admin abgelehnt', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_set_derbies(%L, %L, %L)', t.c('T1'), t.c('T2'), t.c('T2')));
  perform t.check('D2 zweimal derselbe abgelehnt', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_set_derbies(%L, %L, %L)', t.c('T1'), t.c('T1'), null));
  perform t.check('D3 sich selbst abgelehnt', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_set_derbies(%L, %L, %L)', t.c('T1'), t.c('T2'), t.c('T3')));
  perform t.check('D4 Derbys gesetzt', x = 'OK' and (select count(*) from public.club_derbies where club_id = t.c('T1')) = 2, x);
  x := t.as_('admin', format('select public.admin_set_derbies(%L, %L, null)', t.c('T2'), t.c('T3')));
  perform t.check('D5 stärkere Sicht zählt', public._derby_level(t.c('T2'), t.c('T1')) = 1 and public._derby_level(t.c('T3'), t.c('T1')) = 2
    and public._derby_level(t.c('T2'), t.c('T3')) = 1 and public._derby_level(t.c('BMG'), t.c('S04')) is null);
  s := t.report_case('D-Derby', array[['T2','0','T1','2'], ['T1','1','T3','0'], ['T1','2','T2','2'], ['T3','1','T1','1']]);
  perform t.check('D6 Erzrivalen-Sieg', (t.rep(s, 1)).category = 'erzrivale_sieg', (t.rep(s, 1)).category);
  perform t.check('D7 Derbysieg', (t.rep(s, 2)).category = 'derby_sieg', (t.rep(s, 2)).category);
  perform t.check('D8 Erzrivalen-Remis', (t.rep(s, 3)).category = 'erzrivale_remis', (t.rep(s, 3)).category);
  perform t.check('D9 Derby-Remis', (t.rep(s, 4)).category in ('derby_remis', 'fuehrer_remis'), (t.rep(s, 4)).category);
  perform t.check('D10 Derbys für alle lesbar', t.as_('bmg', 'select (count(*) > 0)::text from public.club_derbies') = 'true');
  delete from public.club_derbies;

  -- Fluch gebrochen, knapper Auswärtssieg
  s := t.report_case('F-Vor', array[['T3','2','T1','0'], ['T1','0','T3','1'], ['T3','3','T1','1'], ['T1','1','T3','2'], ['T3','1','T1','0'], ['T1','0','T3','2']]);
  update public.seasons set status = 'beendet' where id = s;
  s := t.report_case('F-Fluch', array[['T3','0','T1','1']]);
  perform t.check('F1 Fluch gebrochen nach 4 Niederlagen', (t.rep(s, 1)).category = 'fluch_gebrochen', (t.rep(s, 1)).category);
  perform t.check('F2 Angstgegner-Wert', public._h2h_ppg(t.c('T1'), t.c('T3'), (t.rep(s, 1)).match_id) <= 0.9
    and public._h2h_ppg(t.c('T3'), t.c('T1'), (t.rep(s, 1)).match_id) >= 2.1);
  perform t.check('F2b unter 4 Duellen kein Wert', public._h2h_ppg(t.c('T2'), t.c('T3')) is null);
  s := t.report_case('F-Knapp', array[['T2','0','T3','1']]);
  perform t.check('F3 knapper Auswärtssieg', (t.rep(s, 1)).category = 'knapper_auswaertssieg', (t.rep(s, 1)).category);

  -- Interimstrainer: Automatik ist keine versäumte Abgabe
  insert into public.seasons (name) values ('I-Interim') returning id into s;
  insert into public.season_clubs (season_id, club_id) values (s, t.c('T1')), (s, t.c('T2'));
  update public.seasons set status = 'laufend' where id = s;
  insert into public.matchdays (season_id, number, round, deadline) values (s, 1, 'hin', now() - interval '1 day') returning id into d;
  insert into public.matches (matchday_id, home_club_id, away_club_id, home_goals, away_goals, home_missed, away_missed)
  values (d, t.c('T1'), t.c('T2'), 1, 1, false, false) returning id into mt;
  perform public._system_on();
  insert into public.submissions (match_id, club_id, chances, source) values (mt, t.c('T1'), 1, 'auto');
  perform set_config('app.system', 'off', true);
  update public.matchdays set evaluated_at = now() where id = d;
  r := t.rep(s, 1);
  perform t.check('I1 Interimstrainer statt Versäumnis', r.category = 'interimstrainer' and r.headline || r.body !~* 'krank|vergiss|versäum', r.category || ': ' || r.headline);
  perform t.check('I2 keine Strafchancen im Text', not exists (select 1 from public.match_reports where body ~* 'chancen abzug|verliert.*chance|budget'));

  -- Meldungen mit Laufzeit
  s := t.new_season('L-Laufzeit', array['BMG','S04','BVB','KOE']);
  x := t.as_('admin', format('select public.admin_save_news(null, %L, %L, %L, %L, %s)::text', 'Bis Spieltag 2', 'x', 'spieltag', s, 2));
  perform t.check('L1 Meldung bis Spieltag 2', x ~ '^\d+$', x);
  n := x::int;
  x := t.as_('admin', format('select public.admin_save_news(null, %L, %L, %L, %L, null)::text', 'Bis Auswertung', 'x', 'auswertung', s));
  x := t.as_('admin', format('select public.admin_save_news(null, %L, %L, %L, %L, null)::text', 'Bis Saisonende', 'x', 'saisonende', s));
  x := t.as_('admin', format('select public.admin_save_news(null, %L, %L, %L, null, null)::text', 'Dauerhaft', 'x', 'dauerhaft'));
  x := t.as_('admin', format('select public.admin_save_news(null, %L, %L, %L, %L, %s)::text', 'Falscher Spieltag', 'x', 'spieltag', s, 99));
  perform t.check('L2 unbekannter Spieltag abgelehnt', x like 'ERR%', x);
  update public.news set created_at = now() + interval '30 seconds' where title = 'Bis Auswertung';
  perform t.check('L3 alle aktiv', (select bool_and(active) from public.v_news where title in ('Bis Spieltag 2', 'Bis Auswertung', 'Bis Saisonende', 'Dauerhaft')));
  perform t.eval(s, 1);
  update public.matchdays set evaluated_at = now() + interval '1 minute' where id = t.md(s, 1);
  perform t.check('L4 nach Auswertung: „bis Auswertung“ abgelaufen, Rest aktiv',
    not (select active from public.v_news where title = 'Bis Auswertung')
    and (select active from public.v_news where title = 'Bis Spieltag 2') and (select active from public.v_news where title = 'Bis Saisonende'));
  perform t.eval(s, 2);
  perform t.check('L5 nach Spieltag 2 abgelaufen', not (select active from public.v_news where title = 'Bis Spieltag 2'));
  perform t.check('L6 abgelaufene Meldung bleibt gespeichert', exists (select 1 from public.news where id = n));
  update public.seasons set status = 'beendet' where id = s;
  perform t.check('L7 Saisonende: abgelaufen, dauerhaft bleibt', not (select active from public.v_news where title = 'Bis Saisonende')
    and (select active from public.v_news where title = 'Dauerhaft'));
  perform t.check('L8 Manager liest Meldungsliste', t.as_('bmg', 'select (count(*) > 0)::text from public.v_news') = 'true');

  -- Verschiebung mit Meldung
  s := t.new_season('V-Verschieben', array['BMG','S04','BVB','KOE']);
  x := t.as_('admin', format('select public.admin_move_matchday(%L, %L, %L, true)', t.md(s, 1), '2030-01-08 19:00:00+00', 'Feiertag'));
  perform t.check('V1 Verschiebung mit Meldung', x = 'OK' and exists (select 1 from public.v_news where title = 'Spieltag 1 verschoben'
     and body like '%Di., 08.01.2030, 20:00 Uhr%' and body like '%Grund: Feiertag%' and active), x);
  x := t.as_('admin', format('select public.admin_move_matchday(%L, %L, %L, false)', t.md(s, 2), '2030-01-17 19:00:00+00', 'Test'));
  perform t.check('V2 Verschiebung ohne Meldung', x = 'OK' and not exists (select 1 from public.news where title = 'Spieltag 2 verschoben' and until_season = s), x);

  -- Meisterbericht und Teilnehmerzahl
  s := t.table_case('M-Eins', array[['BMG','5','S04','0'], ['BMG','2','BVB','1'], ['KOE','0','BMG','0']]);
  update public.seasons set status = 'beendet' where id = s;
  select * into sr from public.season_reports where season_id = s;
  perform t.check('M1 Meisterbericht entsteht', sr.headline is not null, coalesce(sr.headline, '-'));
  perform t.check('M2 Bilanz, höchster Sieg, Dativ Mehrzahl', (sr.headline || sr.body) like '%vor den Geißböcken%' and sr.body like '%Ungeschlagen%' and sr.body like '%5:0%', sr.headline || ' / ' || sr.body);
  perform t.check('M3 Teilnehmerzahl', (select participants from public.champions() where season_id = s limit 1) = 4);
  s2 := t.table_case('M-Zwei', array[['BMG','1','S04','0']]);
  update public.seasons set status = 'beendet' where id = s2;
  select * into sr from public.season_reports where season_id = s2;
  perform t.check('M4 Titelverteidigung erkannt', sr.headline ~* 'verteidig|bleibt|erneut', sr.headline);
  s := t.table_case('M-Geteilt', array[['BVB','1','S04','0'], ['KOE','1','BMG','0']]);
  update public.seasons set status = 'beendet' where id = s;
  select * into sr from public.season_reports where season_id = s;
  perform t.check('M5 geteilter Titel: beide genannt, als geteilt', sr.headline like 'Geteilte Meisterschaft:%' and (sr.headline || sr.body) like '%Borussia Dortmund%'
    and (sr.headline || sr.body) like '%1. FC Köln%' and sr.body like '%teilen%', sr.headline || ' / ' || sr.body);
  perform t.check('M6 keine offenen Platzhalter', not exists (select 1 from public.season_reports where headline ~ '[{}]' or body ~ '[{}]'));
  perform t.check('M7 Bericht nur einmal', (select count(*) from public.season_reports where season_id = s) = 1);
  perform t.check('M8 Meisterberichte lesbar', t.as_('bmg', 'select (count(*) > 0)::text from public.season_reports') = 'true');
end $$;
select count(*) filter (where ok) as bestanden, count(*) filter (where not ok) as fehlgeschlagen from t.results;
select name, detail from t.results where not ok;
