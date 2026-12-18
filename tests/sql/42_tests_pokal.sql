-- Version 1.5, Teil 5: Pokal
do $$
declare x text; p record; v_per uuid; v_cup uuid; v_n int; v_p int := 1; v_rounds int; r1 uuid; m record; ms uuid[]; i int;
        v_rd record; v_ok boolean;
begin
  -- Elfmeterschießen als Baustein
  select * into p from public._cup_penalties('LLLLLLLLLL', 'MMMMMMMMMM', 'MMMMMMMMMM', 'MMMMMMMMMM');
  perform t.check('K1 vorzeitig entschieden: 3:0 nach drei Durchgängen', p.ph = 3 and p.pa = 0 and jsonb_array_length(p.log) = 6, p.log::text);
  select * into p from public._cup_penalties('LLLLLMLLLL', 'RRRRRRRRRR', 'LLLLLLLLLL', 'RRRRRMRRRR');
  perform t.check('K2 Sudden Death: 5:5, dann hält der Gäste-Torwart den 6. Schuss', p.ph = 5 and p.pa = 6 and jsonb_array_length(p.log) = 12, p.log::text);
  select * into p from public._cup_penalties(null, null, 'LLLLLLLLLL', null);
  perform t.check('K3 fehlende Elfmeter: alle verschossen, Torwart hält nichts', p.ph = 0 and p.pa >= 3, p.log::text);
  select * into p from public._cup_penalties('LLLLLLLLLL', 'RRRRRRRRRR', 'LLLLLLLLLL', 'RRRRRRRRRR');
  perform t.check('K4 zehn Durchgänge ohne Sieger: 10:10', p.ph = 10 and p.pa = 10);

  -- Spielzeit mit Pokal
  update public.seasons set status = 'beendet' where status <> 'beendet';
  update public.periods set status = 'beendet' where status <> 'beendet';
  update public.clubs set registered = false;
  update public.clubs set registered = true where short_name in ('BMG', 'S04', 'BVB', 'KOE', 'UNTA', 'UNTB', 'UNTC', 'UNTD', 'ZN1', 'ZN2');
  perform t.as_('admin', 'select public.admin_prepare_period(''POKAL-SZ'')::text');
  v_per := public._open_period();
  -- alle in eine Liga, damit es eine Liga mit 10 Vereinen gibt
  for m in select sc.club_id from public.season_clubs sc join public.seasons s on s.id = sc.season_id
            where s.period_id = v_per and s.league_id <> (select id from public.leagues where name = 'Chancenliga') loop
    perform t.as_('admin', format('select public.admin_move_club(%L, %L)', m.club_id, (select id from public.leagues where name = 'Chancenliga')));
  end loop;
  x := t.as_('admin', format('select public.admin_plan_period(%L, %L, %L, false)::text', current_date + 2, '{2,5}', '20:00'));
  x := t.as_('admin', 'select public.admin_start_period()::text');
  select id into v_cup from public.cups where period_id = v_per;
  perform t.check('K5 Pokal beim Start der Spielzeit angelegt', v_cup is not null, x);
  select count(*) into v_n from public.cup_clubs where cup_id = v_cup;
  while v_p * 2 <= v_n loop v_p := v_p * 2; end loop;
  v_rounds := (select rounds from public.cups where id = v_cup);
  perform t.check('K6 alle Vereine der Spielzeit im Pokal (auch KI)',
    v_n = (select count(*) from public.season_clubs sc join public.seasons s on s.id = sc.season_id where s.period_id = v_per), v_n::text);
  perform t.check('K7 Rundenzahl mit Vorrunde', v_rounds = round(ln(v_p) / ln(2))::int + case when v_p < v_n then 1 else 0 end, v_rounds::text);
  select id into r1 from public.cup_rounds where cup_id = v_cup and number = 1;
  perform t.check('K8 Vorrunde: 2·(n − p) spielen, die anderen haben Freilos (3 Chancen weniger)',
    (select count(*) from public.cup_matches where round_id = r1) = case when v_p < v_n then v_n - v_p else v_n / 2 end
    and (select count(*) from public.cup_clubs where cup_id = v_cup and freilos) = case when v_p < v_n then 2 * v_p - v_n else 0 end
    and not exists (select 1 from public.cup_clubs where cup_id = v_cup and budget <> 3 * v_rounds + 1 - case when freilos then 3 else 0 end));
  perform t.check('K9 Termine: Runden aufsteigend, Finale nach dem Saisonfinale',
    not exists (select 1 from public.cup_rounds a join public.cup_rounds b on b.cup_id = a.cup_id and b.number = a.number + 1
                 where a.cup_id = v_cup and b.deadline <= a.deadline)
    and (select deadline from public.cup_rounds where cup_id = v_cup and number = v_rounds) > (select final_at from public.periods where id = v_per)
    and (select name from public.cup_rounds where cup_id = v_cup and number = v_rounds) = 'Finale');

  -- Abgaben
  select array_agg(id order by id) into ms from public.cup_matches where round_id = r1;
  select * into m from public.cup_matches where id = ms[1];
  x := t.as_('admin', format('select public.cup_submit(%L, %L, 99, null, null, null)', m.id, m.home_club_id));
  perform t.check('K10 nicht mehr als das Pokalbudget', x like 'ERR%Pokal%', x);
  x := t.as_('admin', format('select public.cup_submit(%L, %L, 1, %L, null, null)', m.id, m.home_club_id, 'LLL'));
  perform t.check('K11 Elfmeter: alle 10 oder keine', x like 'ERR%', x);
  x := t.as_('admin', format('select public.cup_submit(%L, %L, 1, null, null, 50.5)', m.id, m.home_club_id));
  perform t.check('K12 Schätzzahl nur 1,00 bis 50,00', x like 'ERR%', x);
  x := t.as_('admin', format('select public.cup_submit(%L, %L, 1, null, null, null)', m.id, t.c('BMG')));
  perform t.check('K13 nur die beiden Vereine des Spiels', x like 'ERR%' or t.c('BMG') in (m.home_club_id, m.away_club_id), x);
  x := t.as_('bmg', 'select count(*)::text from public.cup_submissions');
  perform t.check('K14 Abgaben anderer bleiben geheim', x like 'ERR%', x);

  -- Spiel 1: regulär 3:1; Spiel 2: 2:2, Heim gewinnt das Elfmeterschießen; Spiel 3: 1:1, alles gleich, Heim tippt, Gast nicht
  perform t.as_('admin', format('select public.cup_submit(%L, %L, 3, null, null, null)', ms[1], (select home_club_id from public.cup_matches where id = ms[1])));
  perform t.as_('admin', format('select public.cup_submit(%L, %L, 1, null, null, null)', ms[1], (select away_club_id from public.cup_matches where id = ms[1])));
  if cardinality(ms) >= 2 then
    perform t.as_('admin', format('select public.cup_submit(%L, %L, 2, %L, %L, 10)', ms[2], (select home_club_id from public.cup_matches where id = ms[2]), 'LLLLLLLLLL', 'MMMMMMMMMM'));
    perform t.as_('admin', format('select public.cup_submit(%L, %L, 2, %L, %L, 10)', ms[2], (select away_club_id from public.cup_matches where id = ms[2]), 'MMMMMMMMMM', 'MMMMMMMMMM'));
  end if;
  if cardinality(ms) >= 3 then
    perform t.as_('admin', format('select public.cup_submit(%L, %L, 1, %L, %L, 25)', ms[3], (select home_club_id from public.cup_matches where id = ms[3]), 'LLLLLLLLLL', 'RRRRRRRRRR'));
    perform t.as_('admin', format('select public.cup_submit(%L, %L, 1, %L, %L, null)', ms[3], (select away_club_id from public.cup_matches where id = ms[3]), 'LLLLLLLLLL', 'RRRRRRRRRR'));
  end if;
  perform t.check('K15 vor der Auswertung keine Schätzzahlen im Überblick',
    not exists (select 1 from jsonb_array_elements(public.cup_overview(v_cup) -> 'rounds' -> 0 -> 'matches') e where e ? 'guess_home' and e ->> 'guess_home' is not null));
  x := t.as_('admin', format('select public.admin_cup_evaluate(%L)::text', r1));
  perform t.check('K16 vor dem Abgabeschluss keine Auswertung', x like 'ERR%', x);
  update public.cup_rounds set deadline = now() - interval '1 minute' where id = r1;
  x := t.as_('bmg', format('select public.admin_cup_evaluate(%L)::text', r1));
  perform t.check('K17 Auswertung nur Haupt-Admin (sonst automatisch)', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_cup_evaluate(%L)::text', r1));
  perform t.check('K18 Runde ausgewertet', x not like 'ERR%' and (select evaluated_at is not null from public.cup_rounds where id = r1), x);

  select * into m from public.cup_matches where id = ms[1];
  perform t.check('K19 regulärer Sieg, Bonus-Chance für den Sieger',
    m.decided_by = 'regulaer' and m.winner_club_id = m.home_club_id
    and (select bonus from public.cup_clubs where cup_id = v_cup and club_id = m.home_club_id) = 1
    and public._cup_budget(v_cup, m.home_club_id) = (select budget from public.cup_clubs where cup_id = v_cup and club_id = m.home_club_id) + 1 - 3);
  if cardinality(ms) >= 2 then
    select * into m from public.cup_matches where id = ms[2];
    perform t.check('K20 Elfmeterschießen entscheidet', m.decided_by = 'elfmeter' and m.pen_home > m.pen_away and m.winner_club_id = m.home_club_id,
      coalesce(m.decided_by, '-') || ' ' || coalesce(m.pen_home::text, '-') || ':' || coalesce(m.pen_away::text, '-'));
    perform t.check('K21 Bericht zum Elfmeterschießen', (select category from public.cup_reports where match_id = ms[2]) = 'elfmeter'
      and (select body from public.cup_reports where match_id = ms[2]) like '%Elfmeterschie%');
  end if;
  if cardinality(ms) >= 3 then
    select * into m from public.cup_matches where id = ms[3];
    perform t.check('K22 Schätzfrage: wer keine Zahl abgibt, verliert', m.decided_by = 'schaetzfrage' and m.winner_club_id = m.home_club_id
      and m.guess_target between 1 and 50, coalesce(m.decided_by, '-'));
  end if;
  perform t.check('K23 Verlierer ausgeschieden, Sieger und Freilose in der nächsten Runde ausgelost',
    (select count(*) from public.cup_clubs where cup_id = v_cup and out_round = 1) = cardinality(ms)
    and (select count(*) * 2 from public.cup_matches cm join public.cup_rounds cr on cr.id = cm.round_id where cr.cup_id = v_cup and cr.number = 2)
        = case when v_rounds > 1 then v_n - cardinality(ms) else 0 end);
  perform t.check('K24 KI-Vereine geben im Pokal selbst ab',
    not exists (select 1 from public.cup_matches cm join public.clubs c on c.id in (cm.home_club_id, cm.away_club_id) and c.is_ai
                 where cm.round_id = r1 and not exists (select 1 from public.cup_submissions s where s.match_id = cm.id and s.club_id = c.id)));
  perform t.check('K25 jedes Spiel hat einen Bericht', (select count(*) from public.cup_reports r join public.cup_matches cm on cm.id = r.match_id where cm.round_id = r1) = cardinality(ms));

  -- Restliche Runden ohne Abgaben bis zum Finale: Entscheidung über die weiteren Stufen
  for i in 2 .. v_rounds loop
    select * into v_rd from public.cup_rounds where cup_id = v_cup and number = i;
    if i = 2 then
      -- 1:1, zehn Elfmeter ohne Sieger, nur der Heimverein gibt eine Schätzzahl ab
      select * into m from public.cup_matches where round_id = v_rd.id order by id limit 1;
      perform t.as_('admin', format('select public.cup_submit(%L, %L, 1, %L, %L, 25)', m.id, m.home_club_id, 'LLLLLLLLLL', 'RRRRRRRRRR'));
      perform t.as_('admin', format('select public.cup_submit(%L, %L, 1, %L, %L, null)', m.id, m.away_club_id, 'LLLLLLLLLL', 'RRRRRRRRRR'));
    end if;
    update public.cup_rounds set deadline = now() - interval '1 minute' where id = v_rd.id;
    perform t.as_('admin', format('select public.admin_cup_evaluate(%L)::text', v_rd.id));
    if i = 2 then
      select * into m from public.cup_matches where id = m.id;
      perform t.check('K22b Schätzfrage nach 10:10 im Elfmeterschießen: wer keine Zahl abgibt, verliert',
        m.decided_by = 'schaetzfrage' and m.winner_club_id = m.home_club_id and m.pen_home = 10 and m.pen_away = 10
        and m.guess_target between 1 and 50 and (select category from public.cup_reports where match_id = m.id) = 'schaetzfrage',
        coalesce(m.decided_by, '-'));
    end if;
  end loop;
  perform t.check('K26 Pokal beendet, Sieger steht fest',
    (select status = 'beendet' and winner_club_id is not null from public.cups where id = v_cup));
  perform t.check('K27 Finalbericht mit großem Gewicht',
    (select r.weight from public.cup_reports r join public.cup_matches cm on cm.id = r.match_id join public.cup_rounds cr on cr.id = cm.round_id
      where cr.cup_id = v_cup and cr.number = v_rounds) = 99);
  v_ok := not exists (select 1 from public.cup_matches cm join public.cup_rounds cr on cr.id = cm.round_id
                       where cr.cup_id = v_cup and cm.winner_club_id is null);
  perform t.check('K28 jedes Spiel entschieden, nie ein Unentschieden', v_ok);
  perform t.check('K29 alle Berichte vollständig ausgefüllt',
    not exists (select 1 from public.cup_reports r join public.cup_matches cm on cm.id = r.match_id join public.cup_rounds cr on cr.id = cm.round_id
                 where cr.cup_id = v_cup and (r.headline ~ '[{}]' or r.body ~ '[{}]')));
  perform t.check('K30 alle Textbausteine ohne offene Platzhalter',
    not exists (select 1 from jsonb_each(public._cup_texts()) k, jsonb_array_elements_text((k.value -> 'h') || (k.value -> 'b')) tx
                 where public._fill(tx, public._club_vars('W', t.c('BMG')) || public._club_vars('L', t.c('S04')) || public._club_vars('H', t.c('BMG'))
                         || public._club_vars('A', t.c('S04')) || jsonb_build_object('E', '2:1', 'ER', '1:1', 'P', '5:4', 'R', 'Halbfinale',
                         'Z', '12,34', 'GW', '12,00', 'GL', '30,00', 'X', 'Losfee Hilde Hirsch')) ~ '[{}]'));
  x := t.as_('bmg', format('select public.my_cup(%L)::text', t.c('BMG')));
  perform t.check('K31 eigener Pokalstand abrufbar', x not like 'ERR%' and (x::jsonb ->> 'cup_id')::uuid = v_cup, x);
  update public.seasons set status = 'beendet' where period_id = v_per;
  update public.periods set status = 'beendet' where id = v_per;
end $$;
