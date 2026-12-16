-- Version 0.9.6: Interviews mit Harry Hirsch
create or replace function t.iv(p_season uuid, p_club text, p_kind text) returns public.interviews language sql as $$
  select * from public.interviews where season_id = p_season and club_id = t.c(p_club) and kind = p_kind order by id limit 1 $$;
create or replace function t.ans(p_iv bigint, p_typ text) returns bigint language sql as $$
  select a.id from public.interview_answers a join public.interviews i on i.question_id = a.question_id
   where i.id = p_iv and a.typ = p_typ order by a.sort limit 1 $$;
-- alle Vereine eines Spieltags setzen (Liste Kürzel=Chancen), Rest 0, dann auswerten
create or replace function t.play(p_season uuid, k int, p_set text[]) returns void language plpgsql as $$
declare x text; c text; n int;
begin
  for x in select c2.short_name from public.season_clubs sc join public.clubs c2 on c2.id = sc.club_id where sc.season_id = p_season loop
    n := 0;
    foreach c in array p_set loop
      if split_part(c, '=', 1) = x then n := split_part(c, '=', 2)::int; end if;
    end loop;
    if t.m(p_season, k, x) is not null then
      perform t.as_('admin', format('select public.submit_chances(%L, %s, %L)', t.m(p_season, k, x), n, t.c(x)));
    end if;
  end loop;
  x := t.eval(p_season, k);
  if x not like 'Spieltag%' then raise exception 'Auswertung %: %', k, x; end if;
end $$;

do $$
declare s uuid; s2 uuid; sp uuid; x text; i public.interviews; k int; kb int; v_body text; v_id bigint; v_n int; v_exp int;
begin
  update public.seasons set status = 'beendet' where status = 'laufend';
  perform t.as_('admin', format('select public.admin_set_derbies(%L, %L, null)', t.c('BMG'), t.c('S04')));
  s := t.new_season('IV-096', array['BMG', 'S04', 'BVB', 'KOE']);
  update public.seasons set interview_min = 3, interview_bonus = '{5,3,2,1}' where id = s;

  -- Erzrivalen-Interviews beim Saisonstart
  perform t.check('I1 Erzrivalen-Interviews angelegt (je 2 Spiele)',
    (select count(*) from public.interviews where season_id = s and club_id = t.c('BMG') and kind = 'erzrivale') = 2
    and (select count(*) from public.interviews where season_id = s and club_id = t.c('S04') and kind = 'erzrivale') = 2,
    (select string_agg(kind, ',') from public.interviews where season_id = s));
  i := t.iv(s, 'BMG', 'erzrivale');
  perform t.check('I2 Frage mit Gegner', i.question = 'Derbyzeit gegen FC Schalke 04! Wie geht das Duell aus?', i.question);
  x := t.as_('bmg', format('select count(*)::text from public.my_interviews(%L) where kind = %L', t.c('BMG'), 'erzrivale'));
  perform t.check('I3 Manager sieht seine Interviews', x = '2', x);
  x := t.as_('bmg', format('select jsonb_array_length(answers)::text from public.my_interviews(%L) where kind = %L limit 1', t.c('BMG'), 'erzrivale'));
  perform t.check('I4 acht Antworten zur Auswahl', x = '8', x);
  x := t.as_('s04', format('select count(*)::text from public.my_interviews(%L)', t.c('BMG')));
  perform t.check('I5 fremde Interviews gesperrt', x like 'ERR%', x);
  x := t.as_('s04', 'select count(*)::text from public.interviews');
  perform t.check('I6 Tabelle nicht direkt lesbar', x like 'ERR%', x);
  x := t.as_('bmg', format('select public.answer_interview(%s, %s)', i.id, t.ans(i.id, 'exakt')));
  perform t.check('I7 genaues Ergebnis ohne Zahlen abgelehnt', x like 'ERR%', x);
  x := t.as_('bmg', format('select public.answer_interview(%s, %s, 1, 2)', i.id, t.ans(i.id, 'exakt')));
  perform t.check('I8 genaues Ergebnis muss ein Sieg sein', x like 'ERR%', x);
  x := t.as_('bmg', format('select public.answer_interview(%s, %s, 3, 1)', i.id, t.ans(i.id, 'exakt')));
  perform t.check('I9 genaues Ergebnis gespeichert', x = 'OK' and (select answer_text from public.interviews where id = i.id) = 'Wir gewinnen 3:1.', x);
  x := t.as_('bmg', format('select public.answer_interview(%s, %s)', i.id, t.ans(i.id, 'sieg_klar')));
  perform t.check('I10 Antwort bis zur Frist änderbar', x = 'OK' and (select answer_typ from public.interviews where id = i.id) = 'sieg_klar'
    and (select pred_own from public.interviews where id = i.id) is null, x);
  x := t.as_('s04', format('select public.answer_interview(%s, %s)', i.id, t.ans(i.id, 'remis')));
  perform t.check('I11 fremde Antwort abgelehnt', x like 'ERR%', x);

  -- Saisonverlauf: KOE verliert immer 0:1, BMG schlägt S04 3:1 im Derby
  select d.number into k from public.matchdays d join public.matches m on m.matchday_id = d.id
   where m.id = i.report_match_id;
  for kb in 1..3 loop
    if kb = k then
      perform t.play(s, kb, array['BMG=3', 'S04=1', 'BVB=1', 'KOE=0']);
    else
      perform t.play(s, kb, array['BMG=1', 'S04=1', 'BVB=1', 'KOE=0']);
    end if;
  end loop;
  if k <= 3 then
    v_body := (select body from public.match_reports where match_id = i.report_match_id);
    perform t.check('I12 Antwort im Spielbericht mit Treffer', v_body like '%„Wir gewinnen klar.“%'
      and (v_body like '%Und genau so kam es.%' or v_body like '%Gesagt, getan.%'), v_body);
    perform t.check('I13 ohne Antwort kein Text vom Gegner', v_body not like '%Trainer des FC Schalke%' and v_body not like '%Trainer der Knappen%', v_body);
    perform t.check('I14 als im Bericht markiert', (select reported from public.interviews where id = i.id));
    x := t.as_('bmg', format('select public.answer_interview(%s, %s)', i.id, t.ans(i.id, 'remis')));
    perform t.check('I15 nach der Auswertung nicht mehr änderbar', x like 'ERR%', x);
  end if;

  -- Niederlagenserie
  i := t.iv(s, 'KOE', 'niederlagenserie');
  perform t.check('I16 Niederlagenserie nach 3 Pleiten', i.id is not null and i.question = '3 Niederlagen in Folge. Wackelt Ihr Stuhl?',
    (select string_agg(kind || ':' || question, ' | ') from public.interviews where season_id = s and club_id = t.c('KOE')));
  perform t.check('I17 erscheint im nächsten Spiel', (select d.number from public.matches m join public.matchdays d on d.id = m.matchday_id where m.id = i.report_match_id) = 4);
  x := t.as_('koe', format('select public.answer_interview(%s, %s)', i.id, t.ans(i.id, 'ratlos')));
  perform t.check('I18 KOE antwortet', x = 'OK', x);
  perform t.play(s, 4, array['BMG=1', 'S04=1', 'BVB=1', 'KOE=2']);
  v_body := (select body from public.match_reports where match_id = i.report_match_id);
  perform t.check('I19 Bericht nimmt die Antwort auf', v_body like '%Mir fällt dazu nichts mehr ein.%' and v_body like '%endlich ein Sieg!%', v_body);
  perform t.check('I20 Spitzenspiel nur bei eindeutigen ersten zwei', not exists (select 1 from public.interviews where season_id = s and kind = 'spitzenspiel' and created_at < (select min(evaluated_at) from public.matchdays where season_id = s)),
    (select string_agg(kind, ',') from public.interviews where season_id = s));
  perform t.check('I21 Mindestzahl: Saisonfazit gegen Ende', exists (select 1 from public.interviews where season_id = s and kind = 'fazit'),
    (select string_agg(kind, ',') from public.interviews where season_id = s));
  perform t.check('I22 höchstens ein Interview pro Verein und Spiel',
    not exists (select 1 from public.interviews where season_id = s and kind <> 'meistertipp' group by club_id, report_match_id having count(*) > 1));

  -- Harry von Hand ansetzen
  x := t.as_('admin', format('select public.admin_interview_assign(%L, null, %L, %L)::text', t.c('BVB'), 'Wer wird Meister?', '{Wir,Die anderen}'));
  perform t.check('I23 eigene Frage angesetzt', x ~ '^\d+$', x);
  v_id := x::bigint;
  x := t.as_('admin', format('select public.admin_interview_assign(%L, null, %L, %L)::text', t.c('BVB'), 'Nur eine?', '{Ja}'));
  perform t.check('I24 eigene Frage braucht 2 Antworten', x like 'ERR%', x);
  x := t.as_('bvb', format('select public.answer_interview(%s, %s)', v_id, (select id from public.interview_answers where question_id = (select question_id from public.interviews where id = v_id) and text = 'Wir')));
  perform t.check('I25 BVB antwortet', x = 'OK', x);
  x := t.as_('admin', format('select public.admin_interview_assign(%L, null, %L, %L)::text', t.c('BVB'), 'Noch was?', '{A,B}'));
  perform t.check('I26 beantwortetes Interview wird nicht überschrieben', x like 'ERR%', x);
  x := t.as_('bvb', format('select public.admin_interview_assign(%L, null, %L, %L)::text', t.c('BMG'), 'Hack?', '{A,B}'));
  perform t.check('I27 nur der Admin setzt Harry an', x like 'ERR%', x);
  perform t.play(s, 5, array['BMG=1', 'S04=1', 'BVB=1', 'KOE=1']);
  perform t.check('I28 eigene Frage im Bericht', exists (select 1 from public.match_reports where season_id = s and body like '%Auf die Frage des Kuriers „Wer wird Meister?“%„Wir“%'),
    (select string_agg(body, ' || ') from public.match_reports where season_id = s and body like '%Kuriers%'));
  x := t.as_('admin', format('select count(*)::text from public.admin_interviews(%L)', s));
  perform t.check('I29 Übersicht für den Admin', x::int >= 5, x);
  perform t.play(s, 6, array['BMG=1', 'S04=1', 'BVB=1', 'KOE=1']);
  perform t.as_('admin', format('select public.admin_finish_season(%L)', s));

  -- Interview-Regeln
  sp := t.as_('admin', format('select public.admin_create_season(%L)::text', 'IV-096b'))::uuid;
  x := t.as_('admin', format('select public.admin_set_interview_rules(%L, 5, 3, null)', sp));
  perform t.check('I30 Min größer Max abgelehnt', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_set_interview_rules(%L, 2, 6, %L)', sp, '{1,2,1,0}'));
  perform t.check('I31 aufsteigende Prämie abgelehnt', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_set_interview_rules(%L, 2, 6, %L)', sp, '{4,3,2,1}'));
  perform t.check('I32 Regeln gespeichert', x = 'OK' and (select interview_bonus from public.seasons where id = sp) = '{4,3,2,1}', x);
  x := t.as_('admin', format('select public.admin_set_interview_rules(%L, 2, 6, %L)', s, '{4,3,2,1}'));
  perform t.check('I33 nach dem Start nicht mehr änderbar', x like 'ERR%', x);

  -- Saison 2: Prämie auszahlen, hohe Niederlage
  foreach x in array array['BMG', 'S04', 'BVB', 'KOE'] loop
    perform t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', sp, t.c(x)));
  end loop;
  perform t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L, %L)::text', sp, current_date + 1, '{2,5}', '20:00'));
  x := t.as_('admin', format('select public.admin_start_season(%L, %L)', sp, s));
  perform t.check('I34 Saison 2 gestartet', x = 'OK', x);
  update public.matchdays set deadline = now() + number * interval '1 day' where season_id = sp;
  select count(*) filter (where answer_id is not null) * 100 / count(*) into v_n from public.interviews where season_id = s and club_id = t.c('KOE');
  v_exp := case when v_n >= 100 then 5 when v_n >= 75 then 3 when v_n >= 50 then 2 when v_n >= 25 then 1 else 0 end;
  perform t.check('I35 Interview-Prämie für KOE', coalesce((select sum(amount) from public.budget_ledger where season_id = sp and club_id = t.c('KOE') and reason like 'Interview-Prämie%'), 0) = v_exp,
    v_n || '% → ' || v_exp || ' / ' || coalesce((select string_agg(reason || '=' || amount, ',') from public.budget_ledger where season_id = sp and club_id = t.c('KOE') and kind = 'bonus'), '-'));
  perform t.check('I36 ohne Interviews keine Prämie', not exists (select 1 from public.budget_ledger where season_id = sp and reason like 'Interview-Prämie%'
    and club_id in (select club_id from public.season_clubs where season_id = sp and club_id not in (select club_id from public.interviews where season_id = s))));

  -- Meistertipp ab Saison 2
  perform t.check('I45 Meistertipp für alle angelegt', (select count(*) from public.interviews where season_id = sp and kind = 'meistertipp') = 4);
  foreach x in array array['BMG', 'S04', 'BVB'] loop
    perform t.as_(lower(x), format('select public.answer_meistertipp(%s, %L)', (t.iv(sp, x, 'meistertipp')).id, t.c('BMG')));
  end loop;
  x := t.as_('koe', format('select public.answer_meistertipp(%s, %L)', (t.iv(sp, 'KOE', 'meistertipp')).id, t.c('BVB')));
  perform t.check('I46 Tipp abgegeben', x = 'OK', x);
  x := t.as_('koe', format('select public.answer_meistertipp(%s, %L)', (t.iv(sp, 'BMG', 'meistertipp')).id, t.c('KOE')));
  perform t.check('I47 fremder Tipp gesperrt', x like 'ERR%', x);
  x := t.as_('bmg', format('select coalesce(public.meistertipp_result(%L)::text, %L)', sp, 'leer'));
  perform t.check('I48 Ergebnis erst nach Spieltag 1', x = 'leer', x);
  x := t.as_('bmg', format('select jsonb_array_length(answers)::text || (answers -> 0 ->> %L) from public.my_interviews(%L) where kind = %L', 'text', t.c('BMG'), 'meistertipp'));
  perform t.check('I49 Auswahl aller Vereine, eigener zuerst', x = '4Wir, natürlich!', x);
  select d.number into k from public.matchdays d join public.matches m on m.matchday_id = d.id
   where d.season_id = sp and t.c('BVB') in (m.home_club_id, m.away_club_id) and t.c('KOE') in (m.home_club_id, m.away_club_id) order by d.number limit 1;
  -- Spieltag 1: KOE versäumt die Abgabe
  foreach x in array array['BMG', 'S04', 'BVB'] loop
    if t.m(sp, 1, x) is not null then
      perform t.as_('admin', format('select public.submit_chances(%L, %s, %L)', t.m(sp, 1, x), case when k = 1 and x = 'BVB' then 5 else 0 end, t.c(x)));
    end if;
  end loop;
  perform t.eval(sp, 1);
  x := t.as_('bmg', format('select public.meistertipp_result(%L)::text', sp));
  perform t.check('I50 Favorit nach Spieltag 1, Tipp ohne Abgabe zählt nicht', x like '%"tips": 3%' and x like '%Die Liga hat einen Favoriten%' and x like '%3 von 3 Trainern tippen auf die Fohlen%', x);
  perform t.check('I51 versäumte Abgabe: Tipp gilt als nicht gegeben', (t.iv(sp, 'KOE', 'meistertipp')).answered_at is null);
  for kb in 2..k loop
    if kb = k then perform t.play(sp, kb, array['BVB=5']); else perform t.play(sp, kb, array[]::text[]); end if;
  end loop;
  i := t.iv(sp, 'KOE', 'niederlage_hoch');
  perform t.check('I37 hohe Niederlage: Frage an KOE', i.id is not null and i.question like '%0:5 gegen Borussia Dortmund%',
    (select string_agg(kind || ':' || question, ' | ') from public.interviews where season_id = sp));
  perform t.check('I38 hoher Sieg: Frage an BVB', (t.iv(sp, 'BVB', 'sieg_hoch')).question like '%5:0 gegen 1. FC Köln%');
  x := t.as_('koe', format('select public.answer_interview(%s, %s)', i.id, t.ans(i.id, 'kampf')));
  kb := (select d.number from public.matches m join public.matchdays d on d.id = m.matchday_id where m.id = i.report_match_id);
  perform t.play(sp, kb, array['KOE=1']);
  v_body := (select body from public.match_reports where match_id = i.report_match_id);
  perform t.check('I39 Wiedergutmachung im nächsten Bericht', v_body like '%Wir fordern Wiedergutmachung.%' and v_body like '%Die geforderte Wiedergutmachung gelang.%', v_body);

  -- KI-Vereine bekommen keine Interviews
  update public.clubs set is_ai = true where short_name = 'S04';
  x := t.as_('admin', format('select public.admin_interview_assign(%L, null, %L, %L)::text', t.c('S04'), 'Frage?', '{A,B}'));
  perform t.check('I40 kein Interview für KI-Vereine', x like 'ERR%', x);
  update public.clubs set is_ai = false where short_name = 'S04';

  -- Katalog
  x := t.as_('admin', 'select jsonb_array_length(public.admin_interview_catalog() -> ''questions'')::text');
  perform t.check('I41 Katalog mit 12 Fragen', x = '12', x);
  x := t.as_('admin', format('select public.admin_iv_save_answer(null, %s, %L, %L)::text', (select id from public.interview_questions where kind = 'derby' limit 1), 'Wir gewinnen ganz sicher', 'exakt'));
  perform t.check('I42 exakt braucht {S}', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_iv_save_answer(null, %s, %L, %L)::text', (select id from public.interview_questions where kind = 'derby' limit 1), 'Das wird eng.', 'sieg_knapp'));
  perform t.check('I43 neue Antwort im Katalog', x ~ '^\d+$', x);
  x := t.as_('bmg', 'select public.admin_interview_catalog()::text');
  perform t.check('I44 Katalog nur für Admin', x like 'ERR%', x);
  update public.seasons set status = 'beendet' where id = sp;
  perform t.check('I52 Meisterbericht löst den Meistertipp auf', exists (select 1 from public.season_reports where season_id = sp and body like '%Vor der Saison hatte%'),
    (select body from public.season_reports where season_id = sp));
end $$;
