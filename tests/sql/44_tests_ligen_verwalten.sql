-- Version 1.5, Teil 7: Ligasysteme und Ligen von Hand anlegen
do $$
declare x text; v_sys uuid; v_l uuid;
begin
  x := t.as_('bmg', 'select public.admin_create_system(''Firmenliga'')::text');
  perform t.check('G1 nur der Haupt-Admin legt Systeme an', x like 'ERR%', x);
  x := t.as_('admin', 'select public.admin_create_system(''Firmenliga'')::text');
  v_sys := x::uuid;
  perform t.check('G2 neues System mit oberster Liga gleichen Namens',
    exists (select 1 from public.leagues where system_id = v_sys and level = 1 and name = 'Firmenliga'), x);
  x := t.as_('admin', 'select public.admin_create_system(''firmenliga'')::text');
  perform t.check('G3 Name nur einmal', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_create_league(%L, %L)::text', v_sys, '2. Firmenliga'));
  perform t.check('G4 weitere Liga eine Ebene tiefer', (select level from public.leagues where id = x::uuid) = 2, x);
  perform t.check('G5 Übersicht für die Verwaltung',
    (select count(*) from jsonb_array_elements(t.as_('admin', 'select public.admin_leagues()::text')::jsonb) e where e ->> 'name' = 'Firmenliga') = 1
    and t.as_('bmg', 'select public.admin_leagues()::text') like 'ERR%');
  update public.periods set status = 'beendet' where status <> 'beendet';
  perform t.check('G6 Spielzeit-Übersicht ohne offene Spielzeit: leer',
    t.as_('admin', 'select coalesce(public.admin_period_overview()::text, ''leer'')') = 'leer');
end $$;

-- Liga-Admins lesen die Teilnehmer ihrer Liga, nicht die fremder Ligen
do $$
declare x text; v_sys uuid; v_l1 uuid; v_l2 uuid; s1 uuid; s2 uuid;
begin
  update public.seasons set status = 'beendet' where status <> 'beendet';
  update public.periods set status = 'beendet' where status <> 'beendet';
  v_sys := t.as_('admin', 'select public.admin_create_system(''Lesetest'')::text')::uuid;
  v_l1 := (select id from public.leagues where system_id = v_sys and level = 1);
  v_l2 := t.as_('admin', format('select public.admin_create_league(%L, %L)::text', v_sys, '2. Lesetest'))::uuid;
  s1 := t.new_season_in('Lesetest A', array['BMG','S04','BVB','KOE'], v_l1);
  insert into public.seasons (name, league_id) values ('Lesetest B', v_l2) returning id into s2;
  insert into public.season_clubs (season_id, club_id) values (s2, t.c('KOE')), (s2, t.c('BMG'));
  perform t.as_('admin', format('select public.admin_set_league_admin(%L, %L, true)::text', v_l1, t.u('koe')));
  x := t.as_('koe', format('select count(*)::text from public.season_clubs where season_id = %L', s1));
  perform t.check('G7 Liga-Admin sieht alle Teilnehmer seiner Liga', x = '4', x);
  x := t.as_('koe', format('select count(*)::text from public.season_clubs where season_id = %L', s2));
  perform t.check('G8 in fremder Liga nur der eigene Verein', x = '1', x);
  x := t.as_('bmg', format('select count(*)::text from public.season_clubs where season_id = %L', s1));
  perform t.check('G9 normaler Spieler weiterhin nur der eigene Verein', x = '1', x);
  x := t.as_('koe', format('select count(*)::text from public.submissions s join public.matches m on m.id = s.match_id join public.matchdays d on d.id = m.matchday_id where d.season_id = %L', s1));
  perform t.check('G10 fremde Abgaben bleiben für Liga-Admins gesperrt', x = '0', x);
  x := t.as_('koe', 'select (public.admin_interview_catalog() is not null)::text');
  perform t.check('G11 Liga-Admin darf den Fragenkatalog lesen', x = 'true', x);
  perform t.check('G12 Zeitungsansicht mit Liga', exists (select 1 from information_schema.columns where table_name = 'v_news' and column_name = 'league_id'));
end $$;
