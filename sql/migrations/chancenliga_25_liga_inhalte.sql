-- =====================================================================
-- Chancenliga 1.5, Teil 6: Meldungen, Umfragen, Kommentare und Chats je Liga
-- Meldungen und Umfragen gehören einer Liga oder allen (league_id leer = alle Ligen, nur Haupt-Admin).
-- Liga-Admins verwalten Meldungen und Umfragen ihrer Liga. Lesen dürfen alle; abstimmen und kommentieren
-- nur Mitglieder der Liga (für alles andere gibt es den Welt-Chat). Liga-Chats sind intern; der Haupt-Admin
-- sieht alle. Mehrfach ausführbar.
-- =====================================================================

alter table public.news add column if not exists league_id uuid references public.leagues(id);
alter table public.polls add column if not exists league_id uuid references public.leagues(id);
alter table public.chat_messages add column if not exists league_id uuid references public.leagues(id);
create index if not exists chat_messages_league on public.chat_messages (channel, league_id, id);

-- ---------- Zugehörigkeit ----------
-- Spielt das angemeldete Mitglied mit einem Verein in dieser Liga? (offene Spielzeit, sonst zuletzt gespielte Saison)
create or replace function public._user_in_league(p_league uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.clubs c
     where c.manager_id = auth.uid() and public._league_of_club(c.id) = p_league);
$$;

-- Meldung/Umfrage verwalten: ohne Liga nur der Haupt-Admin, sonst Haupt-Admin oder Admin dieser Liga
create or replace function public._require_content_admin(p_league uuid)
returns void language plpgsql stable security definer set search_path = public as $$
begin
  if p_league is null then perform public._require_admin(); else perform public._require_league_admin(p_league); end if;
end $$;

-- Ligen für die Seite: alle Ligen mit System; eigene markiert, verwaltbare markiert
create or replace function public.leagues_overview()
returns table (league_id uuid, league_name text, level int, system_id uuid, system_name text, mine boolean, manage boolean,
               season_id uuid)
language sql stable security definer set search_path = public as $$
  select l.id, l.name, l.level, y.id, y.name, public._user_in_league(l.id), public.is_league_admin(l.id),
         (select s.id from public.seasons s where s.league_id = l.id
           order by case s.status when 'laufend' then 0 when 'planung' then 1 else 2 end, coalesce(s.start_at, s.created_at) desc limit 1)
    from public.leagues l join public.league_systems y on y.id = l.system_id
   order by y.sort, y.created_at, l.level;
$$;

-- ---------- Meldungen ----------
drop function if exists public.admin_save_news(bigint, text, text, text, uuid, integer);
create or replace function public.admin_save_news(p_id bigint, p_title text, p_body text, p_until text default 'dauerhaft',
                                                  p_season uuid default null, p_number int default null, p_league uuid default null)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_until text := coalesce(p_until, 'dauerhaft'); v_old uuid;
begin
  perform public._require_content_admin(p_league);
  if p_id is not null then
    select league_id into v_old from public.news where id = p_id;
    if not found then raise exception 'Meldung nicht gefunden'; end if;
    perform public._require_content_admin(v_old);
  end if;
  if p_league is not null and p_season is not null and public._league_of_season(p_season) is distinct from p_league then
    raise exception 'Die Saison gehört zu einer anderen Liga';
  end if;
  if coalesce(btrim(p_title), '') = '' then raise exception 'Bitte eine Überschrift eingeben'; end if;
  if char_length(btrim(p_title)) > 120 then raise exception 'Die Überschrift ist zu lang (höchstens 120 Zeichen)'; end if;
  if char_length(coalesce(p_body, '')) > 4000 then raise exception 'Der Text ist zu lang (höchstens 4000 Zeichen)'; end if;
  if v_until not in ('auswertung', 'spieltag', 'saisonende', 'dauerhaft') then raise exception 'Unbekannte Laufzeit'; end if;
  if v_until in ('spieltag', 'saisonende') and p_season is null then raise exception 'Für diese Laufzeit wird eine Saison gebraucht'; end if;
  if v_until = 'spieltag' and not exists (select 1 from public.matchdays where season_id = p_season and number = p_number) then
    raise exception 'Diesen Spieltag gibt es in der Saison nicht';
  end if;
  if p_id is null then
    insert into public.news (title, body, created_by, until_kind, until_season, until_number, league_id)
    values (btrim(p_title), coalesce(p_body, ''), auth.uid(), v_until,
            case when v_until in ('spieltag', 'saisonende') then p_season end,
            case when v_until = 'spieltag' then p_number end, p_league)
    returning id into v_id;
    perform public._log('meldung_veroeffentlicht', btrim(p_title), null, jsonb_build_object('id', v_id, 'bis', v_until, 'league_id', p_league));
  else
    update public.news set title = btrim(p_title), body = coalesce(p_body, ''), updated_at = now(),
           until_kind = v_until,
           until_season = case when v_until in ('spieltag', 'saisonende') then p_season end,
           until_number = case when v_until = 'spieltag' then p_number end,
           league_id = p_league
     where id = p_id returning id into v_id;
    perform public._log('meldung_bearbeitet', btrim(p_title), null, jsonb_build_object('id', v_id, 'bis', v_until, 'league_id', p_league));
  end if;
  return v_id;
end $$;

create or replace function public.admin_delete_news(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
declare v_title text; v_league uuid;
begin
  select title, league_id into v_title, v_league from public.news where id = p_id;
  if v_title is null then raise exception 'Meldung nicht gefunden'; end if;
  perform public._require_content_admin(v_league);
  delete from public.news where id = p_id;
  perform public._log('meldung_geloescht', v_title, jsonb_build_object('id', p_id, 'league_id', v_league), null);
end $$;

-- ---------- Umfragen ----------
drop function if exists public.admin_save_poll(text, text[], boolean, text, integer, text, integer, uuid);
create or replace function public.admin_save_poll(p_question text, p_options text[], p_multi boolean, p_vote_until text, p_vote_number int,
                                                  p_show_until text, p_show_number int, p_season uuid, p_league uuid default null)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_opts text[]; i int;
begin
  perform public._require_content_admin(p_league);
  if p_league is not null and p_season is not null and public._league_of_season(p_season) is distinct from p_league then
    raise exception 'Die Saison gehört zu einer anderen Liga';
  end if;
  if coalesce(btrim(p_question), '') = '' then raise exception 'Bitte eine Frage eingeben'; end if;
  if char_length(btrim(p_question)) > 200 then raise exception 'Die Frage ist zu lang (höchstens 200 Zeichen)'; end if;
  select array_agg(btrim(o) order by n) into v_opts
    from unnest(p_options) with ordinality as t(o, n) where coalesce(btrim(o), '') <> '';
  if coalesce(cardinality(v_opts), 0) < 2 or cardinality(v_opts) > 10 then
    raise exception 'Bitte 2 bis 10 Antworten angeben';
  end if;
  if exists (select 1 from unnest(v_opts) o where char_length(o) > 100) then raise exception 'Eine Antwort ist zu lang (höchstens 100 Zeichen)'; end if;
  if (select count(distinct lower(o)) from unnest(v_opts) o) <> cardinality(v_opts) then raise exception 'Jede Antwort darf nur einmal vorkommen'; end if;
  perform public._check_until(p_vote_until, p_season, p_vote_number);
  perform public._check_until(p_show_until, p_season, p_show_number);
  insert into public.polls (question, multi, vote_kind, vote_season, vote_number, show_kind, show_season, show_number, created_by, league_id)
  values (btrim(p_question), coalesce(p_multi, false),
          p_vote_until, case when p_vote_until in ('spieltag', 'saisonende') then p_season end,
          case when p_vote_until = 'spieltag' then p_vote_number end,
          p_show_until, case when p_show_until in ('spieltag', 'saisonende') then p_season end,
          case when p_show_until = 'spieltag' then p_show_number end, auth.uid(), p_league)
  returning id into v_id;
  for i in 1 .. cardinality(v_opts) loop
    insert into public.poll_options (poll_id, pos, label) values (v_id, i, v_opts[i]);
  end loop;
  perform public._log('umfrage_erstellt', btrim(p_question), null, jsonb_build_object('id', v_id, 'league_id', p_league));
  return v_id;
end $$;

create or replace function public.admin_delete_poll(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
declare v_q text; v_league uuid;
begin
  select question, league_id into v_q, v_league from public.polls where id = p_id;
  if v_q is null then raise exception 'Umfrage nicht gefunden'; end if;
  perform public._require_content_admin(v_league);
  delete from public.polls where id = p_id;
  perform public._log('umfrage_geloescht', v_q, jsonb_build_object('id', p_id, 'league_id', v_league), null);
end $$;

create or replace function public.vote_poll(p_poll bigint, p_options bigint[])
returns void language plpgsql security definer set search_path = public as $$
declare p public.polls%rowtype; v_n int;
begin
  if auth.uid() is null then raise exception 'Bitte zuerst anmelden'; end if;
  select * into p from public.polls where id = p_poll for update;
  if not found then raise exception 'Umfrage nicht gefunden'; end if;
  if p.league_id is not null and not (public.is_league_admin(p.league_id) or public._user_in_league(p.league_id)) then
    raise exception 'Abstimmen können nur Mitglieder dieser Liga';
  end if;
  if not public._until_active(p.vote_kind, p.vote_season, p.vote_number, p.created_at) then
    raise exception 'Die Abstimmung ist bereits beendet';
  end if;
  if exists (select 1 from public.poll_votes where poll_id = p_poll and user_id = auth.uid()) then
    raise exception 'Du hast bei dieser Umfrage schon abgestimmt';
  end if;
  select count(distinct o) into v_n from unnest(p_options) o;
  if v_n < 1 then raise exception 'Bitte mindestens eine Antwort wählen'; end if;
  if v_n <> cardinality(p_options) then raise exception 'Jede Antwort nur einmal wählen'; end if;
  if not p.multi and v_n > 1 then raise exception 'Bei dieser Umfrage ist nur eine Antwort erlaubt'; end if;
  if exists (select 1 from unnest(p_options) o where not exists (select 1 from public.poll_options x where x.id = o and x.poll_id = p_poll)) then
    raise exception 'Unbekannte Antwort';
  end if;
  insert into public.poll_votes (poll_id, option_id, user_id) select p_poll, o, auth.uid() from unnest(p_options) o;
end $$;

-- Umfragen für die Zeitung: mit Liga; „alle“ (Verwaltung) für Haupt-Admin und Liga-Admins (deren Ligen)
create or replace function public.polls_feed(p_all boolean default false)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v jsonb;
begin
  if auth.uid() is null then raise exception 'Bitte zuerst anmelden'; end if;
  if p_all and not (public.is_admin() or exists (select 1 from public.league_admins where user_id = auth.uid())) then
    raise exception 'Nur für Administratoren';
  end if;
  select coalesce(jsonb_agg(x order by (x->>'created_at') desc), '[]'::jsonb) into v from (
    select jsonb_build_object(
      'id', p.id, 'question', p.question, 'multi', p.multi, 'created_at', p.created_at, 'league_id', p.league_id,
      'vote_kind', p.vote_kind, 'vote_number', p.vote_number, 'show_kind', p.show_kind, 'show_number', p.show_number,
      'voting_open', public._until_active(p.vote_kind, p.vote_season, p.vote_number, p.created_at),
      'may_vote', p.league_id is null or public.is_league_admin(p.league_id) or public._user_in_league(p.league_id),
      'visible', public._until_active(p.show_kind, p.show_season, p.show_number, p.created_at),
      'voters', (select count(distinct user_id) from public.poll_votes v where v.poll_id = p.id),
      'has_voted', exists (select 1 from public.poll_votes v where v.poll_id = p.id and v.user_id = auth.uid()),
      'my_options', coalesce((select jsonb_agg(option_id) from public.poll_votes v where v.poll_id = p.id and v.user_id = auth.uid()), '[]'::jsonb),
      'options', (select jsonb_agg(jsonb_build_object('id', o.id, 'label', o.label,
                    'votes', (select count(*) from public.poll_votes v where v.option_id = o.id)) order by o.pos)
                    from public.poll_options o where o.poll_id = p.id)) as x
      from public.polls p
     where (p_all and (public.is_admin() or public.is_league_admin(p.league_id)))
        or (not p_all and (public._until_active(p.show_kind, p.show_season, p.show_number, p.created_at)
                           or public._until_active(p.vote_kind, p.vote_season, p.vote_number, p.created_at)))
  ) t;
  return v;
end $$;

-- ---------- Kommentare: nur Mitglieder der Liga, zu der der Artikel gehört ----------
create or replace function public._target_league(p_kind text, p_target text)
returns uuid language sql stable security definer set search_path = public as $$
  select case p_kind
    when 'bericht' then (select public._league_of_season(r.season_id) from public.match_reports r where r.match_id::text = p_target limit 1)
    when 'meldung' then (select n.league_id from public.news n where n.id::text = p_target)
    when 'umfrage' then (select p.league_id from public.polls p where p.id::text = p_target)
    when 'meister' then (select public._league_of_season(s.id) from public.seasons s where s.id::text = p_target)
  end;
$$;

-- Pokalberichte gehören zum Ligasystem: kommentieren darf, wer im Pokal mitspielt
create or replace function public.add_comment(p_kind text, p_target text, p_body text)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_body text := btrim(coalesce(p_body, '')); v_league uuid;
begin
  if auth.uid() is null then raise exception 'Bitte melde dich an'; end if;
  if v_body = '' then raise exception 'Bitte einen Kommentar eingeben'; end if;
  if char_length(v_body) > 1000 then raise exception 'Der Kommentar ist zu lang (höchstens 1000 Zeichen)'; end if;
  if p_kind = 'bericht' then
    if not exists (select 1 from public.match_reports where match_id::text = p_target) then raise exception 'Bericht nicht gefunden'; end if;
  elsif p_kind = 'meldung' then
    if not exists (select 1 from public.news where id::text = p_target) then raise exception 'Meldung nicht gefunden'; end if;
  elsif p_kind = 'umfrage' then
    if not exists (select 1 from public.polls where id::text = p_target) then raise exception 'Umfrage nicht gefunden'; end if;
  elsif p_kind = 'meister' then
    if not exists (select 1 from public.season_reports where season_id::text = p_target) then raise exception 'Meisterbericht nicht gefunden'; end if;
  elsif p_kind = 'pokal' then
    if not exists (select 1 from public.cup_reports where match_id::text = p_target) then raise exception 'Bericht nicht gefunden'; end if;
    if not public.is_admin() and not exists (
         select 1 from public.cup_reports r join public.cup_matches m on m.id = r.match_id join public.cup_rounds cr on cr.id = m.round_id
           join public.cup_clubs cc on cc.cup_id = cr.cup_id join public.clubs c on c.id = cc.club_id
          where r.match_id::text = p_target and c.manager_id = auth.uid()) then
      raise exception 'Kommentieren können nur Teilnehmer dieses Pokals. Für alles andere gibt es den Welt-Chat.';
    end if;
  else
    raise exception 'Unbekannte Art';
  end if;
  v_league := public._target_league(p_kind, p_target);
  if v_league is not null and not (public.is_league_admin(v_league) or public._user_in_league(v_league)) then
    raise exception 'Kommentieren können nur Mitglieder dieser Liga. Für alles andere gibt es den Welt-Chat.';
  end if;
  insert into public.comments (target_kind, target_id, user_id, body)
  values (p_kind, p_target, auth.uid(), v_body) returning id into v_id;
  return v_id;
end $$;

-- ---------- Chats: Welt für alle, Liga-Chat je Liga (intern, Haupt-Admin sieht alle) ----------
drop function if exists public.chat_send(text, text);
drop function if exists public.chat_list(text, bigint, integer);
drop function if exists public._chat_allowed(text);

create or replace function public._chat_allowed(p_channel text, p_league uuid default null)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null
     and exists (select 1 from public.profiles where user_id = auth.uid() and deleted_at is null)
     and case p_channel
           when 'welt' then true
           when 'liga' then p_league is not null and (public.is_league_admin(p_league) or public._user_in_league(p_league))
           else false end;
$$;

-- Ohne Liga-Angabe im Liga-Chat: die (erste) eigene Liga
create or replace function public._chat_league(p_channel text, p_league uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select case when p_channel <> 'liga' then null
              else coalesce(p_league, (select public._league_of_club(c.id) from public.clubs c
                                        where c.manager_id = auth.uid() and not c.is_ai order by c.created_at limit 1)) end;
$$;

create or replace function public.chat_send(p_channel text, p_body text, p_league uuid default null)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_body text := btrim(coalesce(p_body, '')); v_id bigint; v_league uuid := public._chat_league(p_channel, p_league);
begin
  if not public._chat_allowed(p_channel, v_league) then raise exception 'Kein Zugang zu diesem Chat'; end if;
  if v_body = '' then raise exception 'Bitte eine Nachricht eingeben'; end if;
  if char_length(v_body) > 500 then raise exception 'Die Nachricht ist zu lang (höchstens 500 Zeichen)'; end if;
  if (select count(*) from public.chat_messages where user_id = auth.uid() and created_at > now() - interval '1 minute') >= 10 then
    raise exception 'Zu viele Nachrichten in kurzer Zeit. Bitte kurz warten.';
  end if;
  insert into public.chat_messages (channel, user_id, body, league_id) values (p_channel, auth.uid(), v_body, v_league) returning id into v_id;
  return v_id;
end $$;

create or replace function public.chat_list(p_channel text, p_before bigint default null, p_limit int default 50, p_league uuid default null)
returns table (id bigint, user_id uuid, author text, club_id uuid, body text, created_at timestamptz, can_delete boolean)
language plpgsql stable security definer set search_path = public as $$
declare v_league uuid := public._chat_league(p_channel, p_league);
begin
  if not public._chat_allowed(p_channel, v_league) then raise exception 'Kein Zugang zu diesem Chat'; end if;
  return query
    select m.id, m.user_id, p.display_name || case when p.deleted_at is not null then ' (ehemalig)' else '' end,
           (select cl.id from public.clubs cl where cl.manager_id = m.user_id and not cl.is_ai
             order by (public._league_of_club(cl.id) is not distinct from v_league) desc, cl.created_at limit 1),
           m.body, m.created_at, (m.user_id = auth.uid() or public.is_admin())
      from public.chat_messages m join public.profiles p on p.user_id = m.user_id
     where m.channel = p_channel and m.league_id is not distinct from v_league
       and (p_before is null or m.id < p_before)
       and m.created_at > now() - interval '30 days'
     order by m.id desc
     limit least(greatest(coalesce(p_limit, 50), 1), 200);
end $$;

-- Liga-Chats gibt es erst, wenn es mehr als eine Liga gibt (für die Seite)
create or replace function public.league_chat_enabled()
returns boolean language sql stable security definer set search_path = public as $$
  select (select count(*) from public.leagues) > 1;
$$;

-- ---------- Rechte ----------
revoke all on function public._user_in_league(uuid), public._require_content_admin(uuid), public._target_league(text, text),
  public._chat_allowed(text, uuid), public._chat_league(text, uuid) from public, anon, authenticated;
revoke all on function public.leagues_overview(), public.admin_save_news(bigint, text, text, text, uuid, int, uuid),
  public.admin_save_poll(text, text[], boolean, text, int, text, int, uuid, uuid),
  public.chat_send(text, text, uuid), public.chat_list(text, bigint, int, uuid), public.league_chat_enabled() from public, anon;
grant execute on function public.leagues_overview(), public.admin_save_news(bigint, text, text, text, uuid, int, uuid),
  public.admin_save_poll(text, text[], boolean, text, int, text, int, uuid, uuid),
  public.chat_send(text, text, uuid), public.chat_list(text, bigint, int, uuid), public.league_chat_enabled() to authenticated;
