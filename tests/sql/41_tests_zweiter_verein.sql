-- Version 1.5, Teil 4: zweiter Verein pro Konto
insert into auth.users (email) values ('zwei@x.de');

do $$
declare x text; v_sys1 uuid; v_sys2 uuid; v_l uuid; v_req bigint; v_c1 uuid; v_c2 uuid; v_free uuid;
begin
  select id into v_sys1 from public.league_systems where name = 'Chancenliga';
  insert into public.league_systems (name, sort) values ('Kollegenliga', 2) returning id into v_sys2;
  insert into public.leagues (system_id, name, level) values (v_sys2, 'Kollegenliga', 1) returning id into v_l;
  update public.seasons set status = 'beendet' where status <> 'beendet';
  update public.periods set status = 'beendet' where status <> 'beendet';

  x := t.as_('zwei', format('select public.create_my_club(%L, %L, %L)::text', 'Erster Klub', 'EK1', '{#111111}'));
  v_c1 := t.c('EK1');
  perform t.check('W1 erster Verein gegründet', v_c1 is not null, x);
  x := t.as_('zwei', format('select public.create_my_club(%L, %L, %L)::text', 'Noch einer', 'EK9', '{#111111}'));
  perform t.check('W2 zweiten Verein nicht direkt gründen', x like 'ERR%', x);
  x := t.as_('zwei', format('select public.request_second_club(%L, %L, %L, %L)', 'Zweiter Klub', 'ZK2', '{#222222}', v_sys1));
  perform t.check('W3 zweiter Verein nicht im selben System', x like 'ERR%', x);
  x := t.as_('zwei', format('select public.request_second_club(%L, %L, %L, %L)', 'Erster Klub', 'ZK2', '{#222222}', v_sys2));
  perform t.check('W4 Name schon vergeben: abgelehnt', x like 'ERR%', x);
  x := t.as_('zwei', format('select public.request_second_club(%L, %L, %L, %L)', 'Zweiter Klub', 'ZK2', '{#222222}', v_sys2));
  perform t.check('W5 Antrag auf zweiten Verein im anderen System', x = 'OK', x);
  perform t.check('W6 Antrag erscheint beim Admin mit Art und System',
    t.as_('admin', 'select kind || '':'' || system_name || '':'' || club_name from public.admin_club_requests() where display_name = ''zwei''') = 'neu:Kollegenliga:Zweiter Klub');
  select id into v_req from public.club_requests where user_id = t.u('zwei') and status = 'offen';
  x := t.as_('zwei', format('select public.admin_decide_club_request(%L, true)', v_req));
  perform t.check('W7 nur der Admin entscheidet', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_decide_club_request(%L, true)', v_req));
  v_c2 := t.c('ZK2');
  perform t.check('W8 zweiter Verein angelegt, Heimsystem Kollegenliga',
    x = 'OK' and (select manager_id from public.clubs where id = v_c2) = t.u('zwei') and public._club_system(v_c2) = v_sys2, x);
  perform t.check('W9 beide Vereine gehören dem Konto',
    t.as_('zwei', 'select count(*)::text from public.my_club_ids()') = '2');
  -- interne Funktion: als Superuser mit der Anmeldung von „zwei“ aufrufen
  perform set_config('request.jwt.claim.sub', t.u('zwei')::text, true);
  begin
    x := public._resolve_club(null)::text;
  exception when others then x := 'ERR: ' || sqlerrm;
  end;
  perform t.check('W10 ohne Vereinsangabe: bitte Verein wählen', x like 'ERR%wähle%', x);
  x := public._resolve_club(v_c2)::text;
  perform t.check('W11 mit Vereinsangabe: eigener Verein erlaubt', x = v_c2::text, x);
  perform set_config('request.jwt.claim.sub', '', true);

  -- Regel in der Datenbank
  begin
    update public.clubs set system_id = v_sys1 where id = v_c2;
    perform t.check('W12 beide Vereine im selben System verhindert', false);
  exception when others then perform t.check('W12 beide Vereine im selben System verhindert', sqlerrm like '%Ligasystem%', sqlerrm);
  end;
  perform t.as_('admin', format('select public.admin_create_club(%L, %L, %L)::text', 'Dritter Klub', 'DK3', '{#333333}'));
  x := t.as_('admin', format('select public.admin_assign_manager(%L, %L)', t.c('DK3'), t.u('zwei')));
  perform t.check('W13 kein dritter Verein', x like 'ERR%', x);
  x := t.as_('zwei', format('select public.request_second_club(%L, %L, %L, %L)', 'Vierter', 'VK4', '{#444444}', v_sys2));
  perform t.check('W14 kein weiterer Antrag mit zwei Vereinen', x like 'ERR%', x);

  -- Übernahme eines freien Vereins als zweiter Verein: nur aus einem anderen System
  update public.clubs set manager_id = null where id = v_c2;
  v_free := v_c2;
  x := t.as_('bvb', format('select public.request_club(%L)', v_free));
  perform t.check('W15 freien Verein im anderen System als zweiten beantragen', x = 'OK', x);
  select id into v_req from public.club_requests where user_id = t.u('bvb') and status = 'offen';
  x := t.as_('admin', format('select public.admin_decide_club_request(%L, true)', v_req));
  perform t.check('W16 Übernahme als zweiter Verein angenommen', x = 'OK' and (select manager_id from public.clubs where id = v_free) = t.u('bvb'), x);
  x := t.as_('koe', format('select public.request_club(%L)', t.c('DK3')));
  perform t.check('W17 freier Verein im selben System wie der eigene: abgelehnt', x like 'ERR%', x);

  -- Anmeldung landet im Heimsystem
  perform t.as_('admin', 'select public.admin_prepare_period(''W-PLAN'')::text');
  perform t.as_('admin', format('select public.register_club(%L, true)', v_free));
  perform t.check('W18 Anmeldung des zweiten Vereins im eigenen System',
    exists (select 1 from public.season_clubs sc join public.seasons s on s.id = sc.season_id
             join public.leagues l on l.id = s.league_id where sc.club_id = v_free and l.system_id = v_sys2 and s.status = 'planung'));
  update public.seasons set status = 'beendet' where status = 'planung';
  update public.periods set status = 'beendet' where status <> 'beendet';
  update public.clubs set manager_id = null where id = v_free;
end $$;
