-- Version 2.0, Teil 5: Zeitung und Push für Champions League und Supercup (nutzt die Daten aus 46–48)
do $$
declare v_cl uuid; mm record; n int; x text; j jsonb; v_log jsonb;
begin
  -- Torbeschreibung im Supercup
  v_log := '[{"seite":"heim","angriff":"F","tor":true},{"seite":"heim","angriff":"F","tor":true},{"seite":"heim","angriff":"M","tor":true},
             {"seite":"heim","angriff":"L","tor":false},{"seite":"heim","joker":true,"tor":true},{"seite":"gast","angriff":"L","tor":true}]';
  perform t.check('Z1 Torbeschreibung mit mehreren Arten und Joker',
    public._supercup_goal_text(v_log, 'heim') = 'zweimal über den Flügel, einmal durch die Mitte und per Elfmeter', public._supercup_goal_text(v_log, 'heim'));
  perform t.check('Z2 ein einzelnes Tor', public._supercup_goal_text(v_log, 'gast') = 'einmal nach einem langen Ball');
  perform t.check('Z3 keine Tore', public._supercup_goal_text('[]', 'heim') = 'gar nicht');

  -- Berichte zu den CL-Spielen aus 47 nachträglich erzeugen
  select c.id into v_cl from public.champions_leagues c join public.periods p on p.id = c.period_id where p.name = 'CLQ-NEU';
  for mm in select cm.id from public.cl_matches cm join public.cl_rounds r on r.id = cm.round_id where r.cl_id = v_cl and r.evaluated_at is not null loop
    perform public._cl_report(mm.id);
  end loop;
  select count(*) into n from public.cl_reports r join public.cl_matches m on m.id = r.match_id join public.cl_rounds cr on cr.id = m.round_id where cr.cl_id = v_cl;
  perform t.check('Z4 zu jedem ausgewerteten CL-Spiel ein Bericht',
    n = (select count(*) from public.cl_matches cm join public.cl_rounds r on r.id = cm.round_id where r.cl_id = v_cl and r.evaluated_at is not null), n::text);
  perform t.check('Z5 keine offenen Platzhalter in CL-Berichten',
    not exists (select 1 from public.cl_reports where headline ~ '\{' or body ~ '\{'),
    (select headline || ' | ' || body from public.cl_reports where headline ~ '\{' or body ~ '\{' limit 1));
  perform t.check('Z6 Hinspiele haben Hinspiel-Kategorien, Rückspiele nicht',
    not exists (select 1 from public.cl_reports r join public.cl_matches m on m.id = r.match_id join public.cl_rounds cr on cr.id = m.round_id
                 where (cr.leg = 1) <> (r.category like 'hinspiel%')));
  perform t.check('Z7 das Finale hat einen Finalbericht',
    exists (select 1 from public.cl_reports r join public.cl_matches m on m.id = r.match_id join public.cl_rounds cr on cr.id = m.round_id
             where cr.cl_id = v_cl and cr.number = 5 and r.category like 'finale%'));
  x := t.as_('koe', format('select jsonb_array_length(public.cl_reports(%L))::text', v_cl));
  perform t.check('Z8 Spieler lesen die CL-Berichte', x::int = n, x);

  -- Supercup-Berichte zu den Spielen aus 48
  perform public._supercup_report(s.id) from public.supercups s where s.evaluated_at is not null;
  perform t.check('Z9 zu jedem Supercup ein Bericht ohne Platzhalter',
    (select count(*) from public.supercup_reports) = (select count(*) from public.supercups where evaluated_at is not null)
    and not exists (select 1 from public.supercup_reports where headline ~ '\{' or body ~ '\{'),
    (select string_agg(headline || ' | ' || body, ' // ') from public.supercup_reports));
  x := t.as_('koe', 'select jsonb_array_length(public.supercup_reports())::text');
  perform t.check('Z10 Spieler lesen die Supercup-Berichte', x = '2', x);
end $$;

-- Wende im Rückspiel, Gesamtergebnis im Bericht
do $$
declare v_cl uuid; r1 uuid; r2 uuid; v_tie uuid; m1 uuid; m2 uuid;
begin
  select c.id into v_cl from public.champions_leagues c join public.periods p on p.id = c.period_id where p.name = 'CLQ-NEU';
  select id into r1 from public.cl_rounds where cl_id = v_cl and number = 3;
  select id into r2 from public.cl_rounds where cl_id = v_cl and number = 4;
  insert into public.cl_ties (cl_id, stage, club_a, club_b, winner_club_id, decided_by) values (v_cl, 'halbfinale', t.c('S04'), t.c('UNTA'), t.c('UNTA'), 'regulaer') returning id into v_tie;
  insert into public.cl_matches (tie_id, round_id, home_club_id, away_club_id, home_goals, away_goals) values (v_tie, r1, t.c('S04'), t.c('UNTA'), 3, 1) returning id into m1;
  insert into public.cl_matches (tie_id, round_id, home_club_id, away_club_id, home_goals, away_goals) values (v_tie, r2, t.c('UNTA'), t.c('S04'), 4, 0) returning id into m2;
  perform public._cl_report(m2);
  perform t.check('Z11 Rückstand aus dem Hinspiel gedreht: Wende-Bericht mit Gesamtergebnis 5:3',
    (select category from public.cl_reports where match_id = m2) = 'weiter_wende'
    and (select body from public.cl_reports where match_id = m2) like '%5:3%',
    (select category || ' | ' || headline || ' | ' || body from public.cl_reports where match_id = m2));
  delete from public.cl_reports where match_id in (m1, m2);
  delete from public.cl_matches where tie_id = v_tie;
  delete from public.cl_ties where id = v_tie;
end $$;

-- Push: Ergebnis und Erinnerungen
do $$
declare p uuid; v_cl uuid; sc uuid; v_sys uuid; n int; v_z boolean;
begin
  insert into public.push_subscriptions (user_id, endpoint, p256dh, auth)
  values (t.u('bmg'), 'https://push.example/zeitung49', repeat('a', 60), repeat('b', 20)) on conflict do nothing;
  -- offene CL-Wahl
  insert into public.periods (name, status) values ('CL-ERINNERUNG', 'beendet') returning id into p;
  insert into public.champions_leagues (period_id, status) values (p, 'qualifikation') returning id into v_cl;
  insert into public.cl_choices (cl_id, user_id) values (v_cl, t.u('bmg'));
  -- Viertelfinale in 5 Tagen: Entscheidung erst in 2 Tagen, also heute keine Erinnerung
  insert into public.cl_rounds (cl_id, number, name, stage, leg, deadline) values (v_cl, 1, 'Viertelfinale, Hinspiel', 'viertelfinale', 1, now() + interval '5 days');
  perform public._push_reminder(true);
  perform t.check('Z12 keine Erinnerung vor dem Entscheidungstag',
    not exists (select 1 from public.push_queue where user_id = t.u('bmg') and ref = 'clwahl:' || v_cl));
  -- Entscheidung heute (Viertelfinale in 3 Tagen)
  update public.cl_rounds set deadline = ((date_trunc('day', now() at time zone 'Europe/Berlin') + interval '3 days 20 hours') at time zone 'Europe/Berlin') where cl_id = v_cl;
  perform public._push_reminder(true);
  perform t.check('Z13 Erinnerung am Tag der Entscheidung, nur einmal',
    (select count(*) from public.push_queue where user_id = t.u('bmg') and kind = 'erinnerung' and ref = 'clwahl:' || v_cl) = 1);
  perform public._push_reminder(true);
  perform t.check('Z13a auch bei zweitem Lauf nur eine',
    (select count(*) from public.push_queue where user_id = t.u('bmg') and ref = 'clwahl:' || v_cl) = 1);
  update public.champions_leagues set status = 'beendet' where id = v_cl;
  delete from public.cl_choices where cl_id = v_cl;

  -- Supercup heute ohne Abgabe: Erinnerung; nach der Auswertung: Ergebnis-Push und Bericht
  select system_id into v_sys from public.leagues where id = public._default_league();
  insert into public.supercups (period_id, system_id, home_club_id, away_club_id, away_source, deadline)
  values (p, v_sys, t.c('BMG'), t.c('S04'), 'vizemeister',
          ((date_trunc('day', now() at time zone 'Europe/Berlin') + interval '23 hours 59 minutes') at time zone 'Europe/Berlin')) returning id into sc;
  perform public._push_reminder(true);
  perform t.check('Z14 Erinnerung an die Supercup-Abgabe',
    exists (select 1 from public.push_queue where user_id = t.u('bmg') and kind = 'erinnerung' and ref = 'sc:' || sc || ':' || t.c('BMG')));
  perform t.as_('bmg', format('select public.supercup_submit(%L, %L, %L, %L)', sc, t.c('BMG'), 'FFFFFFF', 'DDDDDDD'));
  select zeitung into v_z from public.push_prefs where user_id = t.u('bmg');
  update public.push_prefs set zeitung = true where user_id = t.u('bmg');
  update public.supercups set deadline = now() - interval '1 minute' where id = sc;
  perform public._supercup_evaluate(sc);
  perform t.check('Z15 Auswertung schreibt den Bericht (S04 hat nicht abgegeben: 2:0)',
    (select category from public.supercup_reports where supercup_id = sc) = 'versaeumt'
    and (select body from public.supercup_reports where supercup_id = sc) like '%2:0%');
  perform t.check('Z16 Ergebnis-Push an den Manager',
    exists (select 1 from public.push_queue where user_id = t.u('bmg') and kind = 'zeitung' and ref = 'sc:' || sc and body like '%2:0%'));
  update public.push_prefs set zeitung = v_z where user_id = t.u('bmg') and v_z is not null;
  delete from public.push_subscriptions where endpoint = 'https://push.example/zeitung49';
end $$;
