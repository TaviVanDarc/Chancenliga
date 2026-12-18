-- =====================================================================
-- Chancenliga 1.0
-- Mitglieder löschen, freie Vereine übernehmen (Antrag), Chat (Welt und
-- Liga, 30 Tage), Rückmeldungen an die Ligaleitung, Schlagzeilen für
-- Meister und Liganeuling an den Spieltagen 1–5.
-- Voraussetzung: 01–18. Mehrfach ausführbar.
-- =====================================================================

-- ---------- Mitglieder löschen ----------
-- Profil bleibt (Historie, Buchungen, Protokoll und Kommentare verweisen darauf),
-- die Anmeldung wird unbrauchbar gemacht, der Verein wird frei.
alter table public.profiles add column if not exists deleted_at timestamptz;

create or replace function public.admin_delete_member(p_user uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare p public.profiles%rowtype; v_clubs jsonb;
begin
  perform public._require_admin();
  select * into p from public.profiles where user_id = p_user;
  if not found or p.deleted_at is not null then raise exception 'Mitglied nicht gefunden'; end if;
  if p_user = auth.uid() then raise exception 'Du kannst dich nicht selbst löschen'; end if;
  if p.is_admin then raise exception 'Administratoren können nicht gelöscht werden'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'Bitte einen Grund angeben'; end if;

  select coalesce(jsonb_agg(jsonb_build_object('club_id', id, 'name', name)), '[]') into v_clubs
    from public.clubs where manager_id = p_user;
  update public.clubs set manager_id = null, registered = false where manager_id = p_user;
  update public.club_requests set status = 'zurueckgezogen', decided_at = now() where user_id = p_user and status = 'offen';
  delete from public.push_subscriptions where user_id = p_user;
  delete from public.push_prefs where user_id = p_user;
  delete from public.push_queue where user_id = p_user;
  update public.profiles set deleted_at = now(), is_admin = false where user_id = p_user;

  -- Anmeldung sperren, E-Mail-Adresse freigeben (neue Registrierung damit möglich)
  update auth.users
     set email = 'geloescht+' || id || '@chancenliga.invalid',
         encrypted_password = extensions.crypt(gen_random_uuid()::text, extensions.gen_salt('bf')),
         banned_until = 'infinity', updated_at = now()
   where id = p_user;
  delete from auth.identities where user_id = p_user;
  delete from auth.refresh_tokens where user_id = p_user::text;
  delete from auth.sessions where user_id = p_user;

  perform public._log('mitglied_geloescht', btrim(p_reason),
    jsonb_build_object('user_id', p_user, 'name', p.display_name, 'vereine', v_clubs), null);
end $$;

-- Mitgliederliste ohne gelöschte Mitglieder
create or replace function public.admin_members()
returns table (user_id uuid, display_name text, email text, is_admin boolean, clubs text,
               registered_at timestamptz, last_login timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public._require_admin();
  return query
    select p.user_id, p.display_name, u.email::text, p.is_admin,
           (select string_agg(c.name, ', ' order by c.name) from public.clubs c where c.manager_id = p.user_id),
           p.created_at, u.last_sign_in_at
      from public.profiles p
      join auth.users u on u.id = p.user_id
     where p.deleted_at is null
     order by lower(p.display_name);
end $$;

-- Kommentare gelöschter Mitglieder bleiben, mit Hinweis am Namen
create or replace function public.comments_list(p_kind text, p_ids text[])
returns table (id bigint, target_id text, user_id uuid, author text, club_id uuid, body text, created_at timestamptz, can_delete boolean)
language sql stable security definer set search_path = public as $$
  select c.id, c.target_id, c.user_id,
         p.display_name || case when p.deleted_at is not null then ' (ehemalig)' else '' end,
         (select cl.id from public.clubs cl where cl.manager_id = c.user_id and not cl.is_ai order by cl.created_at limit 1),
         c.body, c.created_at,
         (c.user_id = auth.uid() or public.is_admin())
    from public.comments c
    join public.profiles p on p.user_id = c.user_id
   where auth.uid() is not null
     and c.target_kind = p_kind and c.target_id = any(p_ids)
   order by c.created_at, c.id;
$$;

-- ---------- Freie Vereine übernehmen ----------
create table if not exists public.club_requests (
  id          bigint generated always as identity primary key,
  user_id     uuid not null references public.profiles(user_id),
  club_id     uuid not null references public.clubs(id),
  status      text not null default 'offen' check (status in ('offen', 'angenommen', 'abgelehnt', 'zurueckgezogen')),
  reason      text,
  created_at  timestamptz not null default now(),
  decided_at  timestamptz
);
create unique index if not exists club_requests_one_open on public.club_requests (user_id) where status = 'offen';
alter table public.club_requests enable row level security;
revoke all on public.club_requests from anon, authenticated;

-- ---------- Admin-Hinweise auch an ein Spielkonto ----------
-- Ein Admin kann festlegen, dass seine Admin-Push-Nachrichten (Registrierung, Vereinsanträge,
-- Rückmeldungen) zusätzlich an ein anderes Konto gehen. Das Konto bekommt keine Admin-Rechte.
create table if not exists public.admin_push_cc (
  admin_id   uuid primary key references public.profiles(user_id) on delete cascade,
  target_id  uuid not null references public.profiles(user_id) on delete cascade,
  created_at timestamptz not null default now(),
  check (admin_id <> target_id)
);
alter table public.admin_push_cc enable row level security;
revoke all on public.admin_push_cc from public, anon, authenticated;

-- Empfänger von Admin-Hinweisen: aktive Admins plus deren eingetragene Konten, ohne den Auslöser
create or replace function public._admin_push_targets(p_exclude uuid default null)
returns table (user_id uuid) language sql stable security definer set search_path = public as $$
  select distinct t.user_id from (
    select a.user_id from public.profiles a where a.is_admin and a.deleted_at is null
    union
    select x.target_id from public.admin_push_cc x
      join public.profiles a on a.user_id = x.admin_id and a.is_admin and a.deleted_at is null
      join public.profiles z on z.user_id = x.target_id and z.deleted_at is null
  ) t where p_exclude is null or t.user_id <> p_exclude
$$;

create or replace function public.admin_push_cc_get()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r record;
begin
  perform public._require_admin();
  select x.target_id, z.display_name into r from public.admin_push_cc x
    join public.profiles z on z.user_id = x.target_id and z.deleted_at is null
   where x.admin_id = auth.uid();
  if not found then return null; end if;
  return jsonb_build_object('user_id', r.target_id, 'display_name', r.display_name);
end $$;

create or replace function public.admin_push_cc_set(p_target uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_name text;
begin
  perform public._require_admin();
  if p_target is null then
    delete from public.admin_push_cc where admin_id = auth.uid();
    return;
  end if;
  if p_target = auth.uid() then raise exception 'Wähle ein anderes Konto als dein Admin-Konto'; end if;
  select display_name into v_name from public.profiles where user_id = p_target and deleted_at is null;
  if not found then raise exception 'Mitglied nicht gefunden'; end if;
  insert into public.admin_push_cc (admin_id, target_id) values (auth.uid(), p_target)
  on conflict (admin_id) do update set target_id = excluded.target_id, created_at = now();
end $$;

-- Ist dieses Konto Empfänger von Admin-Hinweisen? (für den Schalter unter „Mein Verein“)
create or replace function public.push_admin_cc_active()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and exists (
    select 1 from public.admin_push_cc x
      join public.profiles a on a.user_id = x.admin_id and a.is_admin and a.deleted_at is null
     where x.target_id = auth.uid())
$$;

-- Neue Registrierung: an alle Admins und deren eingetragene Konten
create or replace function public._trg_push_registration()
returns trigger language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select user_id from public._admin_push_targets(new.user_id) loop
    perform public._push_add(r.user_id, 'registrierung', 'r:' || new.user_id,
      'Neue Registrierung', format('%s hat sich registriert.', new.display_name), './#admin');
  end loop;
  return null;
end $$;

create or replace function public.request_club(p_club uuid)
returns void language plpgsql security definer set search_path = public as $$
declare c public.clubs%rowtype; v_name text;
begin
  if auth.uid() is null then raise exception 'Bitte melde dich an'; end if;
  if exists (select 1 from public.clubs where manager_id = auth.uid()) then raise exception 'Du hast bereits einen Verein'; end if;
  select * into c from public.clubs where id = p_club;
  if not found then raise exception 'Verein nicht gefunden'; end if;
  if c.is_ai then raise exception 'Der KI-Verein kann nicht übernommen werden'; end if;
  if c.manager_id is not null then raise exception 'Dieser Verein hat bereits einen Manager'; end if;
  if exists (select 1 from public.club_requests where user_id = auth.uid() and status = 'offen') then
    raise exception 'Du hast bereits einen offenen Antrag';
  end if;
  insert into public.club_requests (user_id, club_id) values (auth.uid(), p_club);
  select display_name into v_name from public.profiles where user_id = auth.uid();
  perform public._push_add(a.user_id, 'registrierung', 'v:' || auth.uid() || ':' || p_club, 'Antrag auf Vereinsübernahme',
                           format('%s möchte %s übernehmen.', v_name, c.name), './#admin')
     from public._admin_push_targets(auth.uid()) a;
end $$;

create or replace function public.withdraw_club_request()
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Bitte melde dich an'; end if;
  update public.club_requests set status = 'zurueckgezogen', decided_at = now() where user_id = auth.uid() and status = 'offen';
end $$;

create or replace function public.my_club_request()
returns table (id bigint, club_id uuid, status text, reason text, created_at timestamptz, decided_at timestamptz)
language sql stable security definer set search_path = public as $$
  select r.id, r.club_id, r.status, r.reason, r.created_at, r.decided_at
    from public.club_requests r where r.user_id = auth.uid()
   order by r.created_at desc limit 1;
$$;

create or replace function public.admin_club_requests()
returns table (id bigint, user_id uuid, display_name text, email text, club_id uuid, club_name text, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public._require_admin();
  return query
    select r.id, r.user_id, p.display_name, u.email::text, r.club_id, c.name, r.created_at
      from public.club_requests r
      join public.profiles p on p.user_id = r.user_id
      join auth.users u on u.id = r.user_id
      join public.clubs c on c.id = r.club_id
     where r.status = 'offen'
     order by r.created_at;
end $$;

create or replace function public.admin_decide_club_request(p_id bigint, p_accept boolean, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
declare r public.club_requests%rowtype;
begin
  perform public._require_admin();
  select * into r from public.club_requests where id = p_id for update;
  if not found or r.status <> 'offen' then raise exception 'Antrag nicht gefunden oder schon entschieden'; end if;
  if not coalesce(p_accept, false) then
    update public.club_requests set status = 'abgelehnt', reason = nullif(btrim(p_reason), ''), decided_at = now() where id = p_id;
    perform public._log('vereinsantrag_abgelehnt', coalesce(nullif(btrim(p_reason), ''), 'Antrag abgelehnt'),
      null, jsonb_build_object('user_id', r.user_id, 'club_id', r.club_id));
    return;
  end if;
  if exists (select 1 from public.clubs where manager_id = r.user_id) then raise exception 'Das Mitglied hat inzwischen einen Verein'; end if;
  if (select manager_id from public.clubs where id = r.club_id) is not null then raise exception 'Der Verein hat inzwischen einen Manager'; end if;
  update public.clubs set manager_id = r.user_id where id = r.club_id;
  perform public._auto_register(r.club_id);
  update public.club_requests set status = 'angenommen', reason = nullif(btrim(p_reason), ''), decided_at = now() where id = p_id;
  update public.club_requests set status = 'abgelehnt', reason = 'Verein wurde vergeben', decided_at = now()
   where club_id = r.club_id and status = 'offen';
  perform public._log('verein_uebernommen', coalesce(nullif(btrim(p_reason), ''), 'Antrag angenommen'),
    jsonb_build_object('club_id', r.club_id, 'manager_id', null),
    jsonb_build_object('club_id', r.club_id, 'manager_id', r.user_id));
end $$;

-- ---------- Chat ----------
create table if not exists public.chat_messages (
  id          bigint generated always as identity primary key,
  channel     text not null check (channel in ('welt', 'liga')),
  user_id     uuid not null references public.profiles(user_id),
  body        text not null check (char_length(body) between 1 and 500),
  created_at  timestamptz not null default now()
);
create index if not exists chat_messages_channel on public.chat_messages (channel, id desc);
alter table public.chat_messages enable row level security;
revoke all on public.chat_messages from anon, authenticated;

-- Welt: alle Mitglieder. Liga: Manager eines Vereins und Admins (bis es mehrere Ligen gibt).
create or replace function public._chat_allowed(p_channel text)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null
     and exists (select 1 from public.profiles where user_id = auth.uid() and deleted_at is null)
     and case p_channel
           when 'welt' then true
           when 'liga' then public.is_admin() or exists (select 1 from public.clubs where manager_id = auth.uid())
           else false end;
$$;

create or replace function public.chat_list(p_channel text, p_before bigint default null, p_limit int default 50)
returns table (id bigint, user_id uuid, author text, club_id uuid, body text, created_at timestamptz, can_delete boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public._chat_allowed(p_channel) then raise exception 'Kein Zugang zu diesem Chat'; end if;
  return query
    select m.id, m.user_id, p.display_name || case when p.deleted_at is not null then ' (ehemalig)' else '' end,
           (select cl.id from public.clubs cl where cl.manager_id = m.user_id and not cl.is_ai order by cl.created_at limit 1),
           m.body, m.created_at, (m.user_id = auth.uid() or public.is_admin())
      from public.chat_messages m join public.profiles p on p.user_id = m.user_id
     where m.channel = p_channel and (p_before is null or m.id < p_before)
       and m.created_at > now() - interval '30 days'
     order by m.id desc
     limit least(greatest(coalesce(p_limit, 50), 1), 200);
end $$;

create or replace function public.chat_send(p_channel text, p_body text)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_body text := btrim(coalesce(p_body, '')); v_id bigint;
begin
  if not public._chat_allowed(p_channel) then raise exception 'Kein Zugang zu diesem Chat'; end if;
  if v_body = '' then raise exception 'Bitte eine Nachricht eingeben'; end if;
  if char_length(v_body) > 500 then raise exception 'Die Nachricht ist zu lang (höchstens 500 Zeichen)'; end if;
  if (select count(*) from public.chat_messages where user_id = auth.uid() and created_at > now() - interval '1 minute') >= 10 then
    raise exception 'Zu viele Nachrichten in kurzer Zeit. Bitte kurz warten.';
  end if;
  insert into public.chat_messages (channel, user_id, body) values (p_channel, auth.uid(), v_body) returning id into v_id;
  return v_id;
end $$;

create or replace function public.chat_delete(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
declare v_user uuid;
begin
  if auth.uid() is null then raise exception 'Bitte melde dich an'; end if;
  select user_id into v_user from public.chat_messages where id = p_id;
  if not found then raise exception 'Nachricht nicht gefunden'; end if;
  if v_user <> auth.uid() and not public.is_admin() then raise exception 'Du kannst nur eigene Nachrichten löschen'; end if;
  delete from public.chat_messages where id = p_id;
end $$;

create or replace function public._chat_cleanup()
returns int language plpgsql security definer set search_path = public as $$
declare v int;
begin
  delete from public.chat_messages where created_at < now() - interval '30 days';
  get diagnostics v = row_count;
  return v;
end $$;

-- ---------- Rückmeldungen ----------
create table if not exists public.feedback (
  id          bigint generated always as identity primary key,
  user_id     uuid not null references public.profiles(user_id),
  body        text not null check (char_length(body) between 1 and 2000),
  created_at  timestamptz not null default now(),
  done_at     timestamptz
);
alter table public.feedback enable row level security;
revoke all on public.feedback from anon, authenticated;

create or replace function public.feedback_send(p_body text)
returns void language plpgsql security definer set search_path = public as $$
declare v_body text := btrim(coalesce(p_body, '')); v_id bigint; v_name text;
begin
  if auth.uid() is null then raise exception 'Bitte melde dich an'; end if;
  if v_body = '' then raise exception 'Bitte schreib deine Rückmeldung'; end if;
  if char_length(v_body) > 2000 then raise exception 'Die Rückmeldung ist zu lang (höchstens 2000 Zeichen)'; end if;
  if (select count(*) from public.feedback where user_id = auth.uid() and created_at > now() - interval '1 day') >= 5 then
    raise exception 'Heute hast du schon fünf Rückmeldungen geschickt. Danke! Morgen geht es weiter.';
  end if;
  insert into public.feedback (user_id, body) values (auth.uid(), v_body) returning id into v_id;
  select display_name into v_name from public.profiles where user_id = auth.uid();
  perform public._push_add(a.user_id, 'registrierung', 'f:' || v_id, format('Rückmeldung von %s', v_name),
                           left(v_body, 140) || case when char_length(v_body) > 140 then ' …' else '' end, './#admin')
     from public._admin_push_targets(auth.uid()) a;
end $$;

-- Passwort vergessen (ohne Mailversand): Anfrage an die Ligaleitung, die ein vorläufiges Passwort setzt.
-- Ohne Anmeldung aufrufbar. Antwortet immer gleich, damit sich nicht prüfen lässt, welche Adressen registriert sind.
create or replace function public.password_help(p_email text)
returns void language plpgsql security definer set search_path = public as $$
declare v_user uuid; v_name text; v_clubs text; v_id bigint;
        c_body constant text := 'Passwort vergessen: Bitte ein vorläufiges Passwort setzen (Verwaltung → Mitglieder) und es persönlich schicken.';
begin
  select u.id, p.display_name into v_user, v_name
    from auth.users u join public.profiles p on p.user_id = u.id and p.deleted_at is null
   where lower(u.email) = lower(btrim(coalesce(p_email, ''))) limit 1;
  if v_user is null then return; end if;
  -- höchstens eine Anfrage pro Konto und Stunde, insgesamt höchstens 20 pro Stunde
  if exists (select 1 from public.feedback where user_id = v_user and body = c_body and created_at > now() - interval '1 hour')
     or (select count(*) from public.feedback where body = c_body and created_at > now() - interval '1 hour') >= 20 then
    return;
  end if;
  insert into public.feedback (user_id, body) values (v_user, c_body) returning id into v_id;
  select string_agg(name, ', ' order by name) into v_clubs from public.clubs where manager_id = v_user;
  perform public._push_add(a.user_id, 'registrierung', 'pw:' || v_id,
                           format('Passwort vergessen: %s%s', v_name, coalesce(' (' || v_clubs || ')', '')),
                           'Bitte ein vorläufiges Passwort setzen und es persönlich schicken.', './#admin')
     from public._admin_push_targets(v_user) a;
end $$;

create or replace function public.admin_feedback()
returns table (id bigint, user_id uuid, display_name text, club_name text, body text, created_at timestamptz, done_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public._require_admin();
  return query
    select f.id, f.user_id, p.display_name,
           (select string_agg(c.name, ', ') from public.clubs c where c.manager_id = f.user_id),
           f.body, f.created_at, f.done_at
      from public.feedback f join public.profiles p on p.user_id = f.user_id
     order by (f.done_at is not null), f.created_at desc;
end $$;

create or replace function public.admin_feedback_done(p_id bigint, p_done boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public._require_admin();
  update public.feedback set done_at = case when p_done then coalesce(done_at, now()) end where id = p_id;
  if not found then raise exception 'Rückmeldung nicht gefunden'; end if;
end $$;

-- ---------- Schlagzeilen: Meister und Liganeuling (Spieltage 1–5) ----------
create or replace function public._report_texts_100()
returns jsonb language sql immutable as $$
select '{
  "meister_sieg": {"w": 0,
    "h": ["Der Meister liefert: {K} schlägt {J}", "Meisterlich: {E} für {K} gegen {J}", "{^Kn} {K:wird|werden} der Favoritenrolle gerecht"],
    "b": ["Der amtierende Meister {K} gewinnt {E} gegen {J}.", "Titelverteidiger {K} lässt nichts anbrennen und schlägt {J} mit {E}.", "{^Jn} {J:hat|haben} gegen den Meister {K} keine Chance: {EL}."]},
  "meister_niederlage": {"w": 0,
    "h": ["Der Meister strauchelt: {J} schlägt {K}", "Kein guter Tag für den Titelverteidiger", "{^Jn} {J:ärgert|ärgern} den Meister"],
    "b": ["Titelverteidiger {K} verliert {EL} gegen {J}.", "{^Jn} {J:schlägt|schlagen} den amtierenden Meister {K} mit {E}.", "Der Meister {K} muss sich {J} mit {EL} geschlagen geben."]},
  "meister_remis": {"w": 0,
    "h": ["Meister {K} kommt nicht über ein Remis hinaus", "Punkteteilung beim Titelverteidiger", "{^Jn} {J:trotzt|trotzen} dem Meister ein Remis ab"],
    "b": ["Der amtierende Meister {K} und {J} trennen sich {ER}.", "Für Titelverteidiger {K} reicht es gegen {J} nur zu einem {ER}.", "{^Jn} {J:holt|holen} beim {ER} einen Punkt gegen den Meister {K}."]},
  "neuling_sieg": {"w": 0,
    "h": ["Liganeuling {K} sorgt für Furore", "Neu in der Liga, schon siegreich: {K}", "{^Kn} {K:zeigt|zeigen} es den Alteingesessenen"],
    "b": ["Der Liganeuling {K} gewinnt {E} gegen {J}.", "Kaum in der Liga, schon jubelt {K}: {E} gegen {J}.", "{^Jn} {J:unterschätzt|unterschätzen} den Neuling und {J:verliert|verlieren} {EL}."]},
  "neuling_niederlage": {"w": 0,
    "h": ["Lehrgeld für den Liganeuling", "{^Jn} {J:zeigt|zeigen} dem Neuling die Grenzen", "Harter Einstieg für {K}"],
    "b": ["Liganeuling {K} unterliegt {J} mit {EL}.", "Für den Neuling {K} gibt es gegen {J} ein {EL}.", "{^Jn} {J:gewinnt|gewinnen} {E} gegen Liganeuling {K}."]},
  "neuling_remis": {"w": 0,
    "h": ["Achtungserfolg für Liganeuling {K}", "Neuling {K} holt einen Punkt", "{^Kn} {K:hält|halten} mit: {ER} gegen {J}"],
    "b": ["Liganeuling {K} trennt sich {ER} von {J}.", "Der Neuling {K} erkämpft gegen {J} ein {ER}.", "{^Jn} {J:kommt|kommen} gegen den Liganeuling {K} nicht über ein {ER} hinaus."]}
}'::jsonb;
$$;

-- Liefert für ein Spiel der Spieltage 1–5 die Kategorie (Meister vor Neuling) und die Variablen K (Verein) und J (Gegner).
-- Gewicht: Spieltag 1 = 99, je Spieltag 7 weniger (5 = 71).
create or replace function public._start_report(p_matchday uuid, p_match uuid, p_win uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_season uuid; v_no int; v_start timestamptz; v_prev uuid; m public.matches%rowtype;
        v_club uuid; v_kind text; v_champs uuid[];
begin
  select season_id, number into v_season, v_no from public.matchdays where id = p_matchday;
  if v_no > 5 then return '{}'; end if;
  select coalesce(start_at, created_at) into v_start from public.seasons where id = v_season;
  select s.id into v_prev from public.seasons s
   where s.status = 'beendet' and s.id <> v_season and coalesce(s.start_at, s.created_at) < v_start
   order by coalesce(s.start_at, s.created_at) desc limit 1;
  if v_prev is null then return '{}'; end if;
  select * into m from public.matches where id = p_match;
  select coalesce(array_agg(club_id), '{}') into v_champs from public.league_table(v_prev) where rank = 1;
  if m.home_club_id = any(v_champs) then v_club := m.home_club_id; v_kind := 'meister';
  elsif m.away_club_id = any(v_champs) then v_club := m.away_club_id; v_kind := 'meister';
  else
    select x.c into v_club from (values (1, m.home_club_id), (2, m.away_club_id)) x(o, c)
     where not exists (select 1 from public.season_clubs sc join public.seasons s on s.id = sc.season_id
                        where sc.club_id = x.c and s.status = 'beendet' and s.id <> v_season)
     order by x.o limit 1;
    if v_club is null then return '{}'; end if;
    v_kind := 'neuling';
  end if;
  return jsonb_build_object(
    'cats', jsonb_build_array(v_kind || case when p_win is null then '_remis' when p_win = v_club then '_sieg' else '_niederlage' end),
    'w', 99 - (v_no - 1) * 7,
    'vars', public._club_vars('K', v_club) || public._club_vars('J', case when v_club = m.home_club_id then m.away_club_id else m.home_club_id end));
end $$;

-- ---------- Schlagzeilen: Sensation und Verfolgerduell (17.12.2026) ----------
create or replace function public._report_texts_table()
returns jsonb language sql immutable as $$
select '{
  "sensation": {"w": 98,
    "h": ["Sensation! Schlusslicht {W} stürzt Spitzenreiter {L}", "Der Letzte schlägt den Ersten: {W} siegt {E}", "Tabellenkeller schlägt Tabellenspitze: {W} besiegt {L}"],
    "b": ["Damit hat niemand gerechnet: Das Schlusslicht {W} gewinnt {E} gegen Tabellenführer {L}.", "{^Ln} {L:reist|reisen} als Spitzenreiter an und {L:verliert|verlieren} {EL} gegen den Tabellenletzten {W}.", "Die Tabelle steht kopf: Schlusslicht {W} schlägt den Ersten {L} mit {E}."]},
  "sensation_pleiten": {"w": 98,
    "h": ["Sensation! Schlusslicht {W} stürzt Spitzenreiter {L}", "Aus dem Nichts: {W} schlägt den Tabellenführer", "Nach {PL} Pleiten: {W} schlägt den Ersten"],
    "b": ["Nach {PL} Niederlagen in Folge gelingt dem Schlusslicht {W} ausgerechnet gegen Tabellenführer {L} der Befreiungsschlag: {E}.", "{PL} Spiele, {PL} Niederlagen, und dann das: {W} schlägt Spitzenreiter {L} mit {E}.", "Ausgerechnet gegen den Ersten endet die Pleitenserie des Schlusslichts: {W} schlägt {L} mit {E}."]},
  "sensation_serie": {"w": 98,
    "h": ["Sensation! Schlusslicht {W} stoppt Spitzenreiter {L}", "Serie gerissen: {L} verliert beim Letzten", "{W} beendet die Siegesserie von {L}"],
    "b": ["{SR} Siege in Folge hatte Tabellenführer {L} gesammelt, ausgerechnet das Schlusslicht {W} beendet die Serie mit {E}.", "Der Spitzenreiter {L} kommt mit {SR} Siegen im Rücken und verliert {EL} gegen den Tabellenletzten {W}.", "Die Serie von {L} reißt beim Letzten: {W} gewinnt {E}."]},
  "sensation_doppel": {"w": 98,
    "h": ["Sensation! Schlusslicht {W} stürzt Spitzenreiter {L}", "Die Welt steht kopf: {W} schlägt {L}", "Der Letzte schlägt den Ersten: {W} siegt {E}"],
    "b": ["{PL} Niederlagen in Folge auf der einen Seite, {SR} Siege in Folge auf der anderen. Und dann gewinnt das Schlusslicht {W} {E} gegen Tabellenführer {L}.", "Eine Pleitenserie trifft auf eine Siegesserie, und die Pleitenserie gewinnt: {W} schlägt Spitzenreiter {L} mit {E}.", "Nach {PL} Niederlagen in Folge stoppt ausgerechnet das Schlusslicht {W} den Tabellenführer {L}, der zuvor {SR}-mal in Folge gewonnen hatte: {E}."]},
  "verfolgerduell": {"w": 72,
    "h": ["{W} gewinnt das Verfolgerduell", "Verfolgerduell an {W}", "{^Wn} {W:setzt|setzen} sich im Verfolgerduell durch"],
    "b": ["Im Duell der Verfolger setzt sich {W} mit {E} gegen {L} durch.", "Zweiter gegen Dritten: {W} gewinnt {E} und lässt {L} hinter sich.", "Das Verfolgerduell geht mit {E} an {W}. Für {L} ist das ein Rückschlag im Kampf um die Spitze."]},
  "verfolgerduell_remis": {"w": 72,
    "h": ["Verfolgerduell ohne Sieger", "Remis im Verfolgerduell", "{H} und {A} trennen sich im Verfolgerduell"],
    "b": ["Im Duell der Verfolger trennen sich {H} und {A} {ER}.", "Zweiter gegen Dritten endet {ER}. Keiner kann sich absetzen.", "Das Verfolgerduell zwischen {H} und {A} bringt keinen Sieger: {ER}."]}
}'::jsonb;
$$;

-- Serie eines Vereins vor einem Spieltag: Anzahl Siege (p_win) bzw. Niederlagen (not p_win) in Folge
create or replace function public._streak_before(p_season uuid, p_club uuid, p_matchday uuid, p_win boolean)
returns int language plpgsql stable security definer set search_path = public as $$
declare r record; n int := 0;
begin
  for r in select case when m.home_club_id = p_club then m.home_goals - m.away_goals else m.away_goals - m.home_goals end as diff
             from public.matches m join public.matchdays d on d.id = m.matchday_id
            where d.season_id = p_season and d.evaluated_at is not null and d.id <> p_matchday
              and p_club in (m.home_club_id, m.away_club_id)
            order by d.evaluated_at desc, d.number desc loop
    exit when (p_win and r.diff <= 0) or (not p_win and r.diff >= 0);
    n := n + 1;
  end loop;
  return n;
end $$;

-- Sensation (ab Spieltag 3: Letzter schlägt Ersten) und Verfolgerduell (ab Spieltag 5: Zweiter gegen Dritten),
-- jeweils nach der Tabelle vor dem Spieltag
create or replace function public._table_report(p_matchday uuid, p_match uuid, p_win uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_season uuid; v_no int; m public.matches%rowtype; v_los uuid; v_last int;
        rh int; ra int; ph int; pa int; v_pl int; v_sr int; v_cat text;
begin
  select season_id, number into v_season, v_no from public.matchdays where id = p_matchday;
  if v_no < 3 then return '{}'; end if;
  select * into m from public.matches where id = p_match;
  select t.rank, t.played into rh, ph from public._league_table_excl(v_season, p_matchday) t where t.club_id = m.home_club_id;
  select t.rank, t.played into ra, pa from public._league_table_excl(v_season, p_matchday) t where t.club_id = m.away_club_id;
  if coalesce(ph, 0) = 0 or coalesce(pa, 0) = 0 then return '{}'; end if;
  select max(t.rank) into v_last from public._league_table_excl(v_season, p_matchday) t;
  if p_win is not null and v_last > 1 then
    v_los := case when p_win = m.home_club_id then m.away_club_id else m.home_club_id end;
    if (p_win = m.home_club_id and rh = v_last and ra = 1) or (p_win = m.away_club_id and ra = v_last and rh = 1) then
      v_pl := public._streak_before(v_season, p_win, p_matchday, false);
      v_sr := public._streak_before(v_season, v_los, p_matchday, true);
      v_cat := case when v_pl >= 3 and v_sr >= 3 then 'sensation_doppel' when v_pl >= 3 then 'sensation_pleiten'
                    when v_sr >= 3 then 'sensation_serie' else 'sensation' end;
      return jsonb_build_object('cats', jsonb_build_array(v_cat), 'vars', jsonb_build_object('PL', v_pl, 'SR', v_sr));
    end if;
  end if;
  if v_no >= 5 and least(rh, ra) = 2 and greatest(rh, ra) = 3 then
    return jsonb_build_object('cats', jsonb_build_array(case when p_win is null then 'verfolgerduell_remis' else 'verfolgerduell' end));
  end if;
  return '{}';
end $$;

do $$
declare d text; d0 text;
begin
  d := replace(pg_get_functiondef('public._generate_reports(uuid)'::regprocedure), E'\r\n', E'\n');
  if position('_start_report' in d) > 0 then return; end if;
  d0 := d;
  d := replace(d, 'v_txt jsonb := public._report_texts() || public._report_texts_extra();',
                  'v_txt jsonb := public._report_texts() || public._report_texts_extra() || public._report_texts_100() || public._report_texts_table(); v_sr jsonb; v_tr jsonb;');
  d := replace(d, E'    v_vars := v_vars || coalesce(public._extra_report(p_matchday, m.id, v_win, v_los) -> ''vars'', ''{}'');\n',
                  E'    v_vars := v_vars || coalesce(public._extra_report(p_matchday, m.id, v_win, v_los) -> ''vars'', ''{}'');\n'
               || E'    v_sr := public._start_report(p_matchday, m.id, v_win);\n'
               || E'    v_cats := v_cats || coalesce(array(select jsonb_array_elements_text(v_sr -> ''cats'')), ''{}'');\n'
               || E'    v_vars := v_vars || coalesce(v_sr -> ''vars'', ''{}'');\n'
               || E'    v_tr := public._table_report(p_matchday, m.id, v_win);\n'
               || E'    v_cats := v_cats || coalesce(array(select jsonb_array_elements_text(v_tr -> ''cats'')), ''{}'');\n'
               || E'    v_vars := v_vars || coalesce(v_tr -> ''vars'', ''{}'');\n');
  d := replace(d, E'      v_w := (v_txt -> v_cat ->> ''w'')::int;\n',
                  E'      v_w := case when v_cat like ''meister\\_%'' or v_cat like ''neuling\\_%'' then (v_sr ->> ''w'')::int else (v_txt -> v_cat ->> ''w'')::int end;\n');
  if (length(d) - length(d0)) < 300 or position('v_sr :=' in d) = 0 or position('v_tr :=' in d) = 0
     or position('_report_texts_table()' in d) = 0 or position('(v_sr ->> ''w'')' in d) = 0 then
    raise exception '_generate_reports: Stelle nicht gefunden';
  end if;
  execute d;
end $$;

-- ---------- Rechte ----------
revoke all on function public.admin_delete_member(uuid, text), public.request_club(uuid), public.withdraw_club_request(),
  public.my_club_request(), public.admin_club_requests(), public.admin_decide_club_request(bigint, boolean, text),
  public.chat_list(text, bigint, int), public.chat_send(text, text), public.chat_delete(bigint),
  public.feedback_send(text), public.admin_feedback(), public.admin_feedback_done(bigint, boolean),
  public.admin_push_cc_get(), public.admin_push_cc_set(uuid), public.push_admin_cc_active() from public, anon;
grant execute on function public.admin_delete_member(uuid, text), public.request_club(uuid), public.withdraw_club_request(),
  public.my_club_request(), public.admin_club_requests(), public.admin_decide_club_request(bigint, boolean, text),
  public.chat_list(text, bigint, int), public.chat_send(text, text), public.chat_delete(bigint),
  public.feedback_send(text), public.admin_feedback(), public.admin_feedback_done(bigint, boolean),
  public.admin_push_cc_get(), public.admin_push_cc_set(uuid), public.push_admin_cc_active() to authenticated;
revoke all on function public.password_help(text) from public;
grant execute on function public.password_help(text) to anon, authenticated;
revoke all on function public._chat_allowed(text), public._chat_cleanup(), public._report_texts_100(),
  public._start_report(uuid, uuid, uuid), public._admin_push_targets(uuid), public._report_texts_table(),
  public._streak_before(uuid, uuid, uuid, boolean), public._table_report(uuid, uuid, uuid) from public, anon, authenticated;

-- ---------- Zeitsteuerung ----------
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'chancenliga_chat_aufraeumen';
    perform cron.schedule('chancenliga_chat_aufraeumen', '17 3 * * *', 'select public._chat_cleanup()');
  end if;
end $$;


-- Von Hand zugewiesene Interviews: Daten des letzten ausgewerteten Spiels ({Y}, {E}, {T}, {N})
create or replace function public._iv_last_vars(p_season uuid, p_club uuid, p_kind text, out vars jsonb, out origin uuid)
language plpgsql stable security definer set search_path = public as $$
declare m record; v_own int; v_opp int;
begin
  vars := '{}'::jsonb;
  select mt.* into m from public.matches mt join public.matchdays d on d.id = mt.matchday_id
   where d.season_id = p_season and d.evaluated_at is not null and mt.home_goals is not null
     and p_club in (mt.home_club_id, mt.away_club_id)
   order by d.number desc limit 1;
  if m.id is null then return; end if;
  origin := m.id;
  v_own := case when m.home_club_id = p_club then m.home_goals else m.away_goals end;
  v_opp := case when m.home_club_id = p_club then m.away_goals else m.home_goals end;
  vars := public._club_vars('Y', case when m.home_club_id = p_club then m.away_club_id else m.home_club_id end)
          || jsonb_build_object('E', format('%s:%s', v_own, v_opp), 'T', v_own + v_opp);
  if p_kind = 'siegesserie' then vars := vars || jsonb_build_object('N', public._win_streak(p_season, p_club));
  elsif p_kind = 'niederlagenserie' then vars := vars || jsonb_build_object('N', public._loss_streak(p_season, p_club));
  end if;
end $$;

create or replace function public.admin_interview_assign(p_club uuid, p_question bigint, p_custom text default null, p_answers text[] default null)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_season uuid; v_q bigint; v_kind text; v_id bigint; i int; v_after int; v_last record;
begin
  perform public._require_admin();
  select sc.season_id into v_season from public.season_clubs sc join public.seasons s on s.id = sc.season_id
   where sc.club_id = p_club and s.status = 'laufend';
  if v_season is null then raise exception 'Der Verein spielt in keiner laufenden Saison'; end if;
  if p_custom is not null and btrim(p_custom) <> '' then
    if p_answers is null or cardinality(array_remove(p_answers, '')) not between 2 and 10 then
      raise exception 'Bitte 2 bis 10 Antworten angeben';
    end if;
    insert into public.interview_questions (kind, text, active) values ('admin', btrim(p_custom), false) returning id into v_q;
    for i in 1..cardinality(p_answers) loop
      if btrim(p_answers[i]) <> '' then
        insert into public.interview_answers (question_id, text, typ, sort) values (v_q, btrim(p_answers[i]), 'eigen', i);
      end if;
    end loop;
    v_kind := 'admin';
  else
    select id, kind into v_q, v_kind from public.interview_questions where id = p_question;
    if v_q is null then raise exception 'Frage nicht gefunden'; end if;
  end if;
  select coalesce(max(d.number), 0) into v_after from public.matchdays d where d.season_id = v_season and d.evaluated_at is not null;
  select * into v_last from public._iv_last_vars(v_season, p_club, v_kind);
  v_id := public._iv_offer(p_club, public._iv_next_match(v_season, p_club, v_after), v_kind, v_last.origin, v_last.vars, v_q, true);
  if v_id is null then raise exception 'Für diesen Verein gibt es kein offenes Spiel mehr'; end if;
  -- Harry fragt im Auftrag: Kategorie bleibt für die Berichtssätze erhalten, Vorrang wie Admin
  update public.interviews set prio = 0 where id = v_id;
  perform public._log('interview_angesetzt', format('Harry Hirsch befragt %s', (select name from public.clubs where id = p_club)), null,
                      jsonb_build_object('interview', v_id));
  return v_id;
end $$;

revoke all on function public._iv_last_vars(uuid, uuid, text) from public, anon, authenticated;
