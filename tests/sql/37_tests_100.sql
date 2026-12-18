-- Version 1.0: Mitglieder löschen, Vereinsübernahme, Chat, Rückmeldungen, Schlagzeilen Meister/Neuling
insert into auth.users (email) values ('weg@x.de'), ('antrag1@x.de'), ('antrag2@x.de'), ('chatter@x.de');

do $$
declare x text; v_club uuid; v_req bigint; v_req2 bigint; v_msg bigint; s uuid; s2 uuid; k int; r record; v_ok boolean;
begin
  -- ---------- Mitglied löschen ----------
  x := t.as_('weg', format('select public.create_my_club(%L, %L, %L)::text', 'Weggezogen FC', 'WEG', '{#123456}'));
  v_club := t.c('WEG');
  perform t.check('M1 Testverein gegründet', v_club is not null, x);
  insert into auth.identities (user_id, provider) values (t.u('weg'), 'email');
  insert into auth.sessions (user_id) values (t.u('weg'));
  insert into public.news (title, body, until_kind) values ('Testmeldung', 'Text', 'dauerhaft');
  perform t.as_('weg', format('select public.add_comment(%L, %L, %L)', 'meldung', (select max(id) from public.news)::text, 'Tschüss!'));

  x := t.as_('bmg', format('select public.admin_delete_member(%L, %L)', t.u('weg'), 'Test'));
  perform t.check('M2 nur Admin darf löschen', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_delete_member(%L, %L)', t.u('weg'), ''));
  perform t.check('M3 Grund ist Pflicht', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_delete_member(%L, %L)', t.u('admin'), 'x'));
  perform t.check('M4 sich selbst löschen abgelehnt', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_delete_member(%L, %L)', t.u('weg'), 'Wunsch des Mitglieds'));
  perform t.check('M5 Mitglied gelöscht', x = 'OK', x);
  perform t.check('M6 Verein bleibt, ist frei und abgemeldet',
    (select manager_id is null and not registered from public.clubs where id = v_club));
  perform t.check('M7 Anmeldung gesperrt, E-Mail frei',
    (select email like 'geloescht+%@chancenliga.invalid' and banned_until = 'infinity' from auth.users where id = (select user_id from public.profiles where display_name = 'weg'))
    and not exists (select 1 from auth.users where email = 'weg@x.de'));
  perform t.check('M8 Identitäten und Sitzungen entfernt',
    not exists (select 1 from auth.identities i join public.profiles p on p.user_id = i.user_id where p.display_name = 'weg')
    and not exists (select 1 from auth.sessions i join public.profiles p on p.user_id = i.user_id where p.display_name = 'weg'));
  x := t.as_('bmg', format('select string_agg(author, '','') from public.comments_list(%L, %L)', 'meldung', array[(select max(id) from public.news)::text]));
  perform t.check('M9 Kommentar bleibt mit Hinweis', x = 'weg (ehemalig)', x);
  x := t.as_('admin', 'select count(*)::text from public.admin_members() where display_name = ''weg''');
  perform t.check('M10 nicht mehr in der Mitgliederliste', x = '0', x);
  perform t.check('M11 im Protokoll', exists (select 1 from public.change_log where action = 'mitglied_geloescht'));
  insert into auth.users (email) values ('weg@x.de');
  perform t.check('M12 Neuregistrierung mit derselben Adresse möglich', (select count(*) from public.profiles where display_name = 'weg') = 2);

  -- ---------- Vereinsübernahme ----------
  x := t.as_('antrag1', format('select public.request_club(%L)', t.c('BMG')));
  perform t.check('V1 Verein mit Manager nicht beantragbar', x like 'ERR%', x);
  x := t.as_('antrag1', format('select public.request_club(%L)', (select id from public.clubs where is_ai limit 1)));
  perform t.check('V2 KI-Verein nicht beantragbar', x like 'ERR%' or not exists (select 1 from public.clubs where is_ai), x);
  x := t.as_('antrag1', format('select public.request_club(%L)', v_club));
  perform t.check('V3 Antrag gestellt', x = 'OK', x);
  x := t.as_('antrag1', format('select public.request_club(%L)', v_club));
  perform t.check('V4 nur ein offener Antrag', x like 'ERR%', x);
  x := t.as_('antrag2', format('select public.request_club(%L)', v_club));
  perform t.check('V5 zweiter Bewerber darf beantragen', x = 'OK', x);
  x := t.as_('antrag1', 'select status from public.my_club_request()');
  perform t.check('V6 eigener Antrag sichtbar', x = 'offen', x);
  x := t.as_('antrag1', 'select count(*)::text from public.admin_club_requests()');
  perform t.check('V7 Antragsliste nur für Admin', x like 'ERR%', x);
  x := t.as_('admin', 'select count(*)::text from public.admin_club_requests()');
  perform t.check('V8 Admin sieht zwei Anträge', x = '2', x);
  select id into v_req from public.club_requests where user_id = t.u('antrag1') and status = 'offen';
  select id into v_req2 from public.club_requests where user_id = t.u('antrag2') and status = 'offen';
  x := t.as_('admin', format('select public.admin_decide_club_request(%s, true, null)', v_req));
  perform t.check('V9 Antrag angenommen: Manager gesetzt, Name und Farben bleiben',
    x = 'OK' and (select manager_id = t.u('antrag1') and name = 'Weggezogen FC' and colors = '{#123456}' from public.clubs where id = v_club), x);
  perform t.check('V10 zweiter Antrag automatisch abgelehnt',
    (select status = 'abgelehnt' and reason = 'Verein wurde vergeben' from public.club_requests where id = v_req2));
  x := t.as_('admin', format('select public.admin_decide_club_request(%s, true, null)', v_req2));
  perform t.check('V11 entschiedener Antrag nicht nochmal', x like 'ERR%', x);
  x := t.as_('antrag1', format('select public.request_club(%L)', t.c('BMG')));
  perform t.check('V12 mit Verein kein weiterer Antrag', x like 'ERR%', x);
  perform t.check('V13 Übernahme im Protokoll', exists (select 1 from public.change_log where action = 'verein_uebernommen'));
  -- Ablehnen
  update public.clubs set manager_id = null where id = v_club;
  update public.clubs set manager_id = null where manager_id = t.u('antrag1');
  x := t.as_('antrag2', format('select public.request_club(%L)', v_club));
  select id into v_req2 from public.club_requests where user_id = t.u('antrag2') and status = 'offen';
  x := t.as_('admin', format('select public.admin_decide_club_request(%s, false, %L)', v_req2, 'Bitte erst melden'));
  perform t.check('V14 Ablehnung mit Grund', (select status = 'abgelehnt' and reason = 'Bitte erst melden' from public.club_requests where id = v_req2), x);
  x := t.as_('antrag2', format('select public.request_club(%L)', v_club));
  x := t.as_('antrag2', 'select public.withdraw_club_request()');
  perform t.check('V15 Antrag zurückziehen', x = 'OK' and (select status from public.club_requests where user_id = t.u('antrag2') order by id desc limit 1) = 'zurueckgezogen', x);

  -- ---------- Chat ----------
  x := t.as_('chatter', 'select public.chat_send(''welt'', ''Hallo Welt'')::text');
  perform t.check('C1 Weltchat für alle Mitglieder', x ~ '^\d+$', x);
  x := t.as_('chatter', 'select public.chat_send(''liga'', ''Hallo Liga'')::text');
  perform t.check('C2 Ligachat nur für Manager', x like 'ERR%', x);
  x := t.as_('bmg', 'select public.chat_send(''liga'', ''Moin Liga'')::text');
  v_msg := x::bigint;
  perform t.check('C3 Manager schreibt im Ligachat', x ~ '^\d+$', x);
  x := t.as_('chatter', 'select count(*)::text from public.chat_list(''liga'')');
  perform t.check('C4 Ligachat nicht lesbar ohne Verein', x like 'ERR%', x);
  x := t.as_('s04', 'select author || '': '' || body from public.chat_list(''liga'') limit 1');
  perform t.check('C5 Ligachat lesen mit Autor', x = 'bmg: Moin Liga', x);
  x := t.as_('s04', format('select public.chat_delete(%s)', v_msg));
  perform t.check('C6 fremde Nachricht nicht löschbar', x like 'ERR%', x);
  x := t.as_('bmg', 'select public.chat_send(''welt'', ''   '')');
  perform t.check('C7 leere Nachricht abgelehnt', x like 'ERR%', x);
  x := t.as_('bmg', format('select public.chat_send(''welt'', %L)', repeat('x', 501)));
  perform t.check('C8 zu lange Nachricht abgelehnt', x like 'ERR%', x);
  x := t.as_('admin', format('select public.chat_delete(%s)', v_msg));
  perform t.check('C9 Admin löscht jede Nachricht', x = 'OK' and not exists (select 1 from public.chat_messages where id = v_msg), x);
  x := t.as_('chatter', 'select count(*)::text from public.chat_messages');
  perform t.check('C10 Tabelle nicht direkt lesbar', x like 'ERR%', x);
  insert into public.chat_messages (channel, user_id, body, created_at) values ('welt', t.u('bmg'), 'alt', now() - interval '31 days');
  x := t.as_('bmg', 'select count(*)::text from public.chat_list(''welt'') where body = ''alt''');
  perform t.check('C11 ältere Nachrichten werden nicht gezeigt', x = '0', x);
  k := public._chat_cleanup();
  perform t.check('C12 Aufräumen nach 30 Tagen', k >= 1 and not exists (select 1 from public.chat_messages where body = 'alt'), k::text);
  x := t.as_('admin', format('select public.admin_delete_member(%L, %L)', t.u('chatter'), 'Test'));
  x := t.as_('chatter', 'select public.chat_send(''welt'', ''noch da?'')');
  perform t.check('C13 gelöschte Mitglieder schreiben nicht mehr', x like 'ERR%', x);
  x := t.as_('bmg', 'select author from public.chat_list(''welt'') where body = ''Hallo Welt''');
  perform t.check('C14 alte Nachricht mit Hinweis „ehemalig“', x = 'chatter (ehemalig)', x);

  -- ---------- Rückmeldungen ----------
  x := t.as_('s04', 'select public.feedback_send(''Bitte mehr Statistiken'')');
  perform t.check('F1 Rückmeldung senden', x = 'OK', x);
  x := t.as_('s04', 'select count(*)::text from public.admin_feedback()');
  perform t.check('F2 Liste nur für Admin', x like 'ERR%', x);
  x := t.as_('admin', 'select display_name || '': '' || body from public.admin_feedback() limit 1');
  perform t.check('F3 Admin liest Rückmeldung', x = 's04: Bitte mehr Statistiken', x);
  x := t.as_('admin', format('select public.admin_feedback_done(%s, true)', (select max(id) from public.feedback)));
  perform t.check('F4 als erledigt markieren', x = 'OK' and (select done_at is not null from public.feedback order by id desc limit 1), x);
  for k in 1 .. 4 loop perform t.as_('s04', format('select public.feedback_send(%L)', 'Nr ' || k)); end loop;
  x := t.as_('s04', 'select public.feedback_send(''zu viel'')');
  perform t.check('F5 höchstens fünf pro Tag', x like 'ERR%', x);
  x := t.as_('s04', 'select public.feedback_send('''')');
  perform t.check('F6 leere Rückmeldung abgelehnt', x like 'ERR%', x);

  -- ---------- Admin-Hinweise auch an ein Spielkonto ----------
  insert into public.push_subscriptions (user_id, endpoint, p256dh, auth) values
    (t.u('admin'), 'https://push.test/admin', repeat('k', 60), repeat('a', 16)), (t.u('bvb'), 'https://push.test/bvb', repeat('k', 60), repeat('a', 16)), (t.u('koe'), 'https://push.test/koe', repeat('k', 60), repeat('a', 16));
  x := t.as_('bvb', format('select public.admin_push_cc_set(%L)', t.u('bvb')));
  perform t.check('A1 nur Admin darf festlegen', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_push_cc_set(%L)', t.u('admin')));
  perform t.check('A2 eigenes Admin-Konto abgelehnt', x like 'ERR%', x);
  x := t.as_('bvb', 'select public.push_admin_cc_active()::text');
  perform t.check('A3 vorher kein Empfänger', x = 'false', x);
  x := t.as_('admin', format('select public.admin_push_cc_set(%L)', t.u('bvb')));
  perform t.check('A4 Spielkonto eingetragen', x = 'OK', x);
  x := t.as_('admin', 'select public.admin_push_cc_get() ->> ''display_name''');
  perform t.check('A5 Admin sieht Eintrag', x = 'bvb', x);
  x := t.as_('bvb', 'select public.push_admin_cc_active()::text');
  perform t.check('A6 Spielkonto weiß davon, ohne Admin zu sein', x = 'true' and not (select is_admin from public.profiles where user_id = t.u('bvb')), x);
  x := t.as_('bvb', 'select count(*)::text from public.admin_feedback()');
  perform t.check('A7 Spielkonto bekommt keine Admin-Rechte', x like 'ERR%', x);
  delete from public.push_queue;
  perform t.as_('koe', 'select public.feedback_send(''Hinweis-Test'')');
  perform t.check('A8 Rückmeldung geht an Admin und Spielkonto',
    (select count(*) from public.push_queue where kind = 'registrierung' and user_id in (t.u('admin'), t.u('bvb'))) = 2,
    (select string_agg(user_id::text, ',') from public.push_queue));
  delete from public.push_queue;
  perform t.as_('bvb', 'select public.feedback_send(''eigene Rückmeldung'')');
  perform t.check('A9 eigene Rückmeldung nicht an sich selbst',
    exists (select 1 from public.push_queue where user_id = t.u('admin'))
    and not exists (select 1 from public.push_queue where user_id = t.u('bvb')));
  delete from public.push_queue;
  insert into auth.users (email) values ('neu-cc@x.de');
  perform t.check('A10 Registrierung geht an Admin und Spielkonto',
    (select count(*) from public.push_queue where kind = 'registrierung' and title = 'Neue Registrierung') = 2);
  delete from public.push_queue;
  perform t.as_('bvb', 'select public.push_set(''registrierung'', false)');
  perform t.as_('koe', 'select public.feedback_send(''nochmal'')');
  perform t.check('A11 Spielkonto kann Admin-Hinweise abschalten',
    not exists (select 1 from public.push_queue where user_id = t.u('bvb')) and exists (select 1 from public.push_queue where user_id = t.u('admin')));
  perform t.as_('bvb', 'select public.push_set(''registrierung'', true)');
  x := t.as_('admin', 'select public.admin_push_cc_set(null)');
  delete from public.push_queue;
  perform t.as_('koe', 'select public.feedback_send(''zuletzt'')');
  perform t.check('A12 Eintrag entfernt: nur noch Admin',
    x = 'OK' and not exists (select 1 from public.admin_push_cc)
    and not exists (select 1 from public.push_queue where user_id = t.u('bvb')) and exists (select 1 from public.push_queue where user_id = t.u('admin')));
  x := t.as_('bvb', 'select count(*)::text from public.admin_push_cc');
  perform t.check('A13 Tabelle für Spieler nicht lesbar', x like 'ERR%', x);
  delete from public.push_subscriptions where endpoint like 'https://push.test/%';

  -- ---------- Schlagzeilen Meister und Liganeuling ----------
  update public.seasons set status = 'beendet' where status = 'laufend';
  s := t.new_season('MEISTER-ALT', array['BMG', 'S04', 'BVB', 'KOE']);
  for k in 1 .. 6 loop perform t.play(s, k, array['BMG=5']); end loop;
  x := t.as_('admin', format('select public.admin_finish_season(%L)', s));
  perform t.check('S1 Vorsaison beendet, BMG Meister', x not like 'ERR%' and (select club_id from public.league_table(s) where rank = 1) = t.c('BMG'), x);
  x := t.as_('admin', format('select public.admin_create_club(%L, %L, %L)::text', 'Neuling United', 'NEULG', '{#00aa00}'));
  s2 := t.new_season('MEISTER-NEU', array['BMG', 'S04', 'BVB', 'NEULG']);
  perform t.play(s2, 1, array['BMG=1', 'NEULG=2']);
  v_ok := true;
  for r in select m.id, m.home_club_id, m.away_club_id, mr.category, mr.weight, mr.headline, mr.body
             from public.matches m join public.match_reports mr on mr.match_id = m.id
            where m.matchday_id = t.md(s2, 1) loop
    if t.c('BMG') in (r.home_club_id, r.away_club_id) then
      v_ok := v_ok and r.category like 'meister\_%' and r.weight = 99;
    elsif t.c('NEULG') in (r.home_club_id, r.away_club_id) then
      v_ok := v_ok and r.category like 'neuling\_%' and r.weight = 99;
    end if;
    v_ok := v_ok and r.headline not like '%{%' and r.body not like '%{%';
  end loop;
  perform t.check('S2 Spieltag 1: Meister- und Neuling-Schlagzeilen mit Gewicht 99', v_ok,
    (select string_agg(category || '/' || weight || ': ' || headline, ' | ') from public.match_reports where matchday_id = t.md(s2, 1)));
  perform t.play(s2, 2, array['BVB=7']);
  perform t.play(s2, 3, array['S04=1']);
  perform t.play(s2, 4, array['BMG=1']);
  perform t.play(s2, 5, array['BMG=1']);
  perform t.play(s2, 6, array['BMG=1', 'NEULG=1']);
  perform t.check('S3 Gewicht sinkt bis Spieltag 5 (71)',
    not exists (select 1 from public.match_reports mr join public.matchdays d on d.id = mr.matchday_id
                 where d.season_id = s2 and (mr.category like 'meister\_%' or mr.category like 'neuling\_%')
                   and mr.weight <> 99 - (d.number - 1) * 7),
    (select string_agg(d.number || ':' || category || '/' || weight, ' ') from public.match_reports mr join public.matchdays d on d.id = mr.matchday_id where d.season_id = s2));
  perform t.check('S4 ab Spieltag 6 keine Meister-/Neuling-Schlagzeile',
    not exists (select 1 from public.match_reports mr where mr.matchday_id = t.md(s2, 6) and (mr.category like 'meister\_%' or mr.category like 'neuling\_%')));
end $$;

-- ---------- Schlagzeilen Sensation und Verfolgerduell ----------
create function t.set_by_strength(p_season uuid, p_upto int, p_order uuid[]) returns void language plpgsql as $$
declare m record;
begin
  for m in select x.id, x.home_club_id h, x.away_club_id a from public.matches x join public.matchdays d on d.id = x.matchday_id
            where d.season_id = p_season and d.number <= p_upto loop
    update public.matches set
      home_goals = case when array_position(p_order, m.h) < array_position(p_order, m.a) then 1 else 0 end,
      away_goals = case when array_position(p_order, m.h) < array_position(p_order, m.a) then 0 else 1 end
     where id = m.id;
  end loop;
  update public.matchdays d set evaluated_at = now() - make_interval(days => 100 - d.number)
   where d.season_id = p_season and d.number <= p_upto;
end $$;

do $$
declare s uuid; m3 record; m5 record; o uuid[]; x jsonb; v_ok boolean := true; c text;
begin
  update public.seasons set status = 'beendet' where status = 'laufend';
  s := t.new_season('TABELLE', array['BMG', 'S04', 'BVB', 'KOE']);
  select x.* into m3 from public.matches x where x.matchday_id = t.md(s, 3) limit 1;
  -- Heim = Letzter, Gast = Erster vor Spieltag 3
  o := array[m3.away_club_id] || array(select c2 from unnest(array[t.c('BMG'), t.c('S04'), t.c('BVB'), t.c('KOE')]) c2
                                        where c2 not in (m3.home_club_id, m3.away_club_id)) || array[m3.home_club_id];
  perform t.set_by_strength(s, 2, o);
  x := public._table_report(t.md(s, 3), m3.id, m3.home_club_id);
  perform t.check('T1 Letzter schlägt Ersten ab Spieltag 3: Sensation', x -> 'cats' ->> 0 = 'sensation' and (x -> 'vars' ->> 'PL')::int = 2, x::text);
  x := public._table_report(t.md(s, 3), m3.id, m3.away_club_id);
  perform t.check('T2 Erster schlägt Letzten: keine Sensation', x = '{}', x::text);
  x := public._table_report(t.md(s, 3), m3.id, null);
  perform t.check('T3 Remis Letzter gegen Ersten: keine Sensation', x = '{}', x::text);
  perform t.check('T4 Spieltag 2: noch keine Sensation', public._table_report(t.md(s, 2),
    (select id from public.matches where matchday_id = t.md(s, 2) limit 1), (select home_club_id from public.matches where matchday_id = t.md(s, 2) limit 1)) = '{}');

  select x.* into m5 from public.matches x where x.matchday_id = t.md(s, 5) limit 1;
  o := array(select c2 from unnest(array[t.c('BMG'), t.c('S04'), t.c('BVB'), t.c('KOE')]) c2 where c2 not in (m5.home_club_id, m5.away_club_id));
  o := array[o[1], m5.home_club_id, m5.away_club_id, o[2]];
  perform t.set_by_strength(s, 4, o);
  x := public._table_report(t.md(s, 5), m5.id, m5.away_club_id);
  perform t.check('T5 Zweiter gegen Dritten ab Spieltag 5: Verfolgerduell', x -> 'cats' ->> 0 = 'verfolgerduell', x::text);
  x := public._table_report(t.md(s, 5), m5.id, null);
  perform t.check('T6 Verfolgerduell remis', x -> 'cats' ->> 0 = 'verfolgerduell_remis', x::text);
  perform t.check('T7 Serien vor Spieltag 5: Erster 4 Siege, Letzter 4 Niederlagen',
    public._streak_before(s, o[1], t.md(s, 5), true) = 4 and public._streak_before(s, o[4], t.md(s, 5), false) = 4);

  for c in select jsonb_object_keys(public._report_texts_table()) loop
    v_ok := v_ok and not exists (
      select 1 from jsonb_array_elements_text((public._report_texts_table() -> c -> 'h') || (public._report_texts_table() -> c -> 'b')) tx
       where public._fill(tx, public._club_vars('W', t.c('BMG')) || public._club_vars('L', t.c('S04')) || public._club_vars('H', t.c('BMG'))
               || public._club_vars('A', t.c('S04')) || jsonb_build_object('E', '2:1', 'EL', '1:2', 'ER', '1:1', 'PL', 3, 'SR', 4)) ~ '[{}]');
  end loop;
  perform t.check('T8 alle Texte vollständig ausgefüllt', v_ok);
  perform t.check('T9 Sensation wiegt mehr als Schützenfest',
    (public._report_texts_table() -> 'sensation' ->> 'w')::int > coalesce(((public._report_texts() || public._report_texts_extra()) -> 'schuetzenfest' ->> 'w')::int, 0));
end $$;

-- ---------- Passwort vergessen (Anfrage an die Ligaleitung) ----------
create function t.as_anon(p_sql text) returns text language plpgsql as $$
declare v text;
begin
  begin
    perform set_config('request.jwt.claim.sub', '', true);
    perform set_config('role', 'anon', true);
    execute p_sql into v;
    perform set_config('role', 'postgres', true);
    return coalesce(nullif(v, ''), 'OK');
  exception when others then
    perform set_config('role', 'postgres', true);
    return 'ERR: ' || sqlerrm;
  end;
end $$;
do $$
declare x text; n int;
begin
  delete from public.push_queue; delete from public.feedback;
  insert into public.push_subscriptions (user_id, endpoint, p256dh, auth) values
    (t.u('admin'), 'https://push.test/pw-admin', repeat('k', 60), repeat('a', 16)),
    (t.u('bvb'), 'https://push.test/pw-bvb', repeat('k', 60), repeat('a', 16));
  x := t.as_anon('select public.password_help(''BVB@x.de'')');
  perform t.check('P1 ohne Anmeldung, Groß-/Kleinschreibung egal: Anfrage angelegt', x = 'OK'
    and (select count(*) from public.feedback where user_id = t.u('bvb') and body like 'Passwort vergessen%') = 1, x);
  perform t.check('P2 Admin bekommt Push mit Name und Verein',
    exists (select 1 from public.push_queue where user_id = t.u('admin') and title like 'Passwort vergessen: bvb (%'),
    (select string_agg(title, ' | ') from public.push_queue));
  perform t.check('P3 der Betroffene selbst bekommt keinen Push', not exists (select 1 from public.push_queue where user_id = t.u('bvb')));
  perform t.as_anon('select public.password_help(''bvb@x.de'')');
  perform t.check('P4 höchstens eine Anfrage pro Stunde', (select count(*) from public.feedback where user_id = t.u('bvb')) = 1);
  x := t.as_anon('select public.password_help(''gibtsnicht@x.de'')');
  n := (select count(*) from public.feedback);
  perform t.check('P5 unbekannte Adresse: gleiche Antwort, nichts angelegt', x = 'OK' and n = 1, x);
  x := t.as_anon('select public.password_help(null)');
  perform t.check('P6 leere Eingabe: kein Fehler', x = 'OK', x);
  perform t.check('P7 Anfrage steht in den Rückmeldungen des Admins',
    t.as_('admin', 'select count(*)::text from public.admin_feedback() where body like ''Passwort vergessen%''') = '1');
  delete from public.push_subscriptions where endpoint like 'https://push.test/pw-%';
end $$;

-- Von Hand zugewiesenes Interview bekommt die Daten des letzten Spiels
do $$
declare s uuid; x text; v_opp uuid; v_q bigint; v_text text; v_origin uuid;
begin
  update public.seasons set status = 'beendet' where status <> 'beendet';
  s := t.new_season('HARRY-HAND', array['BMG', 'S04', 'BVB', 'KOE']);
  perform t.play(s, 1, array['BMG=5']);
  select case when m.home_club_id = t.c('BMG') then m.away_club_id else m.home_club_id end into v_opp
    from public.matches m join public.matchdays d on d.id = m.matchday_id
   where d.season_id = s and d.number = 1 and t.c('BMG') in (m.home_club_id, m.away_club_id);
  select id into v_q from public.interview_questions where kind = 'niederlage_hoch' and active limit 1;
  x := t.as_('admin', format('select public.admin_interview_assign(%L, %s)::text', v_opp, v_q));
  select question, origin_match_id into v_text, v_origin from public.interviews where id = x::bigint;
  perform t.check('H1 Frage enthält Ergebnis und Gegner des letzten Spiels',
    v_text not like '%{%' and v_text like '%0:5%' and v_text like '%' || (select name from public.clubs where id = t.c('BMG')) || '%', coalesce(v_text, x));
  perform t.check('H2 Ursprungsspiel gesetzt', v_origin is not null);
end $$;
