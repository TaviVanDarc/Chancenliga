-- Version 2.0, Teil 4: Supercup (baut auf den Spielzeiten aus 46 auf: CLQ-A/B als Vorsaison, CLQ-NEU als neue Spielzeit)
do $$
declare p2 uuid; v_sa uuid; v_sb uuid; sc1 uuid; sc2 uuid; s uuid; x text; v_cup uuid; j jsonb;
begin
  select id into p2 from public.periods where name = 'CLQ-NEU';
  select system_id into v_sa from public.leagues where id = public._default_league();
  select id into v_sb from public.league_systems where name = 'CL-System B';
  update public.periods set supercup_at = now() + interval '1 day' where id = p2;
  -- eine laufende Liga-Saison in der neuen Spielzeit (für den Joker)
  update public.seasons set status = 'beendet' where status <> 'beendet';
  s := t.new_season_in('SC-LIGA', array['BMG', 'UNTA', 'S04', 'BVB'], public._default_league());
  update public.seasons set period_id = p2 where id = s;

  sc1 := public._supercup_create(p2, v_sa);
  sc2 := public._supercup_create(p2, v_sb);
  perform t.check('S1 System A: Meister BMG gegen Pokalsieger UNTA',
    (select home_club_id = t.c('BMG') and away_club_id = t.c('UNTA') and away_source = 'pokalsieger' from public.supercups where id = sc1));
  perform t.check('S2 System B ohne Pokal: Meister gegen Vizemeister',
    (select home_club_id = t.c('ZN3') and away_club_id = t.c('ZN4') and away_source = 'vizemeister' from public.supercups where id = sc2));
  perform t.check('S3 kein zweiter Supercup je System und Spielzeit', public._supercup_create(p2, v_sa) is null);
  update public.periods set supercup_at = now() + interval '1 hour' where id = p2;
  delete from public.supercups where id = sc2;
  sc2 := public._supercup_create(p2, v_sb);
  perform t.check('S3a zu knapper Termin: Abgabeschluss am nächsten Tag um 20 Uhr',
    (select deadline > now() + interval '12 hours' and extract(hour from deadline at time zone 'Europe/Berlin') = 20 from public.supercups where id = sc2));
  update public.periods set supercup_at = now() + interval '1 day' where id = p2;

  -- Meister ist auch Pokalsieger → Pokalfinalist
  select c.id into v_cup from public.cups c join public.periods p on p.id = c.period_id where c.name = 'Pokal Test';
  update public.cups set winner_club_id = t.c('BMG') where id = v_cup;
  delete from public.supercups where id = sc1;
  sc1 := public._supercup_create(p2, v_sa);
  perform t.check('S4 Meister = Pokalsieger: Pokalfinalist rückt nach',
    (select away_club_id = t.c('UNTA') and away_source = 'pokalfinalist' from public.supercups where id = sc1));
  update public.cups set winner_club_id = t.c('UNTA') where id = v_cup;

  -- Abgabe prüfen
  x := t.as_('bmg', format('select public.supercup_submit(%L, %L, %L, %L)', sc1, t.c('BMG'), 'FFFFFF', 'DDDDDDD'));
  perform t.check('S5 genau 7 Angriffe nötig', x like 'ERR%7 Angriffe%', x);
  x := t.as_('bmg', format('select public.supercup_submit(%L, %L, %L, %L)', sc1, t.c('BMG'), 'FFFFFFF', 'DDDDDDX'));
  perform t.check('S6 nur gültige Abwehrarten', x like 'ERR%Abwehr%', x);
  x := t.as_('koe', format('select public.supercup_submit(%L, %L, %L, %L)', sc1, t.c('KOE'), 'FFFFFFF', 'DDDDDDD'));
  perform t.check('S7 nur die beiden Finalisten geben ab', x like 'ERR%', x);
  x := t.as_('bmg', format('select public.supercup_submit(%L, %L, %L, %L, true)', sc1, t.c('BMG'), 'fffffff', 'ddddddd'));
  j := t.as_('bmg', format('select public.my_supercup(%L)::text', t.c('BMG')))::jsonb;
  perform t.check('S8 Abgabe mit Joker gespeichert', x = 'OK' and j -> 'mine' ->> 'attacks' = 'FFFFFFF' and (j -> 'mine' ->> 'joker')::boolean, x || ' ' || j::text);
  -- UNTA (ohne Manager) gibt als Admin ab: Mitte gegen Manndeckung prallt ab
  x := t.as_('admin', format('select public.supercup_submit(%L, %L, %L, %L)', sc1, t.c('UNTA'), 'MMMMMMM', 'RRRRRRR'));
  x := t.as_('bmg', format('select public.admin_supercup_evaluate(%L)', sc1));
  perform t.check('S9 nur der Admin wertet aus', x like 'ERR%', x);
  update public.supercups set deadline = now() - interval '1 minute' where id = sc1;
  perform public._supercup_evaluate(sc1);
  perform t.check('S10 Flügel gegen Abwehrriegel trifft 7-mal, plus Joker: 8:0',
    (select home_goals = 8 and away_goals = 0 and home_joker and winner_club_id = t.c('BMG') and decided_by = 'regulaer' from public.supercups where id = sc1));
  perform t.check('S11 Joker kostet 1 Chance aus dem Ligabudget',
    (select amount from public.budget_ledger where season_id = s and club_id = t.c('BMG') and reason = 'Elfmeter-Joker im Supercup') = -1);
  perform t.check('S12 Spielverlauf protokolliert (14 Angriffe + Joker)', (select jsonb_array_length(play_log) from public.supercups where id = sc1) = 15);
  perform t.check('S13 Titel steht beim Verein', (select jsonb_array_length(public.supercup_titles(t.c('BMG')))) = 1);

  -- Nur einer gibt ab: 2:0
  x := t.as_('admin', format('select public.supercup_submit(%L, %L, %L, %L)', sc2, t.c('ZN3'), 'LLLLLLL', 'AAAAAAA'));
  update public.supercups set deadline = now() - interval '1 minute' where id = sc2;
  perform public._supercup_evaluate(sc2);
  perform t.check('S14 nur einer hat abgegeben: 2:0',
    (select home_goals = 2 and away_goals = 0 and away_missed and decided_by = 'versaeumt' and winner_club_id = t.c('ZN3') from public.supercups where id = sc2));
  perform t.check('S15 versäumter Supercup zählt bei der Aktivität', public._missed_in_period(p2, t.c('ZN4')) >= 1);

  -- Gleichstand: Elfmeterschießen
  delete from public.supercup_submissions where supercup_id = sc1;
  update public.supercups set evaluated_at = null, deadline = now() + interval '1 hour', winner_club_id = null, decided_by = null where id = sc1;
  x := t.as_('bmg', format('select public.supercup_submit(%L, %L, %L, %L, false, %L, %L, 10)', sc1, t.c('BMG'), 'FFFFFFF', 'DDDDDDD', 'LLLLLLLLLL', 'MMMMMMMMMM'));
  x := t.as_('admin', format('select public.supercup_submit(%L, %L, %L, %L)', sc1, t.c('UNTA'), 'MMMMMMM', 'DDDDDDD'));
  update public.supercups set deadline = now() - interval '1 minute' where id = sc1;
  perform public._supercup_evaluate(sc1);
  perform t.check('S16 0:0, BMG gewinnt das Elfmeterschießen (UNTA ohne Schüsse)',
    (select home_goals = 0 and away_goals = 0 and decided_by = 'elfmeter' and winner_club_id = t.c('BMG') and pen_home > pen_away from public.supercups where id = sc1));

  -- KI gibt selbst ab
  update public.clubs set is_ai = true where short_name = 'ZN4';
  delete from public.supercup_submissions where supercup_id = sc2;
  update public.supercups set evaluated_at = null, home_missed = false, away_missed = false, winner_club_id = null, decided_by = null where id = sc2;
  perform public._supercup_evaluate(sc2);
  perform t.check('S17 KI-Verein spielt selbst, ohne Joker',
    exists (select 1 from public.supercup_submissions where supercup_id = sc2 and club_id = t.c('ZN4') and source = 'ki' and not joker)
    and (select not away_missed from public.supercups where id = sc2));
  update public.clubs set is_ai = false where short_name = 'ZN4';
  x := t.as_('koe', 'select jsonb_array_length(public.supercup_overview())::text');
  perform t.check('S18 Übersicht zeigt beide Supercups', x = '2', x);
  update public.seasons set status = 'beendet' where id = s;
end $$;
