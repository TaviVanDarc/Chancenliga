-- Version 1.5, Teil 1: Ligasysteme, Ligen, Meister nur oberste Liga
create function t.new_season_in(p_name text, p_clubs text[], p_league uuid) returns uuid language plpgsql as $$
declare v uuid; c text; r text;
begin
  v := t.as_('admin', format('select public.admin_create_season(%L)::text', p_name))::uuid;
  update public.seasons set league_id = p_league where id = v;
  foreach c in array p_clubs loop
    r := t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', v, t.c(c)));
    if r like 'ERR%' then raise exception '%', r; end if;
  end loop;
  r := t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L, %L)::text', v, current_date + 1, '{2,5}', '20:00'));
  if r like 'ERR%' then raise exception '%', r; end if;
  r := t.as_('admin', format('select public.admin_start_season(%L)', v));
  if r like 'ERR%' then raise exception '%', r; end if;
  update public.matchdays set deadline = now() + number * interval '1 day' where season_id = v;
  return v;
end $$;
do $$
declare x text; v_sys uuid; v_l1 uuid; v_l2 uuid; s1 uuid; s2 uuid; s3 uuid; k int; v_ok boolean;
begin
  select id into v_sys from public.league_systems where name = 'Chancenliga';
  select id into v_l1 from public.leagues where system_id = v_sys and level = 1;
  perform t.check('L1 System und Liga „Chancenliga“ angelegt', v_sys is not null and v_l1 is not null);
  perform t.check('L2 alle Saisons gehören zu einer Liga', not exists (select 1 from public.seasons where league_id is null));
  perform t.check('L3 neue Saison ohne Angabe landet in der obersten Liga',
    (select league_id from public.seasons order by created_at desc limit 1) = v_l1);
  x := t.as_('bmg', 'select count(*)::text from public.leagues');
  perform t.check('L4 Ligen für Spieler lesbar', x <> '0' and x not like 'ERR%', x);
  x := t.as_('bmg', 'select count(*)::text from public.league_admins');
  perform t.check('L5 Liga-Admins nicht direkt lesbar', x like 'ERR%', x);

  -- zweite Liga im selben System
  insert into public.leagues (system_id, name, level) values (v_sys, '2. Chancenliga', 2) returning id into v_l2;
  update public.seasons set status = 'beendet' where status = 'laufend';
  foreach x in array array['UNTA', 'UNTB', 'UNTC', 'UNTD'] loop
    perform t.as_('admin', format('select public.admin_create_club(%L, %L, %L)::text', 'Unten ' || x, x, '{#336699}'));
  end loop;
  s1 := t.new_season('LIGA-OBEN', array['BMG', 'S04', 'BVB', 'KOE']);
  s2 := t.new_season_in('LIGA-UNTEN', array['UNTA', 'UNTB', 'UNTC', 'UNTD'], v_l2);
  for k in 1 .. 6 loop perform t.play(s1, k, array['BMG=3']); end loop;
  perform t.check('L6 zwei Ligen laufen gleichzeitig',
    (select count(*) from public.seasons where status = 'laufend') = 2);
  begin
    insert into public.seasons (name, league_id, status) values ('DOPPELT', v_l1, 'laufend');
    v_ok := false;
  exception when unique_violation then v_ok := true;
  end;
  perform t.check('L7 je Liga höchstens eine laufende Saison', v_ok);

  update public.clubs set registered = true where short_name = 'BVB';
  x := t.as_('admin', format('select public.admin_finish_season(%L)', s1));
  perform t.check('L8 Saison der 1. Liga beendet', x = 'OK', x);
  perform t.check('L9 Anmeldephase erst, wenn keine Liga mehr läuft',
    (select registered from public.clubs where short_name = 'BVB'));
  for k in 1 .. 6 loop perform t.play(s2, k, array['UNTA=2']); end loop;
  x := t.as_('admin', format('select public.admin_finish_season(%L)', s2));
  perform t.check('L10 nach dem Ende der letzten Liga: Anmeldephase', x = 'OK' and not exists (select 1 from public.clubs where registered), x);

  perform t.check('L11 Meisterliste: nur der Erste der obersten Liga',
    exists (select 1 from public.champions() where season_id = s1 and club_id = t.c('BMG'))
    and not exists (select 1 from public.champions() where season_id = s2));
  perform t.check('L12 Erste unterer Ligen stehen in league_winners (ohne Stern)',
    exists (select 1 from public.league_winners() where season_id = s2 and club_id = t.c('UNTA') and level = 2));
  perform t.check('L13 Ewige Tabelle zählt nur die oberste Liga',
    not exists (select 1 from public.eternal_table() e where e.club_id = t.c('UNTA'))
    and (select titles from public.eternal_table() e where e.club_id = t.c('BMG')) >= 1);
  perform t.check('L14 Meisterbericht der unteren Liga nennt die Liga',
    (select headline from public.season_reports where season_id = s2) like '%2. Chancenliga%',
    (select headline from public.season_reports where season_id = s2));
  perform t.check('L15 Meisterbericht der obersten Liga wie bisher',
    (select headline from public.season_reports where season_id = s1) not like '%Chancenliga%',
    (select headline from public.season_reports where season_id = s1));

  -- Vorsaison je Liga: der Meister der 2. Liga ist in der neuen Saison der 1. Liga kein „Meister“
  -- innerhalb eines Tests ist now() überall gleich: Startzeiten deshalb ausdrücklich setzen
  update public.seasons set start_at = now() - interval '2 days' where id in (s1, s2);
  s3 := t.new_season('LIGA-OBEN-2', array['UNTA', 'BMG', 'S04', 'BVB']);
  update public.seasons set start_at = now() - interval '1 day' where id = s3;
  perform t.check('L16 Vorsaison wird je Liga gesucht', public._prev_season(s3) = s1 and public._prev_season(s2) is distinct from s1);
  perform t.play(s3, 1, array['UNTA=1']);
  perform t.check('L17 Schlagzeile Spieltag 1: Meister der 1. Liga ist BMG, nicht der Aufsteiger UNTA',
    exists (select 1 from public.match_reports mr join public.matches m on m.id = mr.match_id
             where mr.matchday_id = t.md(s3, 1) and mr.category like 'meister\_%' and t.c('BMG') in (m.home_club_id, m.away_club_id))
    and not exists (select 1 from public.match_reports mr join public.matches m on m.id = mr.match_id
             where mr.matchday_id = t.md(s3, 1) and mr.category like 'meister\_%' and t.c('BMG') not in (m.home_club_id, m.away_club_id)),
    (select string_agg(category || ': ' || headline, ' | ') from public.match_reports where matchday_id = t.md(s3, 1)));
  update public.seasons set status = 'beendet' where id = s3;
end $$;
