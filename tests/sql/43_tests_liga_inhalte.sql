-- Version 1.5, Teil 6: Meldungen, Umfragen, Kommentare und Chats je Liga
do $$
declare x text; v_l1 uuid; v_l2 uuid; s1 uuid; s2 uuid; v_news bigint; v_poll bigint; v_opt bigint; v_rep uuid;
begin
  select id into v_l1 from public.leagues where name = 'Chancenliga';
  select id into v_l2 from public.leagues where name = '2. Chancenliga';
  update public.seasons set status = 'beendet' where status <> 'beendet';
  update public.periods set status = 'beendet' where status <> 'beendet';
  update public.clubs set registered = false;
  s1 := t.new_season_in('INH-OBEN', array['BMG', 'S04', 'BVB', 'UNTA'], v_l1);
  s2 := t.new_season_in('INH-UNTEN', array['KOE', 'UNTB', 'UNTC', 'UNTD'], v_l2);
  perform t.as_('admin', format('select public.admin_set_league_admin(%L, %L, true)', v_l2, t.u('koe')));

  -- Meldungen
  x := t.as_('koe', format('select public.admin_save_news(null, %L, %L, %L, null, null, %L)::text', 'Nachricht Unten', 'Text', 'dauerhaft', v_l2));
  perform t.check('I1 Liga-Admin veröffentlicht Meldung seiner Liga', x not like 'ERR%', x);
  v_news := x::bigint;
  x := t.as_('koe', format('select public.admin_save_news(null, %L, %L, %L, null, null, %L)::text', 'Nachricht Oben', 'Text', 'dauerhaft', v_l1));
  perform t.check('I2 nicht für eine fremde Liga', x like 'ERR%', x);
  x := t.as_('koe', format('select public.admin_save_news(null, %L, %L)::text', 'Für alle', 'Text'));
  perform t.check('I3 Meldung für alle Ligen nur Haupt-Admin', x like 'ERR%', x);
  x := t.as_('admin', format('select public.admin_save_news(null, %L, %L)::text', 'Für alle', 'Text'));
  perform t.check('I4 Haupt-Admin: Meldung für alle wie bisher', x not like 'ERR%' and (select league_id from public.news where id = x::bigint) is null, x);
  x := t.as_('koe', format('select public.admin_delete_news(%L)', x::bigint));
  perform t.check('I5 Liga-Admin löscht keine Meldung für alle', x like 'ERR%', x);
  perform t.check('I6 alle können Meldungen anderer Ligen lesen',
    t.as_('bmg', format('select count(*)::text from public.news where id = %L', v_news)) = '1');

  -- Umfragen
  x := t.as_('koe', format('select public.admin_save_poll(%L, %L, false, %L, null, %L, null, %L, %L)::text',
    'Wer steigt auf?', '{KOE,UNTB}', 'dauerhaft', 'dauerhaft', s2, v_l2));
  perform t.check('I7 Liga-Admin erstellt Umfrage seiner Liga', x not like 'ERR%', x);
  v_poll := x::bigint;
  select id into v_opt from public.poll_options where poll_id = v_poll order by pos limit 1;
  x := t.as_('koe', format('select public.admin_save_poll(%L, %L, false, %L, null, %L, null, %L, %L)::text',
    'Falsche Saison', '{A,B}', 'dauerhaft', 'dauerhaft', s1, v_l2));
  perform t.check('I8 Saison muss zur Liga passen', x like 'ERR%', x);
  x := t.as_('bmg', format('select public.vote_poll(%L, %L)', v_poll, array[v_opt]));
  perform t.check('I9 Mitglied einer anderen Liga stimmt nicht ab', x like 'ERR%Liga%', x);
  perform t.check('I10 Umfrage zeigt, wer abstimmen darf',
    (select (e ->> 'may_vote')::boolean from jsonb_array_elements(t.as_('bmg', 'select public.polls_feed()::text')::jsonb) e
      where (e ->> 'id')::bigint = v_poll) = false);
  x := t.as_('bvb', 'select count(*)::text from public.poll_options');
  x := t.as_('admin', format('select public.vote_poll(%L, %L)', v_poll, array[v_opt]));
  perform t.check('I11 Haupt-Admin darf überall abstimmen', x = 'OK', x);
  perform t.check('I12 Liga-Admin sieht in der Verwaltung nur Umfragen seiner Liga',
    not exists (select 1 from jsonb_array_elements(t.as_('koe', 'select public.polls_feed(true)::text')::jsonb) e
                 where e ->> 'league_id' is distinct from v_l2::text));

  -- Kommentare
  perform t.play(s1, 1, array['BMG=2']);
  select match_id into v_rep from public.match_reports where season_id = s1 limit 1;
  x := t.as_('koe', format('select public.add_comment(%L, %L, %L)::text', 'bericht', v_rep, 'Glückwunsch!'));
  perform t.check('I13 Mitglied einer anderen Liga kommentiert nicht', x like 'ERR%Welt-Chat%', x);
  x := t.as_('bvb', format('select public.add_comment(%L, %L, %L)::text', 'bericht', v_rep, 'Glückwunsch!'));
  perform t.check('I14 Mitglied der Liga kommentiert', x not like 'ERR%', x);
  x := t.as_('bmg', format('select public.add_comment(%L, %L, %L)::text', 'meldung', v_news, 'Hallo'));
  perform t.check('I15 Meldung einer fremden Liga: kein Kommentar', x like 'ERR%', x);

  -- Chats
  x := t.as_('bmg', format('select public.chat_send(%L, %L)::text', 'liga', 'Hallo Oben'));
  perform t.check('I16 Liga-Chat ohne Angabe: eigene Liga', x not like 'ERR%' and (select league_id from public.chat_messages where id = x::bigint) = v_l1, x);
  x := t.as_('bmg', format('select public.chat_send(%L, %L, %L)::text', 'liga', 'Einmischen', v_l2));
  perform t.check('I17 kein Schreiben in fremden Liga-Chats', x like 'ERR%', x);
  x := t.as_('bmg', format('select count(*)::text from public.chat_list(%L, null, 50, %L)', 'liga', v_l2));
  perform t.check('I18 kein Lesen fremder Liga-Chats', x like 'ERR%', x);
  perform t.check('I19 Liga-Chats sind getrennt',
    t.as_('bvb', format('select string_agg(body, ''|'') from public.chat_list(%L)', 'liga')) = 'Hallo Oben'
    and t.as_('koe', format('select count(*)::text from public.chat_list(%L)', 'liga')) = '0');
  perform t.check('I20 Haupt-Admin sieht jeden Liga-Chat',
    t.as_('admin', format('select count(*)::text from public.chat_list(%L, null, 50, %L)', 'liga', v_l1)) = '1');
  x := t.as_('koe', format('select public.chat_send(%L, %L)::text', 'welt', 'Hallo Welt aus Liga 2'));
  perform t.check('I21 Welt-Chat für alle', x not like 'ERR%'
    and t.as_('bmg', format('select count(*)::text from public.chat_list(%L) where body = %L', 'welt', 'Hallo Welt aus Liga 2')) = '1', x);
  perform t.check('I22 Liga-Chat erst bei mehr als einer Liga', public.league_chat_enabled());
  perform t.check('I23 Ligenübersicht: eigene und verwaltbare Liga markiert',
    t.as_('koe', 'select string_agg(league_name || '':'' || mine || '':'' || manage, '','' order by level) from public.leagues_overview() where system_name = ''Chancenliga''')
      like 'Chancenliga:false:false,2. Chancenliga:true:true%',
    t.as_('koe', 'select string_agg(league_name || '':'' || mine || '':'' || manage, '','' order by level) from public.leagues_overview() where system_name = ''Chancenliga'''));
  perform t.as_('admin', format('select public.admin_set_league_admin(%L, %L, false)', v_l2, t.u('koe')));
  update public.seasons set status = 'beendet' where id in (s1, s2);
end $$;
