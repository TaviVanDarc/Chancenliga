-- =====================================================================
-- Chancenliga 0.9.7: Push-Benachrichtigungen
-- Abo je Gerät, Einstellungen je Nutzer, Warteschlange. Versand über die
-- Edge Function „push-senden“ (Aufruf per pg_net, alle Minute per pg_cron).
-- Anlässe: Abgabe-Erinnerung 14 Uhr, neue Zeitung, Harry-Interview,
-- weiterer Kommentar, neue Registrierung (Admin), Testnachricht.
-- Voraussetzung: 01–16 (17 optional: ohne Interviews entfällt der Harry-Anlass).
-- Geheimnisse liegen NICHT hier: im Vault müssen „push_secret“ und „push_url“
-- angelegt werden (siehe docs/handover/07_betrieb.md). Mehrfach ausführbar.
-- =====================================================================

do $$ begin
  create extension if not exists pg_net;
exception when others then
  raise notice 'pg_net nicht verfügbar (lokale Testumgebung?): %', sqlerrm;
end $$;

-- ---------- Tabellen ----------
create table if not exists public.push_subscriptions (
  id          bigint generated always as identity primary key,
  user_id     uuid not null references public.profiles(user_id) on delete cascade,
  endpoint    text not null unique check (endpoint ~ '^https://' and char_length(endpoint) <= 1000),
  p256dh      text not null check (char_length(p256dh) between 40 and 200),
  auth        text not null check (char_length(auth) between 10 and 100),
  device      text,
  created_at  timestamptz not null default now(),
  last_ok_at  timestamptz,
  fails       int not null default 0
);
create index if not exists push_subscriptions_user on public.push_subscriptions (user_id);

create table if not exists public.push_prefs (
  user_id       uuid primary key references public.profiles(user_id) on delete cascade,
  erinnerung    boolean not null default true,
  zeitung       boolean not null default true,
  harry         boolean not null default true,
  kommentar     boolean not null default true,
  registrierung boolean not null default true
);

create table if not exists public.push_queue (
  id          bigint generated always as identity primary key,
  user_id     uuid not null references public.profiles(user_id) on delete cascade,
  kind        text not null check (kind in ('erinnerung', 'zeitung', 'harry', 'kommentar', 'registrierung', 'test')),
  ref         text,
  title       text not null,
  body        text not null,
  url         text not null default './#zeitung',
  created_at  timestamptz not null default now(),
  sent_at     timestamptz
);
create unique index if not exists push_queue_ref on public.push_queue (user_id, kind, ref) where ref is not null;
create index if not exists push_queue_open on public.push_queue (id) where sent_at is null;

create table if not exists public.push_batches (
  request_id  bigint primary key,
  created_at  timestamptz not null default now(),
  done        boolean not null default false
);

alter table public.push_subscriptions enable row level security;
alter table public.push_prefs enable row level security;
alter table public.push_queue enable row level security;
alter table public.push_batches enable row level security;
revoke all on public.push_subscriptions, public.push_prefs, public.push_queue, public.push_batches from anon, authenticated;

-- ---------- Hilfsfunktionen ----------
-- Will der Nutzer diese Art Nachricht und hat er überhaupt ein Gerät angemeldet?
create or replace function public._push_wants(p_user uuid, p_kind text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.push_subscriptions s where s.user_id = p_user)
     and coalesce((select case p_kind when 'erinnerung' then erinnerung when 'zeitung' then zeitung
                                       when 'harry' then harry when 'kommentar' then kommentar
                                       when 'registrierung' then registrierung else true end
                     from public.push_prefs where user_id = p_user), true);
$$;

-- Nachricht einreihen. p_mode bei gleichem Anlass (ref): skip = nichts tun,
-- append = Text anhängen (Doppelspieltag), replace = Text ersetzen. Nur solange nicht verschickt.
create or replace function public._push_add(p_user uuid, p_kind text, p_ref text, p_title text, p_body text,
                                            p_url text default './#zeitung', p_mode text default 'skip')
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_user is null or not public._push_wants(p_user, p_kind) then return; end if;
  if p_ref is null then
    insert into public.push_queue (user_id, kind, title, body, url) values (p_user, p_kind, p_title, p_body, p_url);
    return;
  end if;
  insert into public.push_queue (user_id, kind, ref, title, body, url)
  values (p_user, p_kind, p_ref, p_title, p_body, p_url)
  on conflict (user_id, kind, ref) where ref is not null do update
     set body  = case p_mode when 'append' then public.push_queue.body || E'\n' || excluded.body
                             when 'replace' then excluded.body else public.push_queue.body end,
         title = case when p_mode = 'replace' then excluded.title else public.push_queue.title end
   where public.push_queue.sent_at is null and p_mode <> 'skip';
end $$;

create or replace function public._push_secret(p_name text)
returns text language plpgsql stable security definer set search_path = public as $$
declare v text;
begin
  execute 'select decrypted_secret from vault.decrypted_secrets where name = $1 limit 1' into v using p_name;
  return v;
exception when others then
  return null;
end $$;

-- ---------- Anlässe ----------
-- Abgabe-Erinnerung: am Abgabetag um 14 Uhr (Berlin), nur ohne Abgabe
create or replace function public._push_reminder(p_force boolean default false)
returns int language plpgsql security definer set search_path = public as $$
declare r record; v_n int := 0;
begin
  if not p_force and extract(hour from now() at time zone 'Europe/Berlin') <> 14 then return 0; end if;
  for r in
    select d.id as md, d.number, c.id as club, c.manager_id, o.name as opp_name
      from public.matchdays d
      join public.seasons s on s.id = d.season_id and s.status = 'laufend'
      join public.matches m on m.matchday_id = d.id
      cross join lateral (values (m.home_club_id, m.away_club_id), (m.away_club_id, m.home_club_id)) x(own, opp)
      join public.clubs c on c.id = x.own and c.manager_id is not null and not c.is_ai
      join public.clubs o on o.id = x.opp
      join public.season_clubs sc on sc.season_id = d.season_id and sc.club_id = c.id and not sc.is_inactive
     where d.evaluated_at is null and d.deadline > now()
       and (d.deadline at time zone 'Europe/Berlin')::date = (now() at time zone 'Europe/Berlin')::date
       and not exists (select 1 from public.submissions sb where sb.match_id = m.id and sb.club_id = c.id)
  loop
    perform public._push_add(r.manager_id, 'erinnerung', 'md:' || r.md || ':' || r.club,
      'Abgabe bis 20 Uhr',
      format('Spieltag %s gegen %s: Du hast noch keine Chancen eingetragen.', r.number, r.opp_name),
      './#spieltage');
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- Neue Zeitung: nach der Auswertung, mit dem eigenen Ergebnis. Spieltage desselben Abends
-- landen in einer Nachricht (gleicher Zeitpunkt evaluated_at).
create or replace function public._push_zeitung(p_matchday uuid)
returns void language plpgsql security definer set search_path = public as $$
declare d public.matchdays%rowtype; r record; v_txt text;
begin
  select * into d from public.matchdays where id = p_matchday;
  if d.evaluated_at is null then return; end if;
  for r in
    select c.id, c.manager_id, m.home_club_id, m.away_club_id, m.home_goals, m.away_goals,
           h.name as home_name, a.name as away_name
      from public.season_clubs sc
      join public.clubs c on c.id = sc.club_id and c.manager_id is not null
      left join public.matches m on m.matchday_id = d.id and c.id in (m.home_club_id, m.away_club_id)
      left join public.clubs h on h.id = m.home_club_id
      left join public.clubs a on a.id = m.away_club_id
     where sc.season_id = d.season_id
  loop
    v_txt := case when r.home_club_id is null then format('Spieltag %s: Ihr hattet spielfrei.', d.number)
                  else format('Spieltag %s: %s %s:%s %s', d.number, r.home_name, r.home_goals, r.away_goals, r.away_name) end;
    perform public._push_add(r.manager_id, 'zeitung', 'z:' || d.season_id || ':' || extract(epoch from d.evaluated_at)::bigint,
      'Die neue Zeitung ist da', v_txt, './#zeitung', 'append');
  end loop;
end $$;

-- Weiterer Kommentar: alle, die zum selben Artikel schon kommentiert haben
create or replace function public._trg_push_comment()
returns trigger language plpgsql security definer set search_path = public as $$
declare r record; v_name text;
begin
  select display_name into v_name from public.profiles where user_id = new.user_id;
  for r in select distinct c.user_id from public.comments c
            where c.target_kind = new.target_kind and c.target_id = new.target_id
              and c.user_id <> new.user_id and c.id < new.id loop
    perform public._push_add(r.user_id, 'kommentar', 'k:' || new.id,
      format('%s hat auch kommentiert', coalesce(v_name, 'Jemand')),
      left(new.body, 140) || case when char_length(new.body) > 140 then ' …' else '' end, './#zeitung');
  end loop;
  return null;
end $$;
drop trigger if exists push_comment on public.comments;
create trigger push_comment after insert on public.comments for each row execute function public._trg_push_comment();

-- Neue Registrierung: an alle Admins
create or replace function public._trg_push_registration()
returns trigger language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select user_id from public.profiles where is_admin and user_id <> new.user_id loop
    perform public._push_add(r.user_id, 'registrierung', 'r:' || new.user_id,
      'Neue Registrierung', format('%s hat sich registriert.', new.display_name), './#admin');
  end loop;
  return null;
end $$;
drop trigger if exists push_registration on public.profiles;
create trigger push_registration after insert on public.profiles for each row execute function public._trg_push_registration();

-- Harry-Interview (nur wenn Migration 17 eingespielt ist)
create or replace function public._trg_push_interview()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_mgr uuid;
begin
  select manager_id into v_mgr from public.clubs where id = new.club_id and not is_ai;
  -- höchstens eine Nachricht pro Verein und Tag (z. B. mehrere Fragen zum Saisonstart)
  perform public._push_add(v_mgr, 'harry', 'i:' || new.club_id || ':' || to_char(now() at time zone 'Europe/Berlin', 'YYYY-MM-DD'),
    'Harry Hirsch hat eine Frage',
    coalesce(new.question, 'Reporter Harry Hirsch möchte dich interviewen.'), './#verein', 'replace');
  return null;
end $$;
do $$ begin
  if to_regclass('public.interviews') is not null then
    drop trigger if exists push_interview on public.interviews;
    create trigger push_interview after insert on public.interviews for each row execute function public._trg_push_interview();
  end if;
end $$;

-- Zeitung in die Auswertungskette einhängen (nach den Berichten)
do $$
declare d text;
begin
  d := replace(pg_get_functiondef('public._trg_reports()'::regprocedure), E'\r\n', E'\n');
  if position('_push_zeitung' in d) > 0 then return; end if;
  if position(E'  perform public._cleanup_news(new.id);\n' in d) = 0 then raise exception '_trg_reports: Stelle nicht gefunden'; end if;
  d := replace(d, E'  perform public._cleanup_news(new.id);\n', E'  perform public._cleanup_news(new.id);\n  perform public._push_zeitung(new.id);\n');
  execute d;
end $$;

-- ---------- Versand ----------
-- Alle Minute: Ergebnisse früherer Sendungen auswerten, offene Nachrichten an die Edge Function geben.
create or replace function public._push_flush()
returns int language plpgsql security definer set search_path = public as $$
declare b record; r record; v_url text; v_secret text; v_msgs jsonb; v_ids bigint[]; v_req bigint;
begin
  -- 1. Antworten früherer Sendungen
  if to_regclass('net._http_response') is not null then
    for b in select pb.request_id from public.push_batches pb where not pb.done loop
      execute 'select status_code, content from net._http_response where id = $1' into r using b.request_id;
      if r.status_code is not null then
        if r.status_code = 200 then
          update public.push_subscriptions s
             set last_ok_at = case when x.status between 200 and 299 then now() else s.last_ok_at end,
                 fails = case when x.status between 200 and 299 then 0 else s.fails + 1 end
            from jsonb_to_recordset(coalesce(r.content::jsonb -> 'results', '[]')) as x(id bigint, status int)
           where s.id = x.id;
          delete from public.push_subscriptions s
           using jsonb_to_recordset(coalesce(r.content::jsonb -> 'results', '[]')) as x(id bigint, status int)
           where s.id = x.id and x.status in (404, 410);
        end if;
        update public.push_batches set done = true where request_id = b.request_id;
      end if;
    end loop;
  end if;
  update public.push_batches set done = true where not done and created_at < now() - interval '1 hour';
  delete from public.push_batches where done and created_at < now() - interval '7 days';
  delete from public.push_subscriptions where fails >= 5;
  delete from public.push_queue where (sent_at is not null and sent_at < now() - interval '14 days')
                                   or (sent_at is null and created_at < now() - interval '1 day');

  -- 2. Offene Nachrichten
  v_url := public._push_secret('push_url');
  v_secret := public._push_secret('push_secret');
  if v_url is null or v_secret is null then return 0; end if;
  select array_agg(id) into v_ids from (select id from public.push_queue where sent_at is null order by id limit 100) q;
  if v_ids is null then return 0; end if;
  select jsonb_agg(jsonb_build_object('id', s.id, 'endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth,
           'payload', jsonb_build_object('title', q.title, 'body', q.body, 'url', q.url, 'tag', q.kind || coalesce(':' || q.ref, ''))))
    into v_msgs
    from public.push_queue q join public.push_subscriptions s on s.user_id = q.user_id
   where q.id = any(v_ids);
  update public.push_queue set sent_at = now() where id = any(v_ids);
  if v_msgs is null then return 0; end if;
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 20000)'
     into v_req
    using v_url, jsonb_build_object('messages', v_msgs),
          jsonb_build_object('content-type', 'application/json', 'x-push-secret', v_secret);
  insert into public.push_batches (request_id) values (v_req);
  return jsonb_array_length(v_msgs);
end $$;

-- ---------- Funktionen für die Seite ----------
create or replace function public.push_subscribe(p_endpoint text, p_p256dh text, p_auth text, p_device text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Bitte melde dich an'; end if;
  if coalesce(p_endpoint, '') !~ '^https://' then raise exception 'Ungültige Push-Adresse'; end if;
  insert into public.push_subscriptions (user_id, endpoint, p256dh, auth, device)
  values (auth.uid(), p_endpoint, p_p256dh, p_auth, left(p_device, 100))
  on conflict (endpoint) do update
     set user_id = auth.uid(), p256dh = excluded.p256dh, auth = excluded.auth, device = excluded.device, fails = 0;
end $$;

create or replace function public.push_unsubscribe(p_endpoint text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Bitte melde dich an'; end if;
  delete from public.push_subscriptions where endpoint = p_endpoint and user_id = auth.uid();
end $$;

create or replace function public.push_status(p_endpoint text default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare p public.push_prefs%rowtype;
begin
  if auth.uid() is null then raise exception 'Bitte melde dich an'; end if;
  select * into p from public.push_prefs where user_id = auth.uid();
  return jsonb_build_object(
    'devices', (select count(*) from public.push_subscriptions where user_id = auth.uid()),
    'this_device', exists (select 1 from public.push_subscriptions where user_id = auth.uid() and endpoint = p_endpoint),
    'prefs', jsonb_build_object('erinnerung', coalesce(p.erinnerung, true), 'zeitung', coalesce(p.zeitung, true),
                                'harry', coalesce(p.harry, true), 'kommentar', coalesce(p.kommentar, true),
                                'registrierung', coalesce(p.registrierung, true)));
end $$;

create or replace function public.push_set(p_kind text, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Bitte melde dich an'; end if;
  if p_kind not in ('erinnerung', 'zeitung', 'harry', 'kommentar', 'registrierung') then raise exception 'Unbekannte Benachrichtigung'; end if;
  insert into public.push_prefs (user_id) values (auth.uid()) on conflict do nothing;
  execute format('update public.push_prefs set %I = $1 where user_id = $2', p_kind) using coalesce(p_on, false), auth.uid();
end $$;

create or replace function public.push_test()
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Bitte melde dich an'; end if;
  if not exists (select 1 from public.push_subscriptions where user_id = auth.uid()) then
    raise exception 'Auf keinem Gerät sind Benachrichtigungen eingeschaltet';
  end if;
  perform public._push_add(auth.uid(), 'test', null, 'Chancenliga', 'Testnachricht: Benachrichtigungen funktionieren.', './#verein');
end $$;

-- ---------- Rechte ----------
revoke all on function public._push_wants(uuid, text), public._push_add(uuid, text, text, text, text, text, text),
  public._push_secret(text), public._push_reminder(boolean), public._push_zeitung(uuid), public._push_flush(),
  public._trg_push_comment(), public._trg_push_registration(), public._trg_push_interview()
  from public, anon, authenticated;
revoke all on function public.push_subscribe(text, text, text, text), public.push_unsubscribe(text),
  public.push_status(text), public.push_set(text, boolean), public.push_test() from public, anon;
grant execute on function public.push_subscribe(text, text, text, text), public.push_unsubscribe(text),
  public.push_status(text), public.push_set(text, boolean), public.push_test() to authenticated;

-- ---------- Zeitsteuerung (nur wo pg_cron vorhanden ist) ----------
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname in ('chancenliga_push', 'chancenliga_erinnerung');
    perform cron.schedule('chancenliga_push', '* * * * *', 'select public._push_flush()');
    -- 12:00 und 13:00 UTC; die Funktion arbeitet nur, wenn es in Berlin 14 Uhr ist
    perform cron.schedule('chancenliga_erinnerung', '0 12,13 * * *', 'select public._push_reminder()');
  end if;
end $$;
