-- Version 1.5, Teil 3: Spielzeiten, Auf- und Abstieg, Vorbereitung, Ein-Klick-Plan, gemeinsamer Start
do $$
declare x text; v_l1 uuid; v_l2 uuid; v_l3 uuid; u1 uuid; d1 uuid; k int; r jsonb; v_per uuid; s_up uuid; s_down uuid;
        v_ok boolean; i int; v_ai uuid;
begin
  select id into v_l1 from public.leagues where level = 1 and name = 'Chancenliga';
  select id into v_l2 from public.leagues where name = '2. Chancenliga';
  update public.seasons set status = 'beendet' where status <> 'beendet';
  update public.periods set status = 'beendet' where status <> 'beendet';
  update public.clubs set registered = false;

  -- Vorsaison mit zwei Ligen
  u1 := t.new_season_in('SZ-VOR-OBEN', array['BMG', 'S04', 'BVB', 'KOE'], v_l1);
  d1 := t.new_season_in('SZ-VOR-UNTEN', array['UNTA', 'UNTB', 'UNTC', 'UNTD'], v_l2);
  -- beide Ligen der Vorsaison gehören zu einer Spielzeit
  update public.periods set status = 'beendet' where id = (select period_id from public.seasons where id = d1);
  -- innerhalb eines Tests ist now() überall gleich: Reihenfolge der Spielzeiten ausdrücklich setzen
  update public.periods set created_at = now() - interval '1 day' where created_at >= now() - interval '1 hour';
  update public.periods set created_at = now() - interval '1 hour' where id = (select period_id from public.seasons where id = u1);
  update public.seasons set period_id = (select period_id from public.seasons where id = u1) where id = d1;
  update public.seasons set relegate = 1 where id = u1;
  update public.seasons set promote = 1 where id = d1;
  for k in 1 .. 6 loop
    perform t.play(u1, k, array['BMG=3', 'S04=2', 'BVB=1']);
    perform t.play(d1, k, array['UNTA=3', 'UNTB=2', 'UNTC=1']);
  end loop;
  perform t.check('Z1 Vorsaison: Tabellen eindeutig',
    (select string_agg(c.short_name, ',' order by t2.rank) from public.league_table(u1) t2 join public.clubs c on c.id = t2.club_id) = 'BMG,S04,BVB,KOE'
    and (select string_agg(c.short_name, ',' order by t2.rank) from public.league_table(d1) t2 join public.clubs c on c.id = t2.club_id) = 'UNTA,UNTB,UNTC,UNTD');
  perform t.as_('admin', format('select public.admin_finish_season(%L)', u1));
  perform t.as_('admin', format('select public.admin_finish_season(%L)', d1));
  perform t.check('Z2 Spielzeiten der Vorsaison beendet',
    not exists (select 1 from public.periods where status <> 'beendet'));

  -- Auf- und Abstieg nur vor dem Start und nicht aus der obersten Liga nach oben
  x := t.as_('admin', format('select public.league_set_movement(%L, 1, 0)', u1));
  perform t.check('Z3 nach dem Start keine Änderung mehr', x like 'ERR%', x);

  -- Überlauf: 16 Vereine für die unterste Liga → neue 3. Liga, gleichmäßig geteilt
  update public.clubs set registered = true where short_name in ('BMG', 'S04', 'BVB', 'KOE', 'UNTA', 'UNTB', 'UNTC', 'UNTD');
  for i in 1 .. 12 loop
    perform t.as_('admin', format('select public.admin_create_club(%L, %L, %L)::text', 'Neu ' || i, 'ZN' || i, '{#888888}'));
    update public.clubs set registered = true, created_at = now() + i * interval '1 second' where short_name = 'ZN' || i;
  end loop;
  r := t.as_('admin', 'select public.admin_prepare_period(''SZ-UEBERLAUF'')::text')::jsonb;
  select id into v_l3 from public.leagues where system_id = (select system_id from public.leagues where id = v_l1) and level = 3;
  perform t.check('Z4 mehr als 14 in der untersten Liga: neue 3. Liga', v_l3 is not null, r::text);
  perform t.check('Z5 Aufteilung 4 / 8 / 8',
    (select string_agg(n::text, '/' order by lvl) from (
       select l.level lvl, count(*) n from public.seasons s join public.leagues l on l.id = s.league_id
         join public.season_clubs sc on sc.season_id = s.id where s.period_id = (r ->> 'period_id')::uuid group by l.level) z) = '4/8/8', r::text);
  perform t.check('Z6 Absteiger und Bisherige bleiben in der 2. Liga, die jüngsten Neuen rutschen in die 3.',
    exists (select 1 from public.season_clubs sc join public.seasons s on s.id = sc.season_id
             where s.period_id = (r ->> 'period_id')::uuid and s.league_id = v_l2 and sc.club_id = t.c('KOE'))
    and exists (select 1 from public.season_clubs sc join public.seasons s on s.id = sc.season_id
             where s.period_id = (r ->> 'period_id')::uuid and s.league_id = v_l3 and sc.club_id = t.c('ZN12'))
    and not exists (select 1 from public.season_clubs sc join public.seasons s on s.id = sc.season_id
             where s.period_id = (r ->> 'period_id')::uuid and s.league_id = v_l3 and sc.club_id in (t.c('UNTB'), t.c('KOE'))));
  -- Überlauf-Test zurückbauen
  delete from public.season_clubs where season_id in (select id from public.seasons where period_id = (r ->> 'period_id')::uuid);
  delete from public.seasons where period_id = (r ->> 'period_id')::uuid;
  delete from public.periods where id = (r ->> 'period_id')::uuid;
  delete from public.leagues where id = v_l3;
  update public.clubs set registered = false where short_name like 'ZN%' and short_name not in ('ZN1', 'ZN2');

  -- Richtige Vorbereitung: 10 Vereine
  x := t.as_('bmg', 'select public.admin_prepare_period(''SZ-NEU'')::text');
  perform t.check('Z7 nur der Haupt-Admin bereitet vor', x like 'ERR%', x);
  r := t.as_('admin', 'select public.admin_prepare_period(''SZ-NEU'')::text')::jsonb;
  v_per := (r ->> 'period_id')::uuid;
  select id into s_up from public.seasons where period_id = v_per and league_id = v_l1;
  select id into s_down from public.seasons where period_id = v_per and league_id = v_l2;
  perform t.check('Z8 1. Liga: Bisherige ohne Absteiger, mit Aufsteiger',
    (select string_agg(c.short_name, ',' order by c.short_name) from public.season_clubs sc join public.clubs c on c.id = sc.club_id
      where sc.season_id = s_up) = 'BMG,BVB,S04,UNTA', r::text);
  perform t.check('Z9 2. Liga: Absteiger, Bisherige und Neue',
    (select string_agg(c.short_name, ',' order by c.short_name) from public.season_clubs sc join public.clubs c on c.id = sc.club_id
      where sc.season_id = s_down) = 'KOE,UNTB,UNTC,UNTD,ZN1,ZN2', r::text);
  x := t.as_('admin', 'select public.admin_prepare_period(''SZ-DOPPELT'')::text');
  perform t.check('Z10 nur eine Spielzeit in Planung', x like 'ERR%', x);

  -- Anmeldung während der Planung landet in der untersten Liga
  update public.clubs set registered = false where short_name = 'ZN3';
  perform t.as_('admin', format('select public.register_club(%L, true)', t.c('ZN3')));
  perform t.check('Z11 Nachmeldung kommt in die unterste Liga', exists (select 1 from public.season_clubs where season_id = s_down and club_id = t.c('ZN3')));
  perform t.as_('admin', format('select public.register_club(%L, false)', t.c('ZN3')));
  perform t.check('Z12 Abmeldung nimmt den Verein heraus', not exists (select 1 from public.season_clubs where club_id = t.c('ZN3') and season_id in (s_up, s_down)));

  -- Verschieben: Haupt-Admin; Liga-Admin der Liga; sonst niemand
  x := t.as_('bmg', format('select public.admin_move_club(%L, %L)', t.c('ZN1'), v_l1));
  perform t.check('Z13 Spieler dürfen nicht verschieben', x like 'ERR%', x);
  perform t.as_('admin', format('select public.admin_set_league_admin(%L, %L, true)', v_l2, t.u('koe')));
  x := t.as_('koe', format('select public.admin_move_club(%L, %L)', t.c('ZN1'), v_l1));
  perform t.check('Z14 Liga-Admin verschiebt aus seiner Liga', x = 'OK' and exists (select 1 from public.season_clubs where season_id = s_up and club_id = t.c('ZN1')), x);
  perform t.as_('admin', format('select public.admin_set_league_admin(%L, %L, false)', v_l2, t.u('koe')));
  x := t.as_('admin', format('select public.league_set_movement(%L, 1, 0)', s_up));
  perform t.check('Z15 aus der obersten Liga steigt niemand auf', x like 'ERR%', x);
  x := t.as_('admin', format('select public.league_set_movement(%L, 1, 1)', s_down));
  perform t.check('Z16 Auf- und Abstieg für die 2. Liga festgelegt', x = 'OK' and (select promote from public.seasons where id = s_down) = 1, x);

  -- Ein Klick: 1. Liga hat jetzt 5 (ungerade) → KI-Verein kommt dazu
  update public.clubs set is_ai = true where short_name = 'ZN12';
  r := t.as_('admin', format('select public.admin_plan_period(%L, %L, %L, false)::text', current_date + 3, '{2,5}', '20:00'))::jsonb;
  perform t.check('Z17 Spielplan für alle Ligen erstellt',
    exists (select 1 from public.matchdays where season_id = s_up) and exists (select 1 from public.matchdays where season_id = s_down), r::text);
  perform t.check('Z18 ungerade Zahl: KI-Verein dazu',
    exists (select 1 from public.season_clubs sc join public.clubs c on c.id = sc.club_id where sc.season_id = s_up and c.is_ai)
    and (select count(*) from public.season_clubs where season_id = s_up) = 6, r::text);
  perform t.check('Z19 letzter Spieltag aller Ligen am selben Tag',
    (select count(distinct d.deadline) from public.matchdays d where d.season_id in (s_up, s_down)
       and d.number = (select max(x2.number) from public.matchdays x2 where x2.season_id = d.season_id)) = 1);
  perform t.check('Z20 Finaltermine: Supercup zuerst, dann Saisonfinale, Pokalfinale, CL-Finale',
    (select supercup_at < (select min(deadline) from public.matchdays where season_id in (s_up, s_down))
            and final_at < pokal_final_at and pokal_final_at < cl_final_at from public.periods where id = v_per));

  -- Liga-Admin passt seinen Spielplan an (andere Wochentage); beim Start wird das Finale wieder angeglichen
  perform t.as_('admin', format('select public.admin_reset_schedule(%L)', s_down));
  perform t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L, %L)::text', s_down, current_date + 3, '{6}', '18:00'));
  x := t.as_('bmg', 'select public.admin_start_period()::text');
  perform t.check('Z21 nur der Haupt-Admin startet', x like 'ERR%', x);
  x := t.as_('admin', 'select public.admin_start_period()::text');
  perform t.check('Z22 alle Ligen gestartet', x = '2' and (select count(*) from public.seasons where period_id = v_per and status = 'laufend') = 2, x);
  perform t.check('Z23 nach dem Start: Saisonfinale wieder am selben Tag',
    (select count(distinct d.deadline) from public.matchdays d where d.season_id in (s_up, s_down)
       and d.number = (select max(x2.number) from public.matchdays x2 where x2.season_id = d.season_id)) = 1);
  perform t.check('Z24 Prämie aus der eigenen Vorsaison: Meister BMG und Aufsteiger UNTA nach Platz 1 ihrer Liga, Absteiger KOE nichts',
    (select amount from public.budget_ledger where season_id = s_up and club_id = t.c('BMG') and kind = 'bonus') = (select bonus_scheme[1] from public.seasons where id = u1)
    and (select amount from public.budget_ledger where season_id = s_up and club_id = t.c('UNTA') and kind = 'bonus') = (select bonus_scheme[1] from public.seasons where id = d1)
    and not exists (select 1 from public.budget_ledger where season_id = s_down and club_id = t.c('KOE') and kind = 'bonus'),
    (select string_agg(c.short_name || '=' || b.amount, ' ') from public.budget_ledger b join public.clubs c on c.id = b.club_id
      where b.season_id in (s_up, s_down) and b.kind = 'bonus'));
  perform t.check('Z25 Spielzeit läuft', (select status from public.periods where id = v_per) = 'laufend');
  update public.seasons set status = 'beendet' where period_id = v_per;
  update public.periods set status = 'beendet' where id = v_per;
  update public.clubs set is_ai = false where short_name = 'ZN12';
end $$;
