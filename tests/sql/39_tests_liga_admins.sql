-- Version 1.5, Teil 2: Liga-Admins
do $$
declare x text; v_l1 uuid; v_l2 uuid; s1 uuid; s2 uuid; v_md uuid; v_last uuid; v_m uuid;
begin
  select id into v_l1 from public.leagues where level = 1 order by created_at limit 1;
  select id into v_l2 from public.leagues where name = '2. Chancenliga';
  update public.seasons set status = 'beendet' where status = 'laufend';

  x := t.as_('bmg', format('select public.admin_set_league_admin(%L, %L, true)', v_l2, t.u('koe')));
  perform t.check('LA1 nur der Haupt-Admin ernennt Liga-Admins', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_set_league_admin(%L, %L, true)', v_l2, t.u('koe')));
  perform t.check('LA2 Liga-Admin ernannt', x = 'OK' and exists (select 1 from public.league_admins where league_id = v_l2 and user_id = t.u('koe')), x);
  perform t.check('LA3 Liga-Admin ist kein Administrator', t.as_('koe', 'select public.is_admin()::text') = 'false');
  perform t.check('LA4 Liga-Admin sieht nur seine Liga',
    t.as_('koe', 'select string_agg(league_name, '','') from public.my_admin_leagues()') = '2. Chancenliga'
    and t.as_('bmg', 'select count(*)::text from public.my_admin_leagues()') = '0'
    and t.as_('admin', 'select count(*)::text from public.my_admin_leagues()')::int >= 2);

  x := t.as_('koe', format('select public.league_rename(%L, %L)', v_l2, '2. Liga Nord'));
  perform t.check('LA5 eigene Liga umbenennen', x = 'OK' and (select name from public.leagues where id = v_l2) = '2. Liga Nord', x);
  x := t.as_('koe', format('select public.league_rename(%L, %L)', v_l1, 'Meine Liga'));
  perform t.check('LA6 fremde Liga nicht umbenennen', x like 'ERR%', x);
  x := t.as_('koe', format('select public.league_rename(%L, %L)', v_l2, 'Chancenliga'));
  perform t.check('LA7 Name einer anderen Liga nicht doppelt', x like 'ERR%', x);
  perform t.as_('admin', format('select public.league_rename(%L, %L)', v_l2, '2. Chancenliga'));

  -- Saison der 2. Liga: Spielplan durch den Liga-Admin
  s2 := t.as_('admin', format('select public.admin_create_season(%L)::text', 'LA-UNTEN'))::uuid;
  update public.seasons set league_id = v_l2 where id = s2;
  foreach x in array array['UNTA', 'UNTB', 'UNTC', 'UNTD'] loop
    perform t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', s2, t.c(x)));
  end loop;
  x := t.as_('koe', format('select public.admin_generate_schedule(%L, %L, %L, %L)::text', s2, current_date + 1, '{2,5}', '20:00'));
  perform t.check('LA8 Liga-Admin erstellt den Spielplan seiner Liga', x not like 'ERR%', x);
  x := t.as_('koe', format('select public.admin_set_max_per_week(%L, 3)', s2));
  perform t.check('LA9 Spieltage pro Woche in eigener Liga', x = 'OK', x);
  x := t.as_('koe', format('select public.admin_start_season(%L)', s2));
  perform t.check('LA10 Saison starten nur der Haupt-Admin', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_start_season(%L)', s2));
  s1 := t.new_season('LA-OBEN', array['BMG', 'S04', 'BVB', 'KOE']);

  -- Auswerten, verschieben, korrigieren
  v_md := t.md(s2, 1);
  update public.matchdays set deadline = now() - interval '1 minute' where id = v_md;
  x := t.as_('koe', format('select public.admin_evaluate_matchday(%L)::text', v_md));
  perform t.check('LA11 Liga-Admin wertet Spieltag seiner Liga aus', x not like 'ERR%'
    and (select evaluated_at is not null from public.matchdays where id = v_md), x);
  update public.matchdays set deadline = now() - interval '1 minute' where id = t.md(s1, 1);
  x := t.as_('koe', format('select public.admin_evaluate_matchday(%L)::text', t.md(s1, 1)));
  perform t.check('LA12 fremde Liga nicht auswerten', x like 'ERR%', x);
  x := t.as_('koe', format('select public.admin_move_matchday(%L, %L, %L, false)', t.md(s2, 3), now() + interval '20 days', 'Test'));
  perform t.check('LA13 Spieltag der eigenen Liga verschieben', x = 'OK', x);
  select id into v_last from public.matchdays where season_id = s2 order by number desc limit 1;
  x := t.as_('koe', format('select public.admin_move_matchday(%L, %L, %L, false)', v_last, now() + interval '40 days', 'Test'));
  perform t.check('LA14 letzten Spieltag verschiebt nur der Haupt-Admin', x like 'ERR%', x);
  select id into v_m from public.matches where matchday_id = v_md limit 1;
  x := t.as_('koe', format('select public.admin_correct_result(%L, 3, 1, %L)', v_m, 'Test'));
  perform t.check('LA15 Ergebnis in eigener Liga korrigieren', x not like 'ERR%', x);

  -- Derbys nur innerhalb der eigenen Liga
  x := t.as_('koe', format('select public.admin_set_derbies(%L, %L, null)', t.c('UNTA'), t.c('UNTB')));
  perform t.check('LA16 Derby innerhalb der eigenen Liga', x = 'OK', x);
  x := t.as_('koe', format('select public.admin_set_derbies(%L, %L, null)', t.c('UNTA'), t.c('BMG')));
  perform t.check('LA17 kein Derby mit Verein einer anderen Liga', x like 'ERR%', x);
  x := t.as_('koe', format('select public.admin_set_derbies(%L, null, null)', t.c('BMG')));
  perform t.check('LA18 keine Derbys für Vereine fremder Ligen', x like 'ERR%', x);

  -- Was Liga-Admins nicht dürfen
  perform t.check('LA19 kein Passwort setzen, kein Löschen, keine Vereine anlegen, keine Mitgliederliste',
    t.as_('koe', format('select public.admin_set_password(%L, %L)', t.u('bvb'), 'geheim123')) like 'ERR%'
    and t.as_('koe', format('select public.admin_delete_member(%L, %L)', t.u('bvb'), 'Test')) like 'ERR%'
    and t.as_('koe', format('select public.admin_create_club(%L, %L, %L)::text', 'Neu', 'NEUX', '{#000000}')) like 'ERR%'
    and t.as_('koe', 'select count(*)::text from public.admin_members()') like 'ERR%');
  perform t.check('LA20 Liga-Admin sieht keine fremden Abgaben',
    t.as_('koe', 'select count(*)::text from public.submissions where club_id not in (select public.my_club_ids())') = '0');

  x := t.as_('admin', format('select public.admin_set_league_admin(%L, %L, false)', v_l2, t.u('koe')));
  x := t.as_('koe', format('select public.admin_set_max_per_week(%L, 2)', s2));
  perform t.check('LA21 nach dem Entfernen keine Rechte mehr', x like 'ERR%', x);
  perform t.check('LA22 Ernennen und Entfernen im Protokoll',
    (select count(*) from public.change_log where action in ('liga_admin_ernannt', 'liga_admin_entfernt')) >= 2);
  update public.seasons set status = 'beendet' where id in (s1, s2);
end $$;
