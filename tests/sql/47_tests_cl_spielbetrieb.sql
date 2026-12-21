-- Version 2.0, Teil 3: Champions League – Spielbetrieb (baut auf der CL aus 46 auf)
do $$
declare p2 uuid; v_cl uuid; x text; j jsonb; v_m1 uuid; v_m2 uuid; v_tie uuid; v_opp uuid; r1 uuid; r2 uuid; k int;
begin
  select id into p2 from public.periods where name = 'CLQ-NEU';
  select id into v_cl from public.champions_leagues where period_id = p2;
  update public.periods set cl_final_at = date_trunc('day', now()) + interval '30 days 19 hours' where id = p2;

  perform public._cl_schedule(v_cl);
  perform t.check('C1 fünf Runden in richtiger Reihenfolge, Finale am CL-Finaltag',
    (select count(*) from public.cl_rounds where cl_id = v_cl) = 5
    and (select bool_and(a.deadline < b.deadline) from public.cl_rounds a join public.cl_rounds b on b.cl_id = a.cl_id and b.number = a.number + 1 where a.cl_id = v_cl)
    and (select deadline from public.cl_rounds where cl_id = v_cl and number = 5) = (select cl_final_at from public.periods where id = p2)
    and (select string_agg(name, '|' order by number) from public.cl_rounds where cl_id = v_cl)
        = 'Viertelfinale, Hinspiel|Viertelfinale, Rückspiel|Halbfinale, Hinspiel|Halbfinale, Rückspiel|Finale');

  x := t.as_('bmg', 'select public.admin_cl_draw()');
  perform t.check('C2 nur der Admin lost aus', x like 'ERR%', x);
  x := t.as_('admin', 'select public.admin_cl_draw()');
  perform t.check('C3 Viertelfinale ausgelost: 4 Paarungen, je Topf 1 gegen Topf 2',
    x = 'OK' and (select count(*) from public.cl_ties where cl_id = v_cl and stage = 'viertelfinale') = 4
    and not exists (select 1 from public.cl_ties t join public.cl_clubs a on a.cl_id = t.cl_id and a.club_id = t.club_a
                      join public.cl_clubs b on b.cl_id = t.cl_id and b.club_id = t.club_b where t.cl_id = v_cl and a.pot = b.pot), x);
  perform t.check('C4 Hin- und Rückspiel mit getauschtem Heimrecht, Status laufend',
    (select count(*) from public.cl_matches m join public.cl_rounds r on r.id = m.round_id where r.cl_id = v_cl) = 8
    and not exists (select 1 from public.cl_matches a join public.cl_matches b on b.tie_id = a.tie_id and b.id <> a.id
                     where a.round_id = (select id from public.cl_rounds where cl_id = v_cl and number = 1)
                       and not (b.home_club_id = a.away_club_id and b.away_club_id = a.home_club_id))
    and (select status from public.champions_leagues where id = v_cl) = 'laufend');
  x := t.as_('admin', 'select public.admin_cl_draw()');
  perform t.check('C5 zweite Auslosung nicht möglich', x like 'ERR%', x);

  -- Abgaben von BMG
  select id into r1 from public.cl_rounds where cl_id = v_cl and number = 1;
  select id into r2 from public.cl_rounds where cl_id = v_cl and number = 2;
  select m.id, m.tie_id, case when m.home_club_id = t.c('BMG') then m.away_club_id else m.home_club_id end into v_m1, v_tie, v_opp
    from public.cl_matches m where m.round_id = r1 and t.c('BMG') in (m.home_club_id, m.away_club_id);
  select id into v_m2 from public.cl_matches where tie_id = v_tie and round_id = r2;
  x := t.as_('bmg', format('select public.cl_submit(%L, %L, 3, %L, %L, 10)', v_m1, t.c('BMG'), 'LLLLLLLLLL', 'MMMMMMMMMM'));
  perform t.check('C6 im Hinspiel keine Elfmeter', x like 'ERR%Rückspiel%', x);
  x := t.as_('bmg', format('select public.cl_submit(%L, %L, 17)', v_m1, t.c('BMG')));
  perform t.check('C7 mehr als 16 geht nicht', x like 'ERR%16 Chancen%', x);
  x := t.as_('koe', format('select public.cl_submit(%L, %L, 1)', v_m1, t.c('BMG')));
  perform t.check('C8 fremde Vereine können nicht abgeben', x like 'ERR%', x);
  x := t.as_('bmg', format('select public.cl_submit(%L, %L, 10)', v_m1, t.c('BMG')));
  j := t.as_('bmg', format('select public.my_cl(%L)::text', t.c('BMG')))::jsonb;
  perform t.check('C9 Abgabe gespeichert, 6 Chancen übrig, nächstes Spiel Hinspiel',
    x = 'OK' and (j ->> 'budget')::int = 6 and j -> 'next' ->> 'round' = 'Viertelfinale, Hinspiel' and (j -> 'next' -> 'mine' ->> 'chances')::int = 10, j::text);
  j := t.as_('koe', 'select public.cl_overview()::text')::jsonb;
  perform t.check('C10 Übersicht verrät vor der Auswertung keine Tore',
    not exists (select 1 from jsonb_array_elements(j -> 'rounds') r, jsonb_array_elements(r -> 'matches') m where m ->> 'home_goals' is not null));

  -- Hinspiel auswerten
  update public.cl_rounds set deadline = now() - interval '1 minute' where id = r1;
  x := t.as_('admin', format('select public.admin_cl_evaluate(%L)::text', r1));
  perform t.check('C11 Hinspiele ausgewertet, BMG mit 10 Toren',
    x = '4' and (select case when home_club_id = t.c('BMG') then home_goals else away_goals end from public.cl_matches where id = v_m1) = 10, x);
  perform t.check('C12 KI-Vereine haben selbst abgegeben, ohne Elfmeter',
    not exists (select 1 from public.cl_matches m join public.clubs c on c.id in (m.home_club_id, m.away_club_id) and c.is_ai
                 where m.round_id = r1 and not exists (select 1 from public.cl_submissions s where s.match_id = m.id and s.club_id = c.id))
    and not exists (select 1 from public.cl_submissions s join public.cl_matches m on m.id = s.match_id where m.round_id = r1 and s.shots is not null));
  j := t.as_('bmg', format('select public.my_cl(%L)::text', t.c('BMG')))::jsonb;
  perform t.check('C13 Rückspiel steht an, mit Hinspiel-Ergebnis und Elfmeter-Feld',
    j -> 'next' ->> 'round' = 'Viertelfinale, Rückspiel' and (j -> 'next' -> 'first_leg' ->> 'own')::int = 10
    and (j -> 'next' ->> 'penalties')::boolean, j::text);

  -- Rückspiel: BMG setzt 0, gibt Elfmeter und Schätzzahl ab
  x := t.as_('bmg', format('select public.cl_submit(%L, %L, 0, %L, %L, 12.5)', v_m2, t.c('BMG'), 'lmrlmrlmrl', 'MMMMMMMMMM'));
  perform t.check('C14 Rückspiel mit Elfmetern und Schätzzahl', x = 'OK'
    and (select shots from public.cl_submissions where match_id = v_m2 and club_id = t.c('BMG')) = 'LMRLMRLMRL', x);
  update public.cl_rounds set deadline = now() - interval '1 minute' where id = r2;
  perform t.as_('admin', format('select public.admin_cl_evaluate(%L)::text', r2));
  perform t.check('C15 alle Viertelfinals entschieden, Verlierer ausgeschieden',
    not exists (select 1 from public.cl_ties where cl_id = v_cl and stage = 'viertelfinale' and winner_club_id is null)
    and (select count(*) from public.cl_clubs where cl_id = v_cl and out_round = 2) = 4);
  perform t.check('C16 BMG weiter (10 Tore aus dem Hinspiel reichen gegen höchstens 8)',
    (select winner_club_id from public.cl_ties where id = v_tie) = t.c('BMG')
    and (select decided_by from public.cl_ties where id = v_tie) = 'regulaer');
  perform t.check('C17 Halbfinale frei gelost: 2 Paarungen aus den Siegern, je Hin- und Rückspiel',
    (select count(*) from public.cl_ties where cl_id = v_cl and stage = 'halbfinale') = 2
    and (select count(*) from public.cl_matches m join public.cl_rounds r on r.id = m.round_id where r.cl_id = v_cl and r.number in (3, 4)) = 4
    and not exists (select 1 from public.cl_ties h where h.cl_id = v_cl and h.stage = 'halbfinale'
                     and (h.club_a not in (select winner_club_id from public.cl_ties where cl_id = v_cl and stage = 'viertelfinale')
                       or h.club_b not in (select winner_club_id from public.cl_ties where cl_id = v_cl and stage = 'viertelfinale'))));

  -- Verschieben nur in der richtigen Reihenfolge
  x := t.as_('admin', format('select public.admin_move_cl_round(%L, %L)',
         (select id from public.cl_rounds where cl_id = v_cl and number = 4), (select deadline - interval '1 hour' from public.cl_rounds where cl_id = v_cl and number = 3)));
  perform t.check('C18 Rückspiel nicht vor das Hinspiel', x like 'ERR%Reihenfolge%', x);

  -- Rest durchspielen (Menschen geben nichts ab: 0 Tore)
  for k in 3 .. 5 loop
    update public.cl_rounds set deadline = now() - interval '1 minute' where cl_id = v_cl and number = k;
    perform public._cl_evaluate_round((select id from public.cl_rounds where cl_id = v_cl and number = k));
  end loop;
  perform t.check('C19 Finale gespielt, CL beendet, Sieger eingetragen',
    (select status from public.champions_leagues where id = v_cl) = 'beendet'
    and (select winner_club_id from public.champions_leagues where id = v_cl) = (select winner_club_id from public.cl_ties where cl_id = v_cl and stage = 'finale')
    and (select count(*) from public.cl_matches m join public.cl_rounds r on r.id = m.round_id where r.cl_id = v_cl and r.number = 5) = 1);
  perform t.check('C20 vergessene Abgabe zählt als versäumt',
    exists (select 1 from public.cl_matches m join public.cl_rounds r on r.id = m.round_id
             where r.cl_id = v_cl and r.number >= 3 and ((m.home_club_id = t.c('BMG') and m.home_missed) or (m.away_club_id = t.c('BMG') and m.away_missed)))
    or (select out_round from public.cl_clubs where cl_id = v_cl and club_id = t.c('BMG')) is not null);
end $$;

-- Gleichstand: Elfmeter, Schätzfrage, Rest-Chancen (künstliche Paarung)
do $$
declare v_cl uuid; r5 uuid; v_tie uuid; m1 uuid;
begin
  select c.id into v_cl from public.champions_leagues c join public.periods p on p.id = c.period_id where p.name = 'CLQ-NEU';
  select id into r5 from public.cl_rounds where cl_id = v_cl and number = 5;
  -- Elfmeter: Heim trifft immer (Torwart springt woanders hin), Gast trifft nie (fehlende Schüsse)
  insert into public.cl_ties (cl_id, stage, club_a, club_b) values (v_cl, 'finale', t.c('S04'), t.c('UNTA')) returning id into v_tie;
  insert into public.cl_matches (tie_id, round_id, home_club_id, away_club_id, home_goals, away_goals) values (v_tie, r5, t.c('S04'), t.c('UNTA'), 2, 2) returning id into m1;
  insert into public.cl_submissions (match_id, club_id, chances, shots, dives, guess) values
    (m1, t.c('S04'), 2, 'LLLLLLLLLL', 'MMMMMMMMMM', 10), (m1, t.c('UNTA'), 2, null, 'MMMMMMMMMM', 20);
  perform public._cl_decide_tie(v_tie, m1);
  perform t.check('G1 Gleichstand: Elfmeterschießen entscheidet',
    (select decided_by from public.cl_ties where id = v_tie) = 'elfmeter' and (select winner_club_id from public.cl_ties where id = v_tie) = t.c('S04'));
  -- Elfmeter gleich (beide ohne Schüsse), Schätzzahl nur bei UNTA
  update public.cl_submissions set shots = null, guess = null where match_id = m1 and club_id = t.c('S04');
  perform public._cl_decide_tie(v_tie, m1);
  perform t.check('G2 Elfmeter gleich: die Schätzfrage entscheidet (wer keine Zahl hat, verliert)',
    (select decided_by from public.cl_ties where id = v_tie) = 'schaetzfrage' and (select winner_club_id from public.cl_ties where id = v_tie) = t.c('UNTA'));
  -- auch keine Schätzzahl: Rest-Chancen (S04 hat 2 Chancen mehr übrig)
  update public.cl_submissions set guess = null where match_id = m1;
  update public.cl_submissions set chances = 4 where match_id = m1 and club_id = t.c('UNTA');
  perform public._cl_decide_tie(v_tie, m1);
  perform t.check('G3 alles gleich: mehr Rest-Chancen gewinnen',
    (select decided_by from public.cl_ties where id = v_tie) = 'restchancen' and (select winner_club_id from public.cl_ties where id = v_tie) = t.c('S04'));
  -- Hin- und Rückspiel: Summe zählt, Auswärtstore nicht doppelt
  delete from public.cl_submissions where match_id = m1;
  update public.cl_ties set stage = 'halbfinale' where id = v_tie;
  insert into public.cl_matches (tie_id, round_id, home_club_id, away_club_id, home_goals, away_goals)
  values (v_tie, (select id from public.cl_rounds where cl_id = v_cl and number = 4), t.c('UNTA'), t.c('S04'), 1, 1);
  update public.cl_matches set home_goals = 2, away_goals = 2 where id = m1;
  perform public._cl_decide_tie(v_tie, m1);
  perform t.check('G4 2:2 und 1:1: keine Auswärtstorregel, es geht ins Elfmeterschießen bzw. weiter',
    (select decided_by from public.cl_ties where id = v_tie) <> 'regulaer');
  delete from public.cl_matches where tie_id = v_tie;
  delete from public.cl_ties where id = v_tie;
end $$;

-- Prämie: Sieger 3, Finalgegner 1, zur nächsten Spielzeit ins Ligabudget, nur einmal
do $$
declare v_cl uuid; p2 uuid; p3 uuid; s3 uuid; v_fin uuid;
begin
  select id into p2 from public.periods where name = 'CLQ-NEU';
  select id into v_cl from public.champions_leagues where period_id = p2;
  update public.cl_ties set club_a = t.c('BMG'), club_b = t.c('S04'), winner_club_id = t.c('BMG') where cl_id = v_cl and stage = 'finale';
  update public.champions_leagues set winner_club_id = t.c('BMG') where id = v_cl;
  update public.seasons set status = 'beendet' where status <> 'beendet';
  s3 := t.new_season('CLQ-DANACH', array['BMG', 'S04', 'BVB', 'KOE']);
  -- eigene, spätere Spielzeit (new_season hängt die Saison sonst an die Spielzeit in Planung)
  insert into public.periods (name, status) values ('CLQ-DANACH', 'laufend') returning id into p3;
  update public.seasons set period_id = p3 where id = s3;
  perform t.check('P0 Prämien-Spielzeit ist nicht die CL-Spielzeit', p3 <> p2);
  perform t.check('P1 zwei Prämien gebucht', public._cl_payout(p2, p3) = 2);
  perform t.check('P2 Sieger +3, Finalgegner +1 als Bonus im Ligabudget',
    (select amount from public.budget_ledger where season_id = s3 and club_id = t.c('BMG') and reason = 'Champions-League-Sieg') = 3
    and (select amount from public.budget_ledger where season_id = s3 and club_id = t.c('S04') and reason = 'Champions-League-Finale') = 1);
  perform t.check('P3 kein zweites Mal', public._cl_payout(p2, p3) = 0);
  update public.seasons set status = 'beendet' where id = s3;
end $$;
