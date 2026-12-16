-- Version 0.9.1: neue Spielberichte
create function t.xcats(p_season uuid, k int) returns text[] language sql as $$
  select array(select jsonb_array_elements_text(public._extra_report(d.id, m.id,
     case when m.home_goals > m.away_goals then m.home_club_id when m.away_goals > m.home_goals then m.away_club_id end,
     case when m.home_goals > m.away_goals then m.away_club_id when m.away_goals > m.home_goals then m.home_club_id end) -> 'cats'))
  from public.matchdays d join public.matches m on m.matchday_id = d.id where d.season_id = p_season and d.number = k limit 1 $$;
do $$
declare s uuid; r public.match_reports; d uuid; x text;
begin
  update public.seasons set status = 'beendet' where status = 'laufend';
  s := t.report_case('N-Offensiv', array[['T1','6','T2','4']]);
  r := t.rep(s, 1);
  perform t.check('N1 Offensiv-Spektakel', r.category = 'offensiv' and r.headline || r.body like '%6:4%', r.category || ': ' || r.headline || ' / ' || r.body);

  s := t.report_case('N-Anschluss', array[['T1','1','BMG','0'], ['T1','1','S04','0'], ['T1','1','BVB','0'], ['T2','1','KOE','0'], ['T2','0','T3','1']]);
  r := t.rep(s, 5);
  perform t.check('N2 Anschluss verloren', r.category = 'anschluss' and r.body ~ '6 Punkte|zur Spitze|ziehen lassen', r.category || ': ' || r.headline || ' / ' || r.body);

  s := t.report_case('N-Konkurrenz', array[['T1','1','BMG','0'], ['T2','1','S04','0'], ['T1','1','BVB','0'], ['T1','1','KOE','0']]);
  r := t.rep(s, 4);
  perform t.check('N3 Konkurrenz schaut hinterher', r.category = 'konkurrenz', r.category || ': ' || r.headline || ' / ' || r.body);
  perform t.check('N3b nicht schon vorher', (t.rep(s, 3)).category <> 'konkurrenz', (t.rep(s, 3)).category);

  s := t.report_case('N-Baum', array[['T1','1','T3','0'], ['T2','1','T3','0'], ['BMG','1','T3','0'], ['S04','1','T3','0'], ['BVB','1','T3','0'], ['KOE','1','T3','0']]);
  perform t.check('N4 Baum brennt am 3. Spieltag', (t.rep(s, 3)).category = 'baum' and (t.rep(s, 3)).body !~ '1:0 gegen', (t.rep(s, 3)).category || ': ' || (t.rep(s, 3)).body);
  perform t.check('N5 nicht an den 2 folgenden Spieltagen', (t.rep(s, 4)).category <> 'baum' and (t.rep(s, 5)).category <> 'baum', (t.rep(s, 4)).category || '/' || (t.rep(s, 5)).category);
  perform t.check('N6 nach 3 Spieltagen wieder', (t.rep(s, 6)).category = 'baum', (t.rep(s, 6)).category);
  perform t.check('N7 nicht am 1. und 2. Spieltag', (t.rep(s, 1)).category <> 'baum' and (t.rep(s, 2)).category <> 'baum');

  s := t.report_case('N-Keller', array[['T1','1','T2','0'], ['T3','1','BMG','0'], ['T2','0','BMG','0']]);
  perform t.check('N8 Kellerduell Remis erkannt', 'keller_remis' = any(t.xcats(s, 3)), array_to_string(t.xcats(s, 3), ','));
  s := t.report_case('N-Keller2', array[['T1','1','T2','0'], ['T3','1','BMG','0'], ['T2','1','BMG','0']]);
  perform t.check('N9 Kellerduell Sieg erkannt', 'keller_sieg' = any(t.xcats(s, 3)), array_to_string(t.xcats(s, 3), ','));

  s := t.report_case('N-Raus', array[['T1','1','T2','0'], ['T2','1','T3','0']]);
  perform t.check('N10 Raus aus dem Keller erkannt', 'raus_keller' = any(t.xcats(s, 2)), array_to_string(t.xcats(s, 2), ','));

  s := t.report_case('N-Aufhol', array[['T2','0','BMG','1'], ['T2','0','S04','1'], ['T1','1','BVB','0'], ['T2','2','KOE','0']]);
  perform t.check('N11 Aufholjagd', (t.rep(s, 4)).category = 'aufholjagd' and (t.rep(s, 4)).body !~ 'steht jetzt auf Platz', (t.rep(s, 4)).category || ': ' || (t.rep(s, 4)).body);
  perform t.check('N11b nicht vor dem 3. Spieltag', not ('aufholjagd' = any(t.xcats(s, 2))));

  -- Verfolger: zwei Spiele am selben Spieltag
  insert into public.seasons (name) values ('N-Verfolger') returning id into s;
  insert into public.season_clubs (season_id, club_id) select s, t.c(y) from unnest(array['T1','T2','T3','BMG','S04','BVB']) y;
  update public.seasons set status = 'laufend' where id = s;
  insert into public.matchdays (season_id, number, round, deadline) values (s, 1, 'hin', now() - interval '1 day') returning id into d;
  insert into public.matches (matchday_id, home_club_id, away_club_id, home_goals, away_goals, home_missed, away_missed) values
    (d, t.c('T1'), t.c('BMG'), 3, 0, false, false), (d, t.c('T2'), t.c('S04'), 1, 0, false, false), (d, t.c('T3'), t.c('BVB'), 0, 0, false, false);
  update public.matchdays set evaluated_at = now() where id = d;
  insert into public.matchdays (season_id, number, round, deadline) values (s, 2, 'hin', now() - interval '1 day') returning id into d;
  insert into public.matches (matchday_id, home_club_id, away_club_id, home_goals, away_goals, home_missed, away_missed) values
    (d, t.c('T1'), t.c('T3'), 1, 0, false, false), (d, t.c('T2'), t.c('BVB'), 1, 0, false, false), (d, t.c('BMG'), t.c('S04'), 0, 0, false, false);
  update public.matchdays set evaluated_at = now() + interval '1 second' where id = d;
  perform t.check('N12 Verfolger bleibt dran', exists (select 1 from public.match_reports mr join public.matches m on m.id = mr.match_id
     where mr.matchday_id = d and m.home_club_id = t.c('T2') and mr.category = 'verfolger'),
     (select string_agg(category, ',') from public.match_reports where matchday_id = d));
  perform t.check('N13 keine offenen Platzhalter', not exists (select 1 from public.match_reports where headline ~ '\{[A-Za-z^]+\}' or body ~ '\{[A-Za-z^]+\}'),
     (select headline || ' / ' || body from public.match_reports where headline ~ '\{[A-Za-z^]+\}' or body ~ '\{[A-Za-z^]+\}' limit 1));
end $$;
