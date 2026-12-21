-- Version 2.0, Teil 1: Internationaler KI-Pool
do $$
declare x text; v uuid[]; v_id uuid; r jsonb; v_per uuid; n int; v_ai uuid;
begin
  -- Startbestand
  perform t.check('P1 Startbestand: 9 internationale KI-Vereine',
    (select count(*) from public.clubs where international) = 9);
  perform t.check('P2 alle KI, ohne Manager, ohne Ligasystem, aktiv',
    not exists (select 1 from public.clubs where international and (not is_ai or manager_id is not null or system_id is not null or not pool_active)));
  perform t.check('P3 Namen mit Punkten, Kürzel wie beschlossen',
    (select string_agg(short_name, ',' order by short_name) from public.clubs where international) = 'AKN,BKS,CKS,FKL,IKL,JKR,MKT,PSK,RKD'
    and exists (select 1 from public.clubs where short_name = 'PSK' and name = 'Paris Saint-K.I.'));

  -- Ziehen
  v := public._ki_pool_draw(4);
  perform t.check('P4 Ziehung liefert 4 verschiedene Pool-Vereine',
    cardinality(v) = 4 and (select count(distinct u) from unnest(v) u) = 4
    and (select bool_and(c.international) from unnest(v) u join public.clubs c on c.id = u));
  begin
    v := public._ki_pool_draw(9, array[t.c('PSK')]);
    perform t.check('P5 ausgeschlossene Vereine werden nicht gezogen (8 von 9 frei → Fehler)', false, 'kein Fehler');
  exception when others then
    perform t.check('P5 ausgeschlossene Vereine werden nicht gezogen (8 von 9 frei → Fehler)', sqlerrm like '%nur 8 aktive%', sqlerrm);
  end;
end $$;

do $$
declare x text; v uuid[]; v_id uuid;
begin
  v := public._ki_pool_draw(8, array[t.c('PSK')]);
  perform t.check('P6 mit Ausschluss: alle 8 übrigen, PSK nicht dabei', cardinality(v) = 8 and not (t.c('PSK') = any(v)));
  perform t.check('P7 0 gebraucht: leere Liste', cardinality(public._ki_pool_draw(0)) = 0);

  -- Verwaltung
  x := t.as_('bmg', 'select public.admin_ki_pool()::text');
  perform t.check('P8 Spieler sehen die Pool-Verwaltung nicht', x = '[]' or x like 'ERR%', x);
  x := t.as_('admin', 'select jsonb_array_length(public.admin_ki_pool())::text');
  perform t.check('P9 Admin sieht alle 9', x = '9', x);
  x := t.as_('bmg', format('select public.admin_ki_pool_save(%L, %L, %L, %L)::text', t.c('PSK'), 'Paris Saint-K.I.', 'PSK', '{#000000}'));
  perform t.check('P10 Spieler dürfen nichts ändern', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_ki_pool_save(%L, %L, %L, %L, %L, %L, false)::text', t.c('PSK'), 'Paris Saint-K.I.', 'PSK', '{#0b1f4b,#d0021b}', 'die Pariser', 'pl'));
  perform t.check('P11 Admin deaktiviert einen Verein', (select not pool_active from public.clubs where short_name = 'PSK'), x);
  v := public._ki_pool_draw(8);
  perform t.check('P12 deaktivierte Vereine werden nicht gezogen', not (t.c('PSK') = any(v)));
  perform t.as_('admin', format('select public.admin_ki_pool_save(%L, %L, %L, %L, %L, %L, true)::text', t.c('PSK'), 'Paris Saint-K.I.', 'PSK', '{#0b1f4b,#d0021b}', 'die Pariser', 'pl'));
  x := t.as_('admin', format('select public.admin_ki_pool_save(null, %L, %L, %L)::text', 'Ajax K.I.sterdam', 'AJK', '{#ffffff,#d2122e}'));
  perform t.check('P13 Admin legt neuen Pool-Verein an', exists (select 1 from public.clubs where short_name = 'AJK' and international and is_ai and pool_active), x);
  x := t.as_('admin', format('select public.admin_ki_pool_save(null, %L, %L, %L)::text', 'Doppelt', 'RKD', '{#ffffff}'));
  perform t.check('P14 Kürzel doppelt: abgelehnt', x like 'ERR%Kürzel%', x);
  x := t.as_('admin', format('select public.admin_ki_pool_save(%L, %L, %L, %L)::text', t.c('BMG'), 'Borussia', 'BMG', '{#000000}'));
  perform t.check('P15 Liga-Vereine lassen sich hier nicht ändern', x like 'ERR%KI-Pool%', x);
  begin
    delete from public.clubs where short_name = 'AJK';
    perform t.check('P15a Vereine lassen sich nicht löschen', false, 'gelöscht');
  exception when others then
    perform t.check('P15a Vereine lassen sich nicht löschen (verständliche Meldung)', sqlerrm like 'Historische Daten%', sqlerrm);
  end;
  update public.clubs set pool_active = false where short_name = 'AJK';
end $$;

-- Internationale Vereine spielen nie in einer Liga
do $$
declare x text; s uuid;
begin
  update public.seasons set status = 'beendet' where status <> 'beendet';
  update public.periods set status = 'beendet' where status <> 'beendet';
  insert into public.seasons (name, league_id) values ('KI-POOL-LIGA', public._default_league()) returning id into s;
  begin
    insert into public.season_clubs (season_id, club_id) values (s, t.c('IKL'));
    perform t.check('P16 Pool-Verein in einer Liga-Saison: abgelehnt', false, 'eingefügt');
  exception when others then
    perform t.check('P16 Pool-Verein in einer Liga-Saison: abgelehnt', sqlerrm like '%nur in der Champions League%', sqlerrm);
  end;
  begin
    update public.clubs set manager_id = t.u('bmg') where short_name = 'IKL';
    perform t.check('P17 Pool-Verein bekommt keinen Manager', false, 'gesetzt');
  exception when others then
    perform t.check('P17 Pool-Verein bekommt keinen Manager', true);
  end;
  delete from public.seasons where id = s;
  x := t.as_('bmg', format('select public.request_club(%L)', t.c('IKL')));
  perform t.check('P18 Pool-Verein kann nicht übernommen werden', x like 'ERR%', x);
end $$;

-- Ein-Klick-Plan: der Liga-KI-Verein kommt nie aus dem Pool
do $$
declare x text; r jsonb; v_per uuid; v_ai uuid;
begin
  update public.seasons set status = 'beendet' where status <> 'beendet';
  update public.periods set status = 'beendet' where status <> 'beendet';
  update public.clubs set registered = false;
  -- vorhandene Liga-KI-Vereine vorübergehend abschalten
  create temp table _ki_weg on commit drop as select id from public.clubs where is_ai and not international;
  update public.clubs set is_ai = false where id in (select id from _ki_weg);
  update public.clubs set registered = true where short_name in ('BMG', 'S04', 'BVB', 'KOE', 'UNTA');
  r := t.as_('admin', 'select public.admin_prepare_period(''SZ-KIPOOL'')::text')::jsonb;
  v_per := (r ->> 'period_id')::uuid;
  -- alle fünf in eine Liga, leere Saisons der Spielzeit entfernen (Planung, daher erlaubt)
  perform t.as_('admin', format('select public.admin_move_club(%L, %L)', c, public._default_league()))
     from (select sc.club_id c from public.season_clubs sc join public.seasons s on s.id = sc.season_id
            where s.period_id = v_per and s.league_id <> public._default_league()) z;
  delete from public.seasons s where s.period_id = v_per and not exists (select 1 from public.season_clubs where season_id = s.id);
  x := t.as_('admin', format('select public.admin_plan_period(%L, %L, %L, false)::text', current_date + 3, '{2,5}', '20:00'));
  perform t.check('P19 ungerade Zahl ohne Liga-KI: Fehler, obwohl der Pool voll ist', x like 'ERR%KI-Verein anlegen%', x);
  update public.clubs set is_ai = true where id in (select id from _ki_weg);
  select id into v_ai from public.clubs where is_ai and not international order by created_at limit 1;
  if v_ai is null then
    perform t.as_('admin', format('select public.admin_create_club(%L, %L, %L)::text', 'Liga KI', 'LKI', '{#555555}'));
    update public.clubs set is_ai = true where short_name = 'LKI';
  end if;
  x := t.as_('admin', format('select public.admin_plan_period(%L, %L, %L, false)::text', current_date + 3, '{2,5}', '20:00'));
  perform t.check('P20 mit Liga-KI: Plan klappt, kein Pool-Verein dabei',
    x not like 'ERR%'
    and exists (select 1 from public.season_clubs sc join public.seasons s on s.id = sc.season_id join public.clubs c on c.id = sc.club_id
                 where s.period_id = v_per and c.is_ai and not c.international)
    and not exists (select 1 from public.season_clubs sc join public.seasons s on s.id = sc.season_id join public.clubs c on c.id = sc.club_id
                     where s.period_id = v_per and c.international), x);
  -- aufräumen
  delete from public.matches where matchday_id in (select d.id from public.matchdays d join public.seasons s on s.id = d.season_id where s.period_id = v_per);
  delete from public.matchdays where season_id in (select id from public.seasons where period_id = v_per);
  delete from public.season_clubs where season_id in (select id from public.seasons where period_id = v_per);
  delete from public.seasons where period_id = v_per;
  delete from public.periods where id = v_per;
  update public.clubs set registered = false;
end $$;
