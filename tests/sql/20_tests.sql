-- Testfälle aus Abschnitt 11 des Regelwerks
\set ON_ERROR_STOP 1
select t.as_('admin', format('select public.admin_assign_manager(%L, %L)', t.c(x), t.u(lower(x))))
  from unnest(array['BMG','S04','BVB','KOE']) x;

-- ===== Saison A: Eingabeprüfung, Reservierung, Rechte ================
do $$
declare s uuid := t.new_season('A', array['BMG','S04','BVB','KOE']); r text; b int;
begin
  -- 29 Spielplan mit 4 Vereinen
  perform t.check('29 sechs Spieltage', (select count(*) from public.matchdays where season_id = s) = 6);
  perform t.check('29 jeder Verein 3 Heim / 3 Auswärts',
    (select bool_and(h = 3 and a = 3) from (
       select c.id,
         (select count(*) from public.matches m join public.matchdays d on d.id = m.matchday_id where d.season_id = s and m.home_club_id = c.id) h,
         (select count(*) from public.matches m join public.matchdays d on d.id = m.matchday_id where d.season_id = s and m.away_club_id = c.id) a
       from public.clubs c where c.short_name in ('BMG','S04','BVB','KOE')) x));
  perform t.check('29 Rückrunde dreht die Hinrunde um',
    (select bool_and(exists (
       select 1 from public.matches m2 join public.matchdays d2 on d2.id = m2.matchday_id
        where d2.season_id = s and d2.round = 'rueck' and d2.number = d1.number + 3
          and m2.home_club_id = m1.away_club_id and m2.away_club_id = m1.home_club_id))
     from public.matches m1 join public.matchdays d1 on d1.id = m1.matchday_id
     where d1.season_id = s and d1.round = 'hin'));
  perform t.check('Startbudget 15', t.budget(s,'BMG') = 15 and t.budget(s,'KOE') = 15);

  -- 1 Mehr als verfügbar
  perform t.submit(s, 1, 'BMG', 13);
  r := t.submit(s, 2, 'BMG', 3);
  perform t.check('01 mehr als verfügbar abgelehnt', r like 'ERR: Nicht genug Chancen: verfügbar sind 2%', r);
  perform t.check('01 nichts gespeichert', t.sub(s, 2, 'BMG') is null);
  perform t.del(s, 1, 'BMG');

  -- 2 Negativ
  r := t.submit(s, 1, 'BMG', -1);
  perform t.check('02 negativ abgelehnt', r like 'ERR%', r);

  -- 3 Dezimal, Text, leer, null
  r := t.as_('bmg', format('select public.submit_chances(%L, %L)::text', t.m(s,1,'BMG'), '2.5'));
  perform t.check('03 Dezimalzahl abgelehnt', r like 'ERR%', r);
  r := t.as_('bmg', format('select public.submit_chances(%L, %L)::text', t.m(s,1,'BMG'), 'abc'));
  perform t.check('03 Text abgelehnt', r like 'ERR%', r);
  r := t.as_('bmg', format('select public.submit_chances(%L, %L)::text', t.m(s,1,'BMG'), ''));
  perform t.check('03 leer abgelehnt', r like 'ERR%', r);
  r := t.as_('bmg', format('select public.submit_chances(%L, null)::text', t.m(s,1,'BMG')));
  perform t.check('03 null abgelehnt', r like 'ERR%', r);
  perform t.check('03 nichts gespeichert', t.sub(s, 1, 'BMG') is null);

  -- 5 Mehrfach ändern
  perform t.submit(s, 1, 'BMG', 3); perform t.check('05 nach 3: 12 frei', t.budget(s,'BMG') = 12);
  perform t.submit(s, 1, 'BMG', 5); perform t.check('05 nach 5: 10 frei', t.budget(s,'BMG') = 10);
  perform t.submit(s, 1, 'BMG', 1); perform t.check('05 nach 1: 14 frei, Wert 1', t.budget(s,'BMG') = 14 and t.sub(s,1,'BMG') = 1);
  perform t.del(s, 1, 'BMG');

  -- 6 Vorausplanung
  perform t.submit(s, 2, 'BMG', 4); perform t.submit(s, 3, 'BMG', 4); perform t.submit(s, 4, 'BMG', 4);
  perform t.check('06 12 reserviert, 3 frei', t.budget(s,'BMG') = 3);
  r := t.submit(s, 5, 'BMG', 4); perform t.check('06 Spieltag 5 mit 4 abgelehnt', r like 'ERR%', r);
  r := t.submit(s, 5, 'BMG', 3); perform t.check('06 Spieltag 5 mit 3 erlaubt', r = '0', r);
  perform t.del(s, 5, 'BMG');

  -- 7 Reduzieren und löschen
  perform t.submit(s, 2, 'BMG', 1); perform t.check('07 reduziert: 6 frei', t.budget(s,'BMG') = 6);
  perform t.del(s, 2, 'BMG');       perform t.check('07 gelöscht: 7 frei', t.budget(s,'BMG') = 7);
  perform t.del(s, 3, 'BMG'); perform t.del(s, 4, 'BMG');

  -- 8 Mehr als drei Wochen
  update public.matchdays set deadline = now() + interval '22 days' where id = t.md(s, 6);
  r := t.submit(s, 6, 'BMG', 1);
  perform t.check('08 ab 0.9.2: auch weit im Voraus erlaubt', r not like 'ERR%', r);
  perform t.del(s, 6, 'BMG');
  update public.matchdays set deadline = now() + interval '6 days' where id = t.md(s, 6);

  -- 9 Nach der Deadline
  perform t.submit(s, 1, 'BMG', 2);
  update public.matchdays set deadline = now() - interval '1 minute' where id = t.md(s, 1);
  r := t.submit(s, 1, 'BMG', 5); perform t.check('09 Änderung nach Deadline abgelehnt', r like 'ERR: Abgabeschluss%', r);
  r := t.del(s, 1, 'BMG');       perform t.check('09 Löschen nach Deadline abgelehnt', r like 'ERR: Abgabeschluss%', r);
  r := t.as_('bmg', format('update public.submissions set chances = 9 where match_id = %L returning chances::text', t.m(s,1,'BMG')));
  perform t.check('09 direktes Update am Server abgelehnt', r like 'ERR%', r);
  perform t.check('09 Wert unverändert', t.sub(s,1,'BMG') = 2);

  -- 10 Geheimhaltung
  perform t.submit(s, 2, 'S04', 3);
  r := t.as_('bmg', format('select count(*)::text from public.submissions where club_id = %L', t.c('S04')));
  perform t.check('10 fremde Abgabe unsichtbar', r = '0', r);
  r := t.as_('bmg', format('select count(*)::text from public.budget_ledger where club_id = %L', t.c('S04')));
  perform t.check('10 fremde Buchungen unsichtbar', r = '0', r);
  r := t.as_('bmg', format('select public.my_budget(%L, %L)::text', s, t.c('S04')));
  perform t.check('10 fremdes Budget abgelehnt', r like 'ERR: Keine Berechtigung%', r);
  r := t.as_('bmg', format('select public._budget_available(%L, %L)::text', s, t.c('S04')));
  perform t.check('10 interne Budgetfunktion gesperrt', r like 'ERR: permission denied%', r);
  r := t.as_('bmg', format('select count(*)::text from public.season_clubs where club_id = %L', t.c('S04')));
  perform t.check('10 fremder Teilnehmerstatus unsichtbar', r = '0', r);
  r := t.as_('bmg', 'select count(*)::text from public.change_log');
  perform t.check('10 Protokoll unsichtbar', r = '0', r);
  r := t.as_('bmg', format('select submitted::text from public.v_submission_status where match_id = %L and club_id = %L', t.m(s,2,'S04'), t.c('S04')));
  perform t.check('10 sichtbar ist nur Abgabe erfolgt', r = 'true', r);
  r := t.as_('bmg', format('select public.submit_chances(%L, 1, %L)::text', t.m(s,2,'S04'), t.c('S04')));
  perform t.check('10 fremde Abgabe schreiben abgelehnt', r like 'ERR: Keine Berechtigung%', r);
  r := t.as_('bmg', format('insert into public.submissions (match_id, club_id, chances) values (%L, %L, 99) returning 1', t.m(s,3,'BMG'), t.c('BMG')));
  perform t.check('10 direkter Insert abgelehnt', r like 'ERR: permission denied%', r);
  r := t.as_('bmg', format('select public.my_budget(%L)::text', s));
  perform t.check('10 eigenes Budget lesbar', r = '13', r);
  r := t.as_('admin', format('select public.my_budget(%L, %L)::text', s, t.c('S04')));
  perform t.check('10 Admin sieht jedes Budget', r = '12', r);

  -- 11 Nicht-Admin
  r := t.as_('bmg', format('select public.admin_evaluate_matchday(%L)', t.md(s,1)));
  perform t.check('11 Auswertung durch Manager abgelehnt', r like 'ERR: Nur für Administratoren%', r);
  r := t.as_('bmg', format('select public.admin_correct_result(%L, 1, 1, %L)', t.m(s,1,'BMG'), 'x'));
  perform t.check('11 Korrektur durch Manager abgelehnt', r like 'ERR: Nur für Administratoren%', r);
  r := t.as_('bmg', format('select public.admin_move_matchday(%L, now(), %L)', t.md(s,3), 'x'));
  perform t.check('11 Verschieben durch Manager abgelehnt', r like 'ERR: Nur für Administratoren%', r);

  -- 28 Teilnehmer nach Saisonstart
  r := t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', s, t.c('T1')));
  perform t.check('28 hinzufügen nach Start abgelehnt', r like 'ERR: Die Teilnehmerliste ist eingefroren%', r);
  r := t.as_('admin', format('select public.admin_remove_club_from_season(%L, %L)', s, t.c('KOE')));
  perform t.check('28 entfernen nach Start abgelehnt', r like 'ERR: Die Teilnehmerliste ist eingefroren%', r);

  -- Admin handelt als Verein (Umschalter)
  r := t.as_('admin', format('select public.submit_chances(%L, 2, %L)::text', t.m(s,3,'KOE'), t.c('KOE')));
  perform t.check('Admin handelt als KOE', r = '13' and (select source from public.submissions where match_id = t.m(s,3,'KOE') and club_id = t.c('KOE')) = 'admin', r);

  -- 27 Spieltag verschieben
  perform t.submit(s, 3, 'BMG', 2);
  r := t.as_('admin', format('select public.admin_move_matchday(%L, %L, %L)', t.md(s,3), now() + interval '17 days', 'Feiertag'));
  perform t.check('27 verschoben', r = 'OK' and (select deadline from public.matchdays where id = t.md(s,3)) = now() + interval '17 days', r);
  perform t.check('27 Abgaben bleiben', t.sub(s,3,'BMG') = 2);
  perform t.check('27 Protokolleintrag', exists (select 1 from public.change_log where action = 'spieltag_verschoben' and reason = 'Feiertag' and old_values is not null and new_values is not null));
  r := t.submit(s, 3, 'BMG', 3); perform t.check('27 bis zur neuen Deadline änderbar', r not like 'ERR%', r);
  update public.matchdays set deadline = '2027-03-02 20:00+01' where id = t.md(s, 4);
  update public.matchdays set deadline = '2027-03-05 20:00+01' where id = t.md(s, 5);
  r := t.as_('admin', format('select public.admin_move_matchday(%L, %L, %L)', t.md(s,6), '2027-03-04 20:00+01', 'x'));
  perform t.check('27 höchstens zwei Spieltage pro Woche', r like 'ERR: In dieser Woche liegen bereits 2 Spieltage (erlaubt sind höchstens 2 pro Woche)%', r);
end $$;

-- ===== Saison B: Auswertung, Tabelle, Korrektur =======================
do $$
declare s uuid := t.new_season('B', array['BMG','S04','BVB','KOE']); r text; o text; o2 text; n int;
begin
  o := t.opp(s, 1, 'BMG');
  perform t.submit(s, 1, 'BMG', 5);
  perform t.submit(s, 1, o, 3);
  -- 4: die anderen beiden: einer setzt 0
  select short_name into o2 from public.clubs where short_name in ('S04','BVB','KOE') and short_name <> o order by short_name limit 1;
  perform t.submit(s, 1, o2, 0);
  perform t.submit(s, 1, t.opp(s,1,o2), 2);
  r := t.eval(s, 1);
  perform t.check('12 Auswertung', r = 'Spieltag 1 ausgewertet', r);
  perform t.check('12 Ergebnis = Abgaben', t.goals(s,1,'BMG') = 5 and t.goals(s,1,o) = 3);
  perform t.check('12 Punkte', t.pts(s,'BMG') = 3 and t.pts(s,o) = 0);
  perform t.check('12 Budget verbraucht', t.budget(s,'BMG') = 10 and t.budget(s,o) = 12);
  perform t.check('12 Tabelle: BMG vorn', t.rank(s,'BMG') = 1);
  perform t.check('04 0 Chancen: 0 Tore, keine Strafe, kein Zähler',
    t.goals(s,1,o2) = 0 and t.budget(s,o2) = 15 and (t.sc(s,o2)).miss_streak = 0
    and (select home_missed or away_missed from public.matches where id = t.m(s,1,o2)) = false);

  -- 13 zweimal auswerten
  n := (select count(*) from public.budget_ledger where season_id = s);
  r := t.as_('admin', format('select public.admin_evaluate_matchday(%L)', t.md(s,1)));
  perform t.check('13 zweiter Versuch: Hinweis', r = 'Spieltag 1 wurde bereits ausgewertet', r);
  perform t.check('13 zweiter Versuch ändert nichts', (select count(*) from public.budget_ledger where season_id = s) = n);

  -- 14 beide versäumen
  r := t.eval(s, 2);
  perform t.check('14 beide versäumen: 0:0', t.goals(s,2,'BMG') = 0 and t.goals(s,2,t.opp(s,2,'BMG')) = 0);
  perform t.check('14 je minus 2', t.budget(s,'BMG') = 8 and t.budget(s,t.opp(s,2,'BMG')) = (case when t.opp(s,2,'BMG') = o then 10 when t.opp(s,2,'BMG') = o2 then 13 else 11 end));
  perform t.check('14 je 1 Punkt', (select home_goals = away_goals and home_missed and away_missed from public.matches where id = t.m(s,2,'BMG')));

  -- 26 Ergebniskorrektur Spieltag 1: BMG 5 -> 7
  r := t.as_('admin', format('select public.admin_correct_result(%L, %s, %s, %L)',
        t.m(s,1,'BMG'),
        case when (select home_club_id from public.matches where id = t.m(s,1,'BMG')) = t.c('BMG') then 7 else 3 end,
        case when (select home_club_id from public.matches where id = t.m(s,1,'BMG')) = t.c('BMG') then 3 else 7 end,
        'Tippfehler'));
  perform t.check('26 Korrektur ok', r = 'OK', r);
  perform t.check('26 Ergebnis angepasst', t.goals(s,1,'BMG') = 7);
  perform t.check('26 Budget angepasst', t.budget(s,'BMG') = 6, t.budget(s,'BMG')::text);
  perform t.check('26 Protokoll mit Grund', exists (select 1 from public.change_log where action = 'ergebniskorrektur' and reason = 'Tippfehler'));
  -- Lücke geschlossen: Korrektur über das Budget hinaus
  n := (select count(*) from public.budget_ledger where season_id = s);
  r := t.as_('admin', format('select public.admin_correct_result(%L, %s, %s, %L)',
        t.m(s,1,'BMG'),
        case when (select home_club_id from public.matches where id = t.m(s,1,'BMG')) = t.c('BMG') then 20 else 3 end,
        case when (select home_club_id from public.matches where id = t.m(s,1,'BMG')) = t.c('BMG') then 3 else 20 end,
        'zu viel'));
  perform t.check('Lücke: Korrektur ins Minus abgelehnt', r like 'ERR: Korrektur abgelehnt: Das Budget von BMG würde negativ (es fehlen 7 Chancen)%', r);
  perform t.check('Lücke: nichts verändert', t.goals(s,1,'BMG') = 7 and t.budget(s,'BMG') = 6
    and (select count(*) from public.budget_ledger where season_id = s) = n);

  -- Unveränderlichkeit
  r := t.as_('admin', 'delete from public.budget_ledger returning 1');
  perform t.check('Historie: Buchungen nicht löschbar (auch Admin)', r like 'ERR%', r);
  begin
    delete from public.budget_ledger where season_id = s;
    perform t.check('Historie: Buchungen nicht löschbar (Datenbank-Superuser)', false);
  exception when others then
    perform t.check('Historie: Buchungen nicht löschbar (Datenbank-Superuser)', sqlerrm like 'Historische Daten%', sqlerrm);
  end;
end $$;

-- ===== Versäumnisse ===================================================
do $$
declare s uuid; r text; o text;
begin
  -- 15
  s := t.new_season('C', array['BMG','S04','BVB','KOE']);
  o := t.opp(s, 1, 'BMG');
  perform t.submit(s, 1, o, 4);
  perform t.eval(s, 1);
  perform t.check('15 0:4', t.goals(s,1,'BMG') = 0 and t.goals(s,1,o) = 4);
  perform t.check('15 minus 2', t.budget(s,'BMG') = 13);
  perform t.check('15 Zähler 1', (t.sc(s,'BMG')).miss_streak = 1);
  perform t.check('15 Strafbuchung mit Ursache', exists (select 1 from public.budget_ledger where season_id = s and club_id = t.c('BMG') and kind = 'strafe' and amount = -2 and reason like 'Versäumte Abgabe Spieltag 1'));

  -- 16 alle Spieltage geplant, Abzug von der spätesten Abgabe
  s := t.new_season('D', array['BMG','S04','BVB','KOE']);
  perform t.submit(s, 2, 'BMG', 2); perform t.submit(s, 3, 'BMG', 2); perform t.submit(s, 4, 'BMG', 2);
  perform t.submit(s, 5, 'BMG', 2); perform t.submit(s, 6, 'BMG', 3);
  perform t.eval(s, 1);
  perform t.check('16 Abzug bei Spieltag 6', t.sub(s,6,'BMG') = 1 and t.sub(s,5,'BMG') = 2);
  perform t.check('16 Gesamtbudget 13, frei 4', t.total(s,'BMG') = 13 and t.budget(s,'BMG') = 4);

  -- 17 letzte Abgabe hat nur 1 Chance
  s := t.new_season('E', array['BMG','S04','BVB','KOE']);
  perform t.submit(s, 2, 'BMG', 3); perform t.submit(s, 3, 'BMG', 1);
  perform t.eval(s, 1);
  perform t.check('17 1 bei Spieltag 3, 1 bei Spieltag 2', t.sub(s,3,'BMG') = 0 and t.sub(s,2,'BMG') = 2);
  perform t.check('17 frei unverändert 11', t.budget(s,'BMG') = 11);

  -- 18/19 nur noch 1 bzw. 0 Chancen
  s := t.new_season('F', array['BMG','S04','BVB','KOE']);
  perform t.submit(s, 1, 'BMG', 14);
  perform t.eval(s, 1);
  perform t.eval(s, 2);
  perform t.check('18 Abzug 1, Budget 0', t.total(s,'BMG') = 0 and t.budget(s,'BMG') = 0
    and exists (select 1 from public.budget_ledger where season_id = s and club_id = t.c('BMG') and kind = 'strafe' and amount = -1));
  perform t.eval(s, 3);
  perform t.check('19 Budget bleibt 0', t.total(s,'BMG') = 0 and t.budget(s,'BMG') = 0);
  perform t.check('19 Zähler läuft trotzdem', (t.sc(s,'BMG')).miss_streak = 2);
end $$;

-- ===== Inaktivität ====================================================
do $$
declare s uuid; r text; k int; o text;
begin
  -- 20/21
  s := t.new_season('G', array['BMG','S04','BVB','KOE']);
  perform t.eval(s, 1); perform t.eval(s, 2); perform t.eval(s, 3);
  perform t.check('20 drei Versäumnisse: noch aktiv', (t.sc(s,'BMG')).miss_streak = 3 and not (t.sc(s,'BMG')).is_inactive);
  perform t.submit(s, 4, 'BMG', 0); perform t.eval(s, 4);
  perform t.check('21 gültige Abgabe setzt Zähler auf 0', (t.sc(s,'BMG')).miss_streak = 0);
  perform t.eval(s, 5);
  perform t.check('21 danach wieder 1', (t.sc(s,'BMG')).miss_streak = 1 and not (t.sc(s,'BMG')).is_inactive);

  -- 22
  s := t.new_season('H', array['BMG','S04','BVB','KOE']);
  for k in 1..4 loop perform t.eval(s, k); end loop;
  perform t.check('22 vier Versäumnisse: inaktiv', (t.sc(s,'BMG')).is_inactive);
  perform t.check('22 vierte Versäumnis normal bestraft', t.total(s,'BMG') = 7 and t.goals(s,4,'BMG') = 0);
  perform t.check('22 bleibt in Liga und Tabelle', (select count(*) from public.league_table(s)) = 4 and t.rank(s,'BMG') is not null);
  r := t.submit(s, 5, 'BMG', 1);
  perform t.check('22 inaktiver Manager kann nicht selbst abgeben', r like 'ERR: Der Verein ist inaktiv%', r);
  perform t.check('22 Protokolleintrag inaktiv', exists (select 1 from public.change_log where action = 'inaktiv'));

  -- 23 (6 Vereine, damit nach Inaktivität genug Spiele bleiben)
  s := t.new_season('I', array['BMG','S04','BVB','KOE','T1','T2']);
  perform t.submit(s, 1, 'BMG', 12);
  for k in 1..10 loop perform t.fill_zero(s, k, 'BMG'); end loop;
  for k in 1..5 loop perform t.eval(s, k); end loop;
  perform t.check('23 inaktiv mit 5 Chancen', (t.sc(s,'BMG')).is_inactive and t.budget(s,'BMG') = 5);
  o := t.opp(s, 6, 'BMG');
  r := t.as_('admin', format('select public.submit_chances(%L, 1, %L)::text', t.m(s,6,o), t.c(o)));
  perform t.check('23 Gegner gibt 1 ab', r not like 'ERR%', r);
  for k in 6..10 loop perform t.eval(s, k); end loop;
  perform t.check('23 Automatik 2, 2, 1', t.goals(s,6,'BMG') = 2 and t.goals(s,7,'BMG') = 2 and t.goals(s,8,'BMG') = 1,
    format('%s %s %s', t.goals(s,6,'BMG'), t.goals(s,7,'BMG'), t.goals(s,8,'BMG')));
  perform t.check('23 Budget danach 0', t.total(s,'BMG') = 0 and t.budget(s,'BMG') = 0);
  perform t.check('24 0 Chancen: 0 Tore', t.goals(s,9,'BMG') = 0 and t.goals(s,10,'BMG') = 0);
  perform t.check('24 Gegner spielt normal (kein Freilos)', t.goals(s,6,o) = 1
    and exists (select 1 from public.matches where id = t.m(s,9,'BMG')));
  perform t.check('Automatik ist kein Versäumnis', (select count(*) from public.budget_ledger where season_id = s and club_id = t.c('BMG') and kind = 'strafe') = 4);

  -- 23 Variante + 25 Wiedereinstieg
  s := t.new_season('J', array['BMG','S04','BVB','KOE','T1','T2']);
  perform t.submit(s, 1, 'BMG', 10);
  perform t.submit(s, 6, 'BMG', 6); perform t.submit(s, 7, 'BMG', 6);
  for k in 1..5 loop perform t.eval(s, k); end loop;
  perform t.check('23V inaktiv', (t.sc(s,'BMG')).is_inactive);
  perform t.check('23V künftige Abgaben ersetzt, Reservierungen frei', t.sub(s,6,'BMG') is null and t.sub(s,7,'BMG') is null
    and t.budget(s,'BMG') = 7 and t.total(s,'BMG') = 7);
  r := t.as_('bmg', format('select public.request_reentry(%L)', s));
  perform t.check('25 Antrag gestellt', r = 'OK' and (t.sc(s,'BMG')).reentry_requested, r);
  perform t.eval(s, 6);
  perform t.check('25 bis zur Bestätigung läuft die Automatik', t.goals(s,6,'BMG') = 2
    and (select source from public.submissions where match_id = t.m(s,6,'BMG') and club_id = t.c('BMG')) = 'auto');
  r := t.submit(s, 7, 'BMG', 3);
  perform t.check('25 vor Bestätigung keine eigene Abgabe', r like 'ERR: Der Verein ist inaktiv%', r);
  r := t.as_('bmg', format('select public.admin_confirm_reentry(%L, %L, %L)', s, t.c('BMG'), 'x'));
  perform t.check('25 Manager kann nicht selbst bestätigen', r like 'ERR: Nur für Administratoren%', r);
  r := t.as_('admin', format('select public.admin_confirm_reentry(%L, %L, %L)', s, t.c('BMG'), 'Manager ist zurück'));
  perform t.check('25 bestätigt: Zähler 0, aktiv', r = 'OK' and not (t.sc(s,'BMG')).is_inactive and (t.sc(s,'BMG')).miss_streak = 0, r);
  r := t.submit(s, 7, 'BMG', 3);
  perform t.check('25 eigene Abgabe wieder möglich', r = '2', r);
  perform t.eval(s, 7);
  perform t.check('25 eigene Abgabe zählt', t.goals(s,7,'BMG') = 3);
end $$;

-- ===== Spielplan mit 5 und 7 Vereinen (30) ============================
do $$
declare s uuid; n int; c text; r text;
begin
  foreach n in array array[5, 7] loop
    s := t.new_season('P' || n, (array['BMG','S04','BVB','KOE','T1','T2','T3'])[1:n]);
    perform t.check(format('30 (%s) Spieltage', n), (select count(*) from public.matchdays where season_id = s) = 2 * n);
    perform t.check(format('30 (%s) jeder Verein gleich oft spielfrei (2x)', n),
      (select bool_and(cnt = 2 * n - 2 * (n - 1)) from (
         select sc.club_id, (select count(*) from public.matchdays d where d.season_id = s
                and not exists (select 1 from public.matches m where m.matchday_id = d.id and sc.club_id in (m.home_club_id, m.away_club_id))) cnt
           from public.season_clubs sc where sc.season_id = s) x));
    perform t.check(format('30 (%s) Heim = Auswärts je Verein', n),
      (select bool_and(h = a) from (
         select sc.club_id,
           (select count(*) from public.matches m join public.matchdays d on d.id = m.matchday_id where d.season_id = s and m.home_club_id = sc.club_id) h,
           (select count(*) from public.matches m join public.matchdays d on d.id = m.matchday_id where d.season_id = s and m.away_club_id = sc.club_id) a
         from public.season_clubs sc where sc.season_id = s) x));
    perform t.check(format('30 (%s) jedes Paar genau 2x', n),
      (select bool_and(cnt = 2) from (
         select least(home_club_id::text, away_club_id::text), greatest(home_club_id::text, away_club_id::text), count(*) cnt
           from public.matches m join public.matchdays d on d.id = m.matchday_id where d.season_id = s group by 1, 2) x)
      and (select count(*) from (select distinct least(home_club_id::text, away_club_id::text), greatest(home_club_id::text, away_club_id::text)
           from public.matches m join public.matchdays d on d.id = m.matchday_id where d.season_id = s) y) = n * (n - 1) / 2);
  end loop;

  -- Spielfrei ist kein Versäumnis
  s := (select id from public.seasons where name = 'P5');
  select x into c from unnest(array['BMG','S04','BVB','KOE','T1']) x where t.m(s, 1, x) is null;
  perform t.eval(s, 1);
  perform t.check('30 spielfrei: kein Abzug, kein Zähler', t.total(s, c) = 20 and (t.sc(s, c)).miss_streak = 0, c);

  -- Höchstens zwei Spieltage pro Woche (Original-Deadlines eines neuen Plans)
  r := t.as_('admin', format('select public.admin_create_season(%L)::text', 'W7'));
  s := r::uuid;
  perform t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', s, t.c(x))) from unnest(array['BMG','S04','BVB','KOE','T1','T2','T3']) x;
  perform t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L, %L)', s, '2027-01-04', '{2,5}', '20:00'));
  perform t.check('30 höchstens zwei Spieltage pro Woche',
    (select max(cnt) from (select date_trunc('week', deadline at time zone 'Europe/Berlin'), count(*) cnt
       from public.matchdays where season_id = s group by 1) x) = 2);
  perform t.check('30 Deadline Di/Fr 20:00 deutscher Zeit',
    (select bool_and(extract(isodow from deadline at time zone 'Europe/Berlin') in (2,5)
                 and (deadline at time zone 'Europe/Berlin')::time = '20:00') from public.matchdays where season_id = s)
    and (select min(deadline) from public.matchdays where season_id = s) = '2027-01-05 20:00:00+01');
  r := t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L, %L)', s, '2027-01-04', '{1,2,5}', '20:00'));
  perform t.check('30 drei Wochentage abgelehnt', r like 'ERR%', r);
end $$;

-- ===== Tabelle bei Gleichstand (31) ===================================
create function t.table_case(p_name text, p_games text[][]) returns uuid language plpgsql as $$
declare s uuid; i int; d uuid; x text;
begin
  insert into public.seasons (name) values (p_name) returning id into s;
  foreach x in array array['BMG','S04','BVB','KOE'] loop
    insert into public.season_clubs (season_id, club_id) values (s, t.c(x));
  end loop;
  update public.seasons set status = 'laufend' where id = s;
  for i in 1 .. array_length(p_games, 1) loop
    insert into public.matchdays (season_id, number, round, deadline, evaluated_at)
    values (s, i, 'hin', now() - interval '1 day', now()) returning id into d;
    insert into public.matches (matchday_id, home_club_id, away_club_id, home_goals, away_goals)
    values (d, t.c(p_games[i][1]), t.c(p_games[i][3]), p_games[i][2]::int, p_games[i][4]::int);
  end loop;
  return s;
end $$;

do $$
declare s uuid;
begin
  s := t.table_case('T-pts', array[['BMG','1','S04','0']]);
  perform t.check('31a Punkte', t.rank(s,'BMG') = 1 and t.rank(s,'S04') = 4);
  s := t.table_case('T-gd', array[['BMG','3','BVB','0'], ['S04','1','KOE','0']]);
  perform t.check('31b Tordifferenz', t.rank(s,'BMG') = 1 and t.rank(s,'S04') = 2);
  s := t.table_case('T-wins', array[['BMG','2','BVB','0'], ['BMG','0','KOE','2'], ['S04','0','BVB','0'], ['S04','0','KOE','0'], ['S04','0','BVB','0']]);
  perform t.check('31c Siege', t.rank(s,'BMG') = 2 and t.rank(s,'S04') = 3);
  s := t.table_case('T-h2h', array[['S04','1','BMG','0'], ['BMG','1','BVB','0'], ['S04','0','KOE','1']]);
  perform t.check('31d direkter Vergleich', t.rank(s,'S04') = 2 and t.rank(s,'BMG') = 3);
  s := t.table_case('T-maxwin', array[['BMG','3','BVB','0'], ['BMG','0','KOE','2'], ['S04','2','BVB','0'], ['S04','0','KOE','1']]);
  perform t.check('31e höchster Saisonsieg', t.rank(s,'BMG') = 2 and t.rank(s,'S04') = 3);
  s := t.table_case('T-maxloss', array[['BMG','3','BVB','0'], ['BMG','1','KOE','0'], ['BMG','0','BVB','1'], ['BMG','0','KOE','2'],
                                        ['S04','3','BVB','0'], ['S04','1','KOE','0'], ['S04','0','BVB','3']]);
  perform t.check('31f geringste Saisonniederlage', t.rank(s,'BMG') = 1 and t.rank(s,'S04') = 2);
  s := t.table_case('T-shared', array[['BMG','1','BVB','0'], ['S04','1','KOE','0']]);
  perform t.check('31g Gleichstand: gleicher Rang', t.rank(s,'BMG') = 1 and t.rank(s,'S04') = 1 and t.rank(s,'BVB') = 3);
end $$;

-- ===== Bonus aus der Vorsaison (Abschnitt 10) =========================
do $$
declare p uuid; s uuid; r text; x text;
begin
  p := t.table_case('Vorsaison', array[['BMG','3','S04','0'], ['S04','2','BVB','0'], ['BVB','1','KOE','0']]);
  update public.seasons set status = 'beendet', bonus_scheme = '{3,1,0,0,0}' where id = p;
  r := t.as_('admin', format('select public.admin_create_season(%L)::text', 'Neu'));
  s := r::uuid;
  foreach x in array array['BMG','S04','BVB','KOE'] loop
    perform t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', s, t.c(x)));
  end loop;
  perform t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L)', s, current_date + 1, '{3}'));
  r := t.as_('admin', format('select public.admin_start_season(%L, %L)', s, p));
  perform t.check('Bonus: Start mit Vorsaison', r = 'OK', r);
  perform t.check('Bonus: Meister +3, Vize +1', t.total(s,'BMG') = 18 and t.total(s,'S04') = 16
     and t.total(s,'BVB') = 15 and t.total(s,'KOE') = 15,
     format('BMG %s S04 %s BVB %s', t.total(s,'BMG'), t.total(s,'S04'), t.total(s,'BVB')));
end $$;

select count(*) filter (where ok) as bestanden, count(*) filter (where not ok) as fehlgeschlagen from t.results;
select name, detail from t.results where not ok;
