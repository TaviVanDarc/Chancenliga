-- Version 0.9
insert into auth.users (email) values ('neu9@x.de'), ('neu10@x.de');
do $$
declare s uuid; s2 uuid; x text; n int; p bigint; p2 bigint; o bigint[]; f jsonb; v_total int; v_sum int; r record;
begin
  -- Anmeldephase
  update public.seasons set status = 'laufend' where name = 'G-Gewicht';
  x := t.as_('bmg', format('select public.register_club(%L, true)', t.c('BMG')));
  perform t.check('A1 während laufender Saison keine Anmeldung', x like 'ERR%Saisonende%', x);
  update public.seasons set status = 'beendet' where status = 'laufend';
  update public.clubs set registered = false;
  x := t.as_('bmg', format('select public.register_club(%L, true)', t.c('BMG')));
  perform t.check('A2 Manager meldet an', x = 'OK' and (select registered from public.clubs where short_name = 'BMG'), x);
  x := t.as_('s04', format('select public.register_club(%L, true)', t.c('BVB')));
  perform t.check('A3 fremder Verein abgelehnt', x like 'ERR%', x);
  x := t.as_('s04', format('select public.register_club(%L, true)', t.c('S04')));
  x := t.as_('neu9', format('select public.create_my_club(%L, %L, %L)::text', 'Neuer Klub', 'NEU9', '{#112233}'));
  perform t.check('A4 neu gegründet = angemeldet', (select registered from public.clubs where short_name = 'NEU9'), x);
  x := t.as_('admin', format('select public.admin_create_season(%L)::text', 'Anmeldetest'));
  s := x::uuid;
  perform t.check('A5 angemeldete Vereine vorausgewählt',
    (select array_agg(c.short_name order by c.short_name) from public.season_clubs sc join public.clubs c on c.id = sc.club_id where sc.season_id = s) = array['BMG','NEU9','S04']::text[]);
  x := t.as_('bvb', format('select public.register_club(%L, true)', t.c('BVB')));
  perform t.check('A6 Anmeldung während Planung landet in der Saison', exists (select 1 from public.season_clubs where season_id = s and club_id = t.c('BVB')), x);
  x := t.as_('bvb', format('select public.register_club(%L, false)', t.c('BVB')));
  perform t.check('A7 Abmeldung nimmt Verein heraus', not exists (select 1 from public.season_clubs where season_id = s and club_id = t.c('BVB'))
    and not (select registered from public.clubs where short_name = 'BVB'), x);

  -- KI-Verein
  x := t.as_('admin', format('select public.admin_create_club(%L, %L, %L)::text', 'KI Kickers', 'KIK', '{#2b2d42,#8d99ae}'));
  x := t.as_('admin', format('select public.admin_set_club_ai(%L, true)', t.c('KIK')));
  perform t.check('K1 KI-Verein angelegt', x = 'OK' and (select is_ai from public.clubs where short_name = 'KIK'), x);
  x := t.as_('admin', format('select public.admin_assign_manager(%L, %L)', t.c('KIK'), t.u('neu10')));
  perform t.check('K2 KI-Verein bekommt keinen Manager', x like 'ERR%KI%', x);
  x := t.as_('admin', format('select public.register_club(%L, true)', t.c('KIK')));
  perform t.check('K3 KI meldet sich nicht selbst an', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', s, t.c('KIK')));
  perform t.check('K4 Admin nimmt KI auf', x = 'OK', x);
  x := t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L, %L)::text', s, current_date + 1, '{1,2,3,4,5,6,7}', '20:00'));
  update public.seasons set max_per_week = 7 where id = s;
  x := t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L, %L)::text', s, current_date + 1, '{1,2,3,4,5,6,7}', '20:00'));
  perform t.check('K5 Spielplan', x = '6', x);
  x := t.as_('admin', format('select public.admin_start_season(%L)', s));
  perform t.check('K6 Start, Budget 15', x = 'OK' and t.total(s, 'KIK') = 15, x);
  x := t.as_('bmg', format('select public.register_club(%L, true)', t.c('BMG')));
  perform t.check('K6b nach dem Start keine Anmeldung', x like 'ERR%', x);
  for n in 1 .. 6 loop
    perform t.fill_zero(s, n, 'KIK');
    x := t.eval(s, n);
  end loop;
  select count(*), coalesce(sum(chances), 0) into n, v_sum from public.submissions su join public.matches m on m.id = su.match_id
    join public.matchdays d on d.id = m.matchday_id where d.season_id = s and su.club_id = t.c('KIK') and su.source = 'ki';
  perform t.check('K7 KI hat jedes Spiel selbst gesetzt', n = 6, n::text);
  perform t.check('K8 KI setzt das ganze Budget, nie mehr', v_sum = 15 and t.total(s, 'KIK') = 0, v_sum::text);
  perform t.check('K9 KI nie säumig', (select miss_streak from public.season_clubs where season_id = s and club_id = t.c('KIK')) = 0
    and not exists (select 1 from public.matches m join public.matchdays d on d.id = m.matchday_id where d.season_id = s
                     and ((m.home_club_id = t.c('KIK') and m.home_missed) or (m.away_club_id = t.c('KIK') and m.away_missed))));
  perform t.check('K10 ein Ablauf pro Saison', (select count(*) from public.ai_plans where season_id = s) = 1);
  x := t.as_('bmg', 'select count(*)::text from public.ai_plans');
  perform t.check('K11 Ablauf geheim', x like 'ERR%', x);
  perform t.check('K12 kein Interimstrainer beim KI-Verein', not exists (select 1 from public.match_reports mr join public.matchdays d on d.id = mr.matchday_id
    where d.season_id = s and mr.category in ('interimstrainer', 'verschlafen')));
  x := t.as_('admin', format('select public.admin_finish_season(%L)', s));
  perform t.check('K13 Saisonende öffnet Anmeldung neu', x = 'OK' and not exists (select 1 from public.clubs where registered), x);

  -- Doppelte Runde
  update public.clubs set registered = false;
  x := t.as_('admin', format('select public.admin_create_season(%L)::text', 'Doppelt')); s2 := x::uuid;
  update public.seasons set max_per_week = 7 where id = s2;
  for x in select unnest(array['BMG','S04','BVB','KOE','T1']) loop
    perform t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', s2, t.c(x)));
  end loop;
  x := t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L, %L, true)::text', s2, current_date + 1, '{1,2,3,4,5,6,7}', '20:00'));
  perform t.check('D1 5 Vereine doppelt: 20 Spieltage', x = '20', x);
  perform t.check('D2 jedes Paar viermal, je zweimal Heimrecht', not exists (
    select 1 from (select least(home_club_id::text, away_club_id::text) a, greatest(home_club_id::text, away_club_id::text) b,
                          count(*) c, count(*) filter (where home_club_id::text < away_club_id::text) h
                     from public.matches m join public.matchdays d on d.id = m.matchday_id where d.season_id = s2 group by 1, 2) q
     where c <> 4 or h <> 2)
    and (select count(*) from (select 1 from public.matches m join public.matchdays d on d.id = m.matchday_id where d.season_id = s2
                                group by least(home_club_id::text, away_club_id::text), greatest(home_club_id::text, away_club_id::text)) z) = 10);
  perform t.check('D3 Saison als doppelt markiert', (select double_round from public.seasons where id = s2));
  x := t.as_('admin', format('select public.admin_start_season(%L)', s2));
  perform t.check('D4 Startbudget 4 Gegner × 10', x = 'OK' and t.total(s2, 'BMG') = 40
    and exists (select 1 from public.budget_ledger where season_id = s2 and reason like '%× 10 Chancen'), x);
  x := t.as_('admin', format('select public.admin_create_season(%L)::text', 'Zu viele')); s := x::uuid;
  for r in select id from public.clubs where short_name <> 'KIK' limit 9 loop
    perform t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', s, r.id));
  end loop;
  update public.seasons set max_per_week = 7 where id = s;
  x := t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L, %L, true)::text', s, current_date + 1, '{1,2,3,4,5,6,7}', '20:00'));
  perform t.check('D5 doppelt über 8 Vereine abgelehnt', x like 'ERR%8 Vereine%', x);
  x := t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L, %L)::text', s, current_date + 1, '{1,2,3,4,5,6,7}', '20:00'));
  perform t.check('D6 einfach mit 9 Vereinen', x = '18', x);

  -- Umfragen
  x := t.as_('bmg', format('select public.admin_save_poll(%L, %L, false, %L, null, %L, null, %L)::text', 'F', '{a,b}', 'dauerhaft', 'dauerhaft', s2));
  perform t.check('U1 Manager darf keine Umfrage stellen', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_save_poll(%L, %L, false, %L, null, %L, null, %L)::text', 'Nur eine', '{a}', 'dauerhaft', 'dauerhaft', s2));
  perform t.check('U2 mindestens 2 Antworten', x like 'ERR%2 bis 10%', x);
  x := t.as_('admin', format('select public.admin_save_poll(%L, %L, false, %L, %s, %L, null, %L)::text', 'Ja oder nein?', '{Ja,Nein}', 'spieltag', 1, 'saisonende', s2));
  perform t.check('U3 Umfrage erstellt', x ~ '^\d+$', x); p := x::bigint;
  select array_agg(id order by pos) into o from public.poll_options where poll_id = p;
  x := t.as_('bmg', format('select public.vote_poll(%s, %L)', p, array[o[1], o[2]]));
  perform t.check('U4 nur eine Antwort erlaubt', x like 'ERR%nur eine%', x);
  x := t.as_('bmg', format('select public.vote_poll(%s, %L)', p, array[o[1]]));
  perform t.check('U5 abgestimmt', x = 'OK', x);
  x := t.as_('bmg', format('select public.vote_poll(%s, %L)', p, array[o[2]]));
  perform t.check('U6 Stimme nicht änderbar', x like 'ERR%schon abgestimmt%', x);
  x := t.as_('s04', format('select public.vote_poll(%s, %L)', p, array[o[2]]));
  x := t.as_('bvb', format('select public.vote_poll(%s, %L)', p, array[o[2]]));
  x := t.as_('s04', 'select public.polls_feed()::text'); f := x::jsonb;
  perform t.check('U7 Ergebnis für alle sichtbar', (select (e->>'voters')::int = 3 and (e->'options'->1->>'votes')::int = 2 and not (e->>'has_voted')::boolean is false
    from jsonb_array_elements(f) e where (e->>'id')::bigint = p));
  x := t.as_('koe', 'select count(*)::text from public.poll_votes');
  perform t.check('U8 Stimmen anonym', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_save_poll(%L, %L, true, %L, null, %L, null, %L)::text', 'Mehrfach?', '{x,y,z}', 'dauerhaft', 'dauerhaft', s2));
  p2 := x::bigint; select array_agg(id order by pos) into o from public.poll_options where poll_id = p2;
  x := t.as_('bmg', format('select public.vote_poll(%s, %L)', p2, array[o[1], o[3]]));
  perform t.check('U9 Mehrfachauswahl', x = 'OK' and (select count(*) from public.poll_votes where poll_id = p2) = 2, x);
  x := t.as_('bmg', format('select public.vote_poll(%s, %L)', p2, array[(select min(id) from public.poll_options where poll_id = p)]));
  perform t.check('U10 fremde Antwort abgelehnt', x like 'ERR%', x);
  perform t.fill_zero(s2, 1, 'XXX');
  x := t.eval(s2, 1);
  x := t.as_('koe', format('select public.vote_poll(%s, %L)', p, array[(select min(id) from public.poll_options where poll_id = p)]));
  perform t.check('U11 nach Ablauf keine Abstimmung, aber sichtbar', x like 'ERR%beendet%'
    and (t.as_('koe', 'select public.polls_feed()::text'))::jsonb @> jsonb_build_array(jsonb_build_object('id', p, 'voting_open', false, 'visible', true)), x);
  x := t.as_('admin', format('select public.admin_delete_poll(%s)', p2));
  perform t.check('U12 Umfrage gelöscht', x = 'OK' and not exists (select 1 from public.polls where id = p2), x);

  -- Automatische Auswertung
  x := t.as_('admin', 'select public._cron_evaluate(true)::text');
  perform t.check('C1 nicht von außen aufrufbar', x like 'ERR%', x);
  perform t.fill_zero(s2, 2, 'XXX');
  perform t.fill_zero(s2, 3, 'XXX');
  update public.matchdays set deadline = now() - interval '2 hours' where id in (t.md(s2, 2), t.md(s2, 3));
  perform t.check('C2 außerhalb von 20 Uhr nichts', extract(hour from now() at time zone 'Europe/Berlin') = 20 or public._cron_evaluate() = 0);
  n := public._cron_evaluate(true);
  perform t.check('C3 fällige Spieltage ausgewertet', n = 2 and (select count(*) from public.matchdays where id in (t.md(s2, 2), t.md(s2, 3)) and evaluated_at is not null) = 2, n::text);
  perform t.check('C4 nicht fällige bleiben offen', (select evaluated_at from public.matchdays where id = t.md(s2, 4)) is null);
  perform t.check('C5 Cron-Freigabe danach wieder aus', coalesce(current_setting('app.cron', true), '') <> 'on');
  x := t.as_('bmg', format('select public.admin_evaluate_matchday(%L)', t.md(s2, 4)));
  perform t.check('C6 Manager darf weiterhin nicht auswerten', x like 'ERR%', x);
end $$;
