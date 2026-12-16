-- Version 0.9.7: Push-Benachrichtigungen
-- Nachbildung von pg_net und Vault (gibt es lokal nicht)
create schema if not exists net;
create table if not exists net._http_response (id bigint primary key, status_code int, content text);
create table if not exists t.http_calls (id bigserial primary key, url text, body jsonb, headers jsonb);
create or replace function net.http_post(url text, body jsonb default '{}', params jsonb default '{}', headers jsonb default '{}', timeout_milliseconds int default 5000)
returns bigint language plpgsql as $$
declare v bigint;
begin
  insert into t.http_calls (url, body, headers) values (url, body, headers) returning id into v;
  return v;
end $$;
create schema if not exists vault;
create table if not exists vault.t_secrets (name text primary key, decrypted_secret text);
create or replace view vault.decrypted_secrets as select name, decrypted_secret from vault.t_secrets;

create or replace function t.subscribe(p_user text, p_n int) returns text language sql as $$
  select t.as_(p_user, format('select public.push_subscribe(%L, %L, %L, %L)',
    'https://push.example.org/' || p_user || '/' || p_n, repeat('B', 87), repeat('a', 22), 'Testgerät')) $$;
create or replace function t.q(p_user text, p_kind text) returns setof public.push_queue language sql as $$
  select * from public.push_queue where user_id = t.u(p_user) and kind = p_kind order by id $$;

do $$
declare s uuid; x text; v_req bigint; v_sub_bmg bigint; v_sub_s04 bigint; v_rep uuid; v_n int;
begin
  -- Abo und Einstellungen
  x := t.subscribe('bmg', 1);
  perform t.check('U1 Gerät anmelden', x = 'OK', x);
  x := t.as_('bmg', format('select public.push_subscribe(%L, %L, %L)', 'http://unsicher.example.org/x', repeat('B', 87), repeat('a', 22)));
  perform t.check('U2 nur https-Adressen', x like 'ERR%', x);
  x := t.as_('bmg', format('select public.push_status(%L)::text', 'https://push.example.org/bmg/1'));
  perform t.check('U3 Status: ein Gerät, dieses Gerät, alles an',
    (x::jsonb ->> 'devices') = '1' and (x::jsonb ->> 'this_device') = 'true' and (x::jsonb #>> '{prefs,zeitung}') = 'true', x);
  x := t.as_('bmg', 'select public.push_set(''zeitung'', false)');
  perform t.check('U4 Zeitung abschalten', x = 'OK' and (select not zeitung from public.push_prefs where user_id = t.u('bmg')), x);
  x := t.as_('bmg', 'select public.push_set(''unsinn'', false)');
  perform t.check('U5 unbekannte Art abgelehnt', x like 'ERR%', x);
  x := t.as_('', 'select public.push_status()::text');
  perform t.check('U6 ohne Anmeldung abgelehnt', x like 'ERR%', x);
  x := t.as_('s04', 'select public.push_test()');
  perform t.check('U7 Testnachricht ohne Gerät abgelehnt', x like 'ERR%', x);
  x := t.as_('bmg', 'select public.push_test()');
  perform t.check('U8 Testnachricht eingereiht', x = 'OK' and (select count(*) from t.q('bmg', 'test')) = 1, x);
  x := t.as_('bmg', 'select count(*)::text from public.push_queue');
  perform t.check('U9 Warteschlange nicht direkt lesbar', x like 'ERR%', x);
  x := t.as_('bmg', 'select count(*)::text from public.push_subscriptions');
  perform t.check('U10 Abos nicht direkt lesbar', x like 'ERR%', x);

  perform t.subscribe('s04', 1);
  perform t.subscribe('koe', 1);
  perform t.subscribe('admin', 1);

  -- Zeitung nach der Auswertung; zwei Spieltage am selben Abend = eine Nachricht
  update public.seasons set status = 'beendet' where status = 'laufend';
  s := t.new_season('PUSH-097', array['BMG', 'S04', 'BVB', 'KOE']);
  perform t.play(s, 1, array['BMG=2', 'S04=1']);
  perform t.play(s, 2, array['BMG=1']);
  perform t.check('U11 Zeitung mit eigenem Ergebnis, Doppelspieltag in einer Nachricht',
    (select count(*) from t.q('s04', 'zeitung')) = 1
    and (select body from t.q('s04', 'zeitung')) like 'Spieltag 1: %' || E'\n' || 'Spieltag 2: %',
    (select string_agg(body, ' | ') from t.q('s04', 'zeitung')));
  perform t.check('U12 Zeitung abgeschaltet: keine Nachricht', (select count(*) from t.q('bmg', 'zeitung')) = 0);
  perform t.check('U13 ohne Gerät: keine Nachricht', not exists (select 1 from public.push_queue where user_id = t.u('bvb')));
  perform t.check('U14 Ergebnis im Text', (select body from t.q('koe', 'zeitung')) ~ 'Spieltag 1: .* [0-9]+:[0-9]+ ',
    (select body from t.q('koe', 'zeitung')));

  -- Erinnerung am Abgabetag
  update public.matchdays set deadline = now() + interval '1 minute' where id = t.md(s, 3);
  perform t.submit(s, 3, 'KOE', 0);
  perform public._push_reminder(true);
  perform public._push_reminder(true);
  perform t.check('U15 Erinnerung ohne Abgabe, nur einmal', (select count(*) from t.q('s04', 'erinnerung')) = 1
    and (select body from t.q('s04', 'erinnerung')) like 'Spieltag 3 gegen %',
    (select string_agg(body, ' | ') from t.q('s04', 'erinnerung')));
  perform t.check('U16 keine Erinnerung nach Abgabe', (select count(*) from t.q('koe', 'erinnerung')) = 0);
  perform t.check('U17 Erinnerung nur um 14 Uhr', public._push_reminder(false) = 0
    or extract(hour from now() at time zone 'Europe/Berlin') = 14);

  -- Weiterer Kommentar
  select match_id::text into x from public.match_reports where season_id = s order by created_at limit 1;
  perform t.as_('bmg', format('select public.add_comment(%L, %L, %L)', 'bericht', x, 'Starkes Spiel!'));
  perform t.as_('s04', format('select public.add_comment(%L, %L, %L)', 'bericht', x, 'Na ja, Glück gehabt.'));
  perform t.check('U18 Hinweis an frühere Kommentatoren', (select count(*) from t.q('bmg', 'kommentar')) = 1
    and (select title from t.q('bmg', 'kommentar')) like '% hat auch kommentiert');
  perform t.check('U19 kein Hinweis an sich selbst', (select count(*) from t.q('s04', 'kommentar')) = 0);

  -- Neue Registrierung an den Admin
  insert into auth.users (email) values ('push-neu@x.de');
  perform t.check('U20 Admin erfährt von neuer Registrierung', (select count(*) from t.q('admin', 'registrierung')) = 1);

  -- Harry-Interview
  if to_regclass('public.interviews') is not null then
    x := t.as_('admin', format('select public.admin_interview_assign(%L, null, %L, %L)::text', t.c('KOE'), 'Wie geht es weiter?', '{Gut,Schlecht}'));
    perform t.check('U21 Harry: eine Nachricht pro Tag mit der neuesten Frage', (select count(*) from t.q('koe', 'harry')) = 1
      and exists (select 1 from t.q('koe', 'harry') where body = 'Wie geht es weiter?'),
      (select string_agg(body, ' | ') from t.q('koe', 'harry')));
  end if;

  -- Versand: ohne Vault-Einträge passiert nichts
  perform t.check('U22 ohne Zugangsdaten kein Versand', public._push_flush() = 0
    and (select count(*) from t.http_calls) = 0 and exists (select 1 from public.push_queue where sent_at is null));
  insert into vault.t_secrets values ('push_url', 'https://projekt.example.org/functions/v1/push-senden'), ('push_secret', 'geheim-123');
  v_n := public._push_flush();
  perform t.check('U23 Versand an die Edge Function', v_n > 0 and (select count(*) from t.http_calls) = 1
    and (select headers ->> 'x-push-secret' from t.http_calls) = 'geheim-123'
    and not exists (select 1 from public.push_queue where sent_at is null), v_n::text);
  perform t.check('U24 Nachricht enthält Titel, Text und Ziel',
    (select bool_and(m ? 'endpoint' and m -> 'payload' ? 'title' and m -> 'payload' ? 'url')
       from t.http_calls, jsonb_array_elements(body -> 'messages') m));
  perform t.check('U25 zweiter Lauf ohne neue Nachrichten sendet nichts', public._push_flush() = 0 and (select count(*) from t.http_calls) = 1);

  -- Antwort auswerten: abgelaufenes Abo wird entfernt
  select id into v_sub_bmg from public.push_subscriptions where user_id = t.u('bmg');
  select id into v_sub_s04 from public.push_subscriptions where user_id = t.u('s04');
  select max(id) into v_req from t.http_calls;
  insert into net._http_response values (v_req, 200, json_build_object('results', json_build_array(
    json_build_object('id', v_sub_bmg, 'status', 201), json_build_object('id', v_sub_s04, 'status', 410)))::text);
  perform public._push_flush();
  perform t.check('U26 abgelaufenes Abo entfernt, gutes Abo bestätigt',
    not exists (select 1 from public.push_subscriptions where id = v_sub_s04)
    and (select last_ok_at is not null from public.push_subscriptions where id = v_sub_bmg)
    and (select done from public.push_batches where request_id = v_req));

  -- Abmelden
  x := t.as_('bmg', format('select public.push_unsubscribe(%L)', 'https://push.example.org/bmg/1'));
  perform t.check('U27 Gerät abmelden', x = 'OK' and not exists (select 1 from public.push_subscriptions where user_id = t.u('bmg')), x);
  perform public._push_add(t.u('bmg'), 'test', null, 'x', 'y');
  perform t.check('U28 ohne Gerät keine neuen Nachrichten', (select count(*) from t.q('bmg', 'test')) = 1);
end $$;
