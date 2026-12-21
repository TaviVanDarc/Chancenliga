-- Version 2.0, Teil 2: Champions League – Qualifikation, Wahl bei zwei Vereinen, Lostöpfe
create or replace function t.spiele_durch(p_season uuid, p_set text[]) returns void language plpgsql as $$
declare k int; n int := (select max(number) from public.matchdays where season_id = p_season);
begin
  -- Chancen nur in der Hinrunde, damit das Budget sicher reicht; danach 0:0
  for k in 1 .. n loop
    perform t.play(p_season, k, case when k <= (n + 1) / 2 then p_set else '{}'::text[] end);
  end loop;
  perform t.as_('admin', format('select public.admin_finish_season(%L)', p_season));
end $$;

do $$
declare v_la uuid; v_sb uuid; v_lb uuid; sA uuid; sB uuid; p1 uuid; p2 uuid; v_cup uuid; v_r uuid; v_cl uuid; x text; q text;
begin
  update public.seasons set status = 'beendet' where status <> 'beendet';
  update public.periods set status = 'beendet' where status <> 'beendet';
  v_la := public._default_league();
  v_sb := t.as_('admin', 'select public.admin_create_system(''CL-System B'')::text')::uuid;
  select id into v_lb from public.leagues where system_id = v_sb and level = 1;
  update public.clubs set system_id = v_sb where short_name in ('ZN3', 'ZN4', 'ZN5', 'ZN6');

  sA := t.new_season_in('CLQ-A', array['BMG', 'S04', 'BVB', 'KOE', 'UNTA', 'UNTB', 'UNTC', 'UNTD', 'ZN1', 'ZN2'], v_la);
  sB := t.new_season_in('CLQ-B', array['ZN3', 'ZN4', 'ZN5', 'ZN6'], v_lb);
  p1 := (select period_id from public.seasons where id = sA);
  update public.seasons set period_id = p1 where id = sB;
  perform t.spiele_durch(sA, array['BMG=4', 'S04=3', 'BVB=2', 'KOE=1']);
  perform t.spiele_durch(sB, array['ZN3=4', 'ZN4=3', 'ZN5=2']);
  update public.periods set status = 'beendet' where id = p1;
  perform t.check('Q0 Vorsaison: Tabellen wie geplant',
    (select string_agg(c.short_name, ',' order by z.rank) from public.league_table(sA) z join public.clubs c on c.id = z.club_id where z.rank <= 4) = 'BMG,S04,BVB,KOE'
    and (select string_agg(c.short_name, ',' order by z.rank) from public.league_table(sB) z join public.clubs c on c.id = z.club_id where z.rank <= 3) = 'ZN3,ZN4,ZN5');

  -- Pokal von System A: Finale UNTA gegen BMG, Sieger UNTA
  insert into public.cups (system_id, period_id, name, rounds, status, winner_club_id)
  values ((select system_id from public.leagues where id = v_la), p1, 'Pokal Test', 1, 'beendet', t.c('UNTA')) returning id into v_cup;
  insert into public.cup_rounds (cup_id, number, name, deadline) values (v_cup, 1, 'Finale', now()) returning id into v_r;
  insert into public.cup_matches (round_id, home_club_id, away_club_id, home_goals, away_goals, decided_by, winner_club_id)
  values (v_r, t.c('BMG'), t.c('UNTA'), 1, 2, 'regulaer', t.c('UNTA'));

  -- neue Spielzeit
  insert into public.periods (name, status) values ('CLQ-NEU', 'planung') returning id into p2;
  update public.periods set created_at = now() - interval '2 days' where id not in (p1, p2);
  update public.periods set created_at = now() - interval '1 minute' where id = p1;
  update public.periods set created_at = now() where id = p2;

  -- Qualifikation je System
  q := (select string_agg(c.short_name || ':' || z.source, ',' order by z.rank) from public._cl_qualify_system(p1, (select system_id from public.leagues where id = v_la)) z join public.clubs c on c.id = z.club_id);
  perform t.check('Q1 10 Vereine: 3 Plätze – Meister, Pokalsieger, Vizemeister', q = 'BMG:meister,S04:vizemeister,UNTA:pokalsieger', q);
  q := (select string_agg(c.short_name || ':' || z.source, ',' order by z.rank) from public._cl_qualify_system(p1, v_sb) z join public.clubs c on c.id = z.club_id);
  perform t.check('Q2 4 Vereine, kein Pokal: Meister und Vizemeister', q = 'ZN3:meister,ZN4:vizemeister', q);

  -- Meister ist auch Pokalsieger → Pokalfinalist
  update public.cups set winner_club_id = t.c('BMG') where id = v_cup;
  update public.cup_matches set winner_club_id = t.c('BMG') where round_id = v_r;
  q := (select string_agg(c.short_name || ':' || z.source, ',' order by z.rank) from public._cl_qualify_system(p1, (select system_id from public.leagues where id = v_la)) z join public.clubs c on c.id = z.club_id);
  perform t.check('Q3 Meister = Pokalsieger: Pokalfinalist rückt nach', q = 'BMG:meister,S04:vizemeister,UNTA:pokalfinalist', q);

  -- Finale Erster gegen Zweiter → der Dritte rückt nach
  update public.cup_matches set away_club_id = t.c('S04') where round_id = v_r;
  q := (select string_agg(c.short_name || ':' || z.source, ',' order by z.rank) from public._cl_qualify_system(p1, (select system_id from public.leagues where id = v_la)) z join public.clubs c on c.id = z.club_id);
  perform t.check('Q4 Finale Erster gegen Zweiter: der Dritte steigt ein', q = 'BMG:meister,S04:pokalfinalist,BVB:tabelle', q);
  update public.cups set winner_club_id = t.c('S04') where id = v_cup;
  update public.cup_matches set winner_club_id = t.c('S04') where round_id = v_r;
  q := (select string_agg(c.short_name || ':' || z.source, ',' order by z.rank) from public._cl_qualify_system(p1, (select system_id from public.leagues where id = v_la)) z join public.clubs c on c.id = z.club_id);
  perform t.check('Q5 Zweiter gewinnt das Finale gegen den Ersten: wieder der Dritte', q = 'BMG:meister,S04:pokalsieger,BVB:tabelle', q);

  -- zurück: Sieger UNTA (Finale UNTA gegen BMG)
  update public.cup_matches set away_club_id = t.c('UNTA'), winner_club_id = t.c('UNTA') where round_id = v_r;
  update public.cups set winner_club_id = t.c('UNTA') where id = v_cup;

  -- Gesamte CL anlegen
  v_cl := public._cl_create(p2);
  perform t.check('Q6 CL angelegt, 8 Vereine, Budget 16',
    v_cl is not null and (select count(*) from public.cl_clubs where cl_id = v_cl and not withdrawn) = 8
    and not exists (select 1 from public.cl_clubs where cl_id = v_cl and budget <> 16));
  q := (select string_agg(pot || ':' || n || '+' || g, ' ' order by pot) from (
          select pot, count(*) filter (where source <> 'gast') n, count(*) filter (where source = 'gast') g
            from public.cl_clubs where cl_id = v_cl group by pot) z);
  perform t.check('Q7 Topf 1: 3 + 1 Gast, Topf 2: 2 + 2 Gäste', q = '1:3+1 2:2+2', q);
  perform t.check('Q8 Gäste sind internationale Pool-Vereine',
    not exists (select 1 from public.cl_clubs x join public.clubs c on c.id = x.club_id where x.cl_id = v_cl and x.source = 'gast' and not c.international));
  perform t.check('Q9 zweiter Aufruf legt nichts doppelt an', public._cl_create(p2) = v_cl
    and (select count(*) from public.champions_leagues where period_id = p2) = 1);
  perform t.check('Q10 ohne Vorsaison keine CL', public._cl_create((select id from public.periods order by created_at limit 1)) is null);
  x := t.as_('bmg', 'select public.admin_cl_overview()::text');
  perform t.check('Q11 Übersicht nur für den Admin', x like 'ERR%', x);
  x := t.as_('admin', 'select jsonb_array_length(public.admin_cl_overview() -> ''clubs'')::text');
  perform t.check('Q12 Admin sieht alle 8', x = '8', x);
end $$;

-- Ein Spieler mit zwei qualifizierten Vereinen wählt
do $$
declare v_cl uuid; p2 uuid; x text; q text; v_sb uuid; v_m_s04 uuid; v_m_koe uuid;
begin
  select id into p2 from public.periods where name = 'CLQ-NEU';
  select id into v_sb from public.league_systems where name = 'CL-System B';
  -- CL neu aufsetzen: BMG (System A) und ZN3 (System B) gehören jetzt beide bmg
  delete from public.cl_choices where cl_id in (select id from public.champions_leagues where period_id = p2);
  delete from public.cl_clubs where cl_id in (select id from public.champions_leagues where period_id = p2);
  delete from public.champions_leagues where period_id = p2;
  update public.clubs set manager_id = t.u('bmg') where short_name = 'ZN3';
  v_cl := public._cl_create(p2);
  perform t.check('W1 Wahl für den Spieler mit zwei Vereinen angelegt',
    exists (select 1 from public.cl_choices where cl_id = v_cl and user_id = t.u('bmg') and status = 'offen'));
  x := t.as_('bmg', 'select jsonb_array_length(public.my_cl_choice() -> ''clubs'')::text');
  perform t.check('W2 Spieler sieht seine zwei Vereine', x = '2', x);
  x := t.as_('koe', format('select public.cl_choose(%L)', t.c('BMG')));
  perform t.check('W3 andere Spieler können nicht für ihn wählen', x like 'ERR%', x);
  x := t.as_('bmg', format('select public.cl_choose(%L)', t.c('KOE')));
  perform t.check('W4 nur eigene qualifizierte Vereine wählbar', x like 'ERR%', x);
  x := t.as_('bmg', format('select public.cl_choose(%L)', t.c('BMG')));
  perform t.check('W5 Wahl gespeichert', x = 'OK' and (select status from public.cl_choices where cl_id = v_cl and user_id = t.u('bmg')) = 'entschieden', x);
  perform t.check('W6 ZN3 gibt ab, ZN5 (Dritter) rückt in Topf 2 nach',
    (select withdrawn from public.cl_clubs where cl_id = v_cl and club_id = t.c('ZN3'))
    and exists (select 1 from public.cl_clubs where cl_id = v_cl and club_id = t.c('ZN5') and pot = 2 and source = 'nachruecker' and not withdrawn));
  q := (select string_agg(pot || ':' || n, ' ' order by pot) from (select pot, count(*) n from public.cl_clubs where cl_id = v_cl and not withdrawn group by pot) z);
  perform t.check('W7 weiterhin je Topf 4', q = '1:4 2:4', q);
  x := t.as_('bmg', format('select public.cl_choose(%L)', t.c('BMG')));
  perform t.check('W8 zweite Wahl nicht möglich', x like 'ERR%', x);
  perform t.check('W9 keine offene Wahl mehr', t.as_('bmg', 'select coalesce(public.my_cl_choice()::text, ''leer'')') = 'leer');

  -- Admin entscheidet für einen Spieler
  update public.clubs set manager_id = t.u('koe') where short_name = 'ZN4';
  perform public._cl_detect_choices(v_cl);
  x := t.as_('bmg', format('select public.admin_cl_choose(%L, %L)', t.u('koe'), t.c('ZN4')));
  perform t.check('W10 nur der Admin entscheidet für andere', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_cl_choose(%L, %L)', t.u('koe'), t.c('ZN4')));
  perform t.check('W11 Admin entscheidet: KOE war nicht qualifiziert, also keine Wahl nötig', x like 'ERR%Keine offene Wahl%', x);
  -- Keine Wahl bis zur Auslosung: höherer Tabellenplatz spielt, bei Gleichstand das erste System
  select manager_id into v_m_s04 from public.clubs where short_name = 'S04';
  select manager_id into v_m_koe from public.clubs where short_name = 'KOE';
  update public.clubs set manager_id = null where short_name = 'KOE';
  update public.clubs set manager_id = t.u('koe') where short_name = 'S04';
  perform public._cl_detect_choices(v_cl);
  perform t.check('W12 neue Wahl für koe (S04 Platz 2, ZN4 Platz 2)', exists (select 1 from public.cl_choices where cl_id = v_cl and user_id = t.u('koe') and status = 'offen'));
  perform t.check('W13 Automatik entscheidet eine Wahl', public._cl_auto_choose(v_cl) = 1);
  perform t.check('W14 gleicher Platz: der Verein aus dem ersten Ligasystem spielt',
    (select kept_club from public.cl_choices where cl_id = v_cl and user_id = t.u('koe')) = t.c('S04')
    and (select decided_by from public.cl_choices where cl_id = v_cl and user_id = t.u('koe')) is null
    and (select withdrawn from public.cl_clubs where cl_id = v_cl and club_id = t.c('ZN4')));
  -- höherer Platz gewinnt: bmg hat BMG (Platz 1) – ZN5 (Platz 3) bekommt bmg dazu
  update public.clubs set manager_id = null where short_name = 'ZN3';
  update public.clubs set manager_id = t.u('bmg') where short_name = 'ZN5';
  update public.cl_choices set status = 'offen', kept_club = null where cl_id = v_cl and user_id = t.u('bmg');
  perform public._cl_auto_choose(v_cl);
  perform t.check('W15 höherer Tabellenplatz spielt (BMG Platz 1 vor ZN5 Platz 3)',
    (select kept_club from public.cl_choices where cl_id = v_cl and user_id = t.u('bmg')) = t.c('BMG')
    and (select withdrawn from public.cl_clubs where cl_id = v_cl and club_id = t.c('ZN5')));
  perform t.check('W16 danach weiterhin je Topf 4',
    (select string_agg(pot || ':' || n, ' ' order by pot) from (select pot, count(*) n from public.cl_clubs where cl_id = v_cl and not withdrawn group by pot) z) = '1:4 2:4');
  update public.clubs set manager_id = null where short_name in ('ZN3', 'ZN4', 'ZN5');
  update public.clubs set manager_id = v_m_s04 where short_name = 'S04';
  update public.clubs set manager_id = v_m_koe where short_name = 'KOE';
end $$;
