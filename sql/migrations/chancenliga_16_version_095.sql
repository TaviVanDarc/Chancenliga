-- =====================================================================
-- Chancenliga 0.9.5
-- Kommentare, Zeitungsarchiv (Tabelle nach Spieltag), Zeitungen beim
-- Saisonstart leeren, Meldung bei Ergebniskorrektur, Mitgliederverwaltung
-- (Liste, Passwort setzen). Mehrfach ausführbar.
-- =====================================================================

-- ---------- Kommentare ----------
create table if not exists public.comments (
  id          bigint generated always as identity primary key,
  target_kind text not null check (target_kind in ('bericht', 'meldung', 'umfrage', 'meister')),
  target_id   text not null,
  user_id     uuid not null references public.profiles(user_id) on delete cascade,
  body        text not null check (char_length(body) between 1 and 1000),
  created_at  timestamptz not null default now()
);
create index if not exists comments_target on public.comments (target_kind, target_id, created_at);
alter table public.comments enable row level security;
revoke all on public.comments from anon, authenticated;

-- Liste der Kommentare zu mehreren Zielen einer Art
create or replace function public.comments_list(p_kind text, p_ids text[])
returns table (id bigint, target_id text, user_id uuid, author text, club_id uuid, body text, created_at timestamptz, can_delete boolean)
language sql stable security definer set search_path = public as $$
  select c.id, c.target_id, c.user_id, p.display_name,
         (select cl.id from public.clubs cl where cl.manager_id = c.user_id and not cl.is_ai order by cl.created_at limit 1),
         c.body, c.created_at,
         (c.user_id = auth.uid() or public.is_admin())
    from public.comments c
    join public.profiles p on p.user_id = c.user_id
   where auth.uid() is not null
     and c.target_kind = p_kind and c.target_id = any(p_ids)
   order by c.created_at, c.id;
$$;

create or replace function public.add_comment(p_kind text, p_target text, p_body text)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_body text := btrim(coalesce(p_body, ''));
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
  else
    raise exception 'Unbekannte Art';
  end if;
  insert into public.comments (target_kind, target_id, user_id, body)
  values (p_kind, p_target, auth.uid(), v_body) returning id into v_id;
  return v_id;
end $$;

create or replace function public.delete_comment(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
declare v_user uuid;
begin
  if auth.uid() is null then raise exception 'Bitte melde dich an'; end if;
  select user_id into v_user from public.comments where id = p_id;
  if not found then raise exception 'Kommentar nicht gefunden'; end if;
  if v_user <> auth.uid() and not public.is_admin() then raise exception 'Du kannst nur eigene Kommentare löschen'; end if;
  delete from public.comments where id = p_id;
end $$;

-- Kommentare verschwinden mit ihrem Ziel
create or replace function public._trg_comments_gone()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_table_name = 'news' then
    delete from public.comments where target_kind = 'meldung' and target_id = old.id::text;
  elsif tg_table_name = 'polls' then
    delete from public.comments where target_kind = 'umfrage' and target_id = old.id::text;
  elsif tg_table_name = 'match_reports' then
    delete from public.comments where target_kind = 'bericht' and target_id = old.match_id::text;
  end if;
  return old;
end $$;
drop trigger if exists comments_gone on public.news;
create trigger comments_gone after delete on public.news for each row execute function public._trg_comments_gone();
drop trigger if exists comments_gone on public.polls;
create trigger comments_gone after delete on public.polls for each row execute function public._trg_comments_gone();
drop trigger if exists comments_gone on public.match_reports;
create trigger comments_gone after delete on public.match_reports for each row execute function public._trg_comments_gone();

-- Kommentare zum Meisterbericht verschwinden mit der ersten Auswertung der neuen Saison
create or replace function public._cleanup_news(p_matchday uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from public.news n
   where public._until_gone(n.until_kind, n.until_season, n.until_number, n.created_at, p_matchday);
  delete from public.polls p
   where public._until_gone(p.show_kind, p.show_season, p.show_number, p.created_at, p_matchday)
     and not public._until_active(p.vote_kind, p.vote_season, p.vote_number, p.created_at);
  delete from public.comments c
   where c.target_kind = 'meister'
     and c.target_id <> (select season_id::text from public.matchdays where id = p_matchday);
end $$;

-- ---------- Zeitungsarchiv: Tabelle nach einem bestimmten Spieltag ----------
create or replace function public.league_table_at(p_season uuid, p_number int)
returns table(rank integer, club_id uuid, short_name text, name text, played integer, won integer, drawn integer, lost integer,
              goals_for integer, goals_against integer, goal_diff integer, points integer, is_inactive boolean)
language sql stable security definer set search_path = public as $$
  with sc as (
    select club_id, is_inactive from public.season_clubs where season_id = p_season
  ),
  games as (
    select m.home_club_id as club, m.away_club_id as opp, m.home_goals as gf, m.away_goals as ga
      from public.matches m join public.matchdays d on d.id = m.matchday_id
     where d.season_id = p_season and d.evaluated_at is not null and d.number <= p_number
    union all
    select m.away_club_id, m.home_club_id, m.away_goals, m.home_goals
      from public.matches m join public.matchdays d on d.id = m.matchday_id
     where d.season_id = p_season and d.evaluated_at is not null and d.number <= p_number
  ),
  base as (
    select sc.club_id, sc.is_inactive,
           count(g.club)::int as played,
           (count(g.club) filter (where g.gf > g.ga))::int as won,
           (count(g.club) filter (where g.gf = g.ga))::int as drawn,
           (count(g.club) filter (where g.gf < g.ga))::int as lost,
           coalesce(sum(g.gf), 0)::int as gf,
           coalesce(sum(g.ga), 0)::int as ga,
           coalesce(sum(case when g.gf > g.ga then 3 when g.gf = g.ga then 1 else 0 end), 0)::int as pts,
           coalesce(max(g.gf - g.ga) filter (where g.gf > g.ga), 0) as max_win,
           coalesce(max(g.ga - g.gf) filter (where g.ga > g.gf), 0) as max_loss
      from sc left join games g on g.club = sc.club_id
     group by sc.club_id, sc.is_inactive
  ),
  h2h as (
    select b.club_id,
           coalesce(sum(case when g.gf > g.ga then 3 when g.gf = g.ga then 1 else 0 end), 0) as h_pts,
           coalesce(sum(g.gf - g.ga), 0) as h_gd
      from base b
      left join games g
        on g.club = b.club_id
       and exists (select 1 from base o
                    where o.club_id = g.opp and o.pts = b.pts
                      and o.gf - o.ga = b.gf - b.ga and o.won = b.won)
     group by b.club_id
  )
  select (rank() over (order by b.pts desc, b.gf - b.ga desc, b.won desc,
                               h.h_pts desc, h.h_gd desc, b.max_win desc, b.max_loss asc))::int,
         b.club_id, c.short_name, c.name,
         b.played, b.won, b.drawn, b.lost, b.gf, b.ga, b.gf - b.ga, b.pts, b.is_inactive
    from base b
    join h2h h on h.club_id = b.club_id
    join public.clubs c on c.id = b.club_id
   order by 1, c.short_name;
$$;

-- ---------- Saisonstart: alte Spielberichte (und ihre Kommentare) löschen ----------
do $$
declare d text; s text := E'    raise exception ''Bitte zuerst den Spielplan erstellen'';\n  end if;\n';
        add text := E'  -- Zeitung der Vorsaison leeren (Ergebnisse und Tabellen bleiben)\n  delete from public.match_reports where season_id <> p_season;\n';
begin
  d := replace(pg_get_functiondef('public.admin_start_season(uuid,uuid,integer[])'::regprocedure), E'\r\n', E'\n');
  if position('Zeitung der Vorsaison leeren' in d) > 0 then return; end if;
  if position(s in d) = 0 then raise exception 'admin_start_season: Stelle nicht gefunden'; end if;
  d := replace(d, s, s || add);
  execute d;
end $$;

-- ---------- Ergebniskorrektur: immer eine Meldung in der Zeitung (2 Spieltage) ----------
do $$
declare d text;
        s text := E'  update public.matches set home_goals = p_home_chances, away_goals = p_away_chances where id = p_match;\n';
        add text := E'  -- Transparenz: Korrektur als Meldung für zwei Spieltage\n'
          || E'  declare v_last int; v_max int; v_home text; v_away text;\n'
          || E'  begin\n'
          || E'    select max(number) filter (where evaluated_at is not null), max(number) into v_last, v_max\n'
          || E'      from public.matchdays where season_id = v_d.season_id;\n'
          || E'    select name into v_home from public.clubs where id = v_m.home_club_id;\n'
          || E'    select name into v_away from public.clubs where id = v_m.away_club_id;\n'
          || E'    insert into public.news (title, body, created_by, until_kind, until_season, until_number)\n'
          || E'    values (format(''Ergebnis korrigiert: Spieltag %s'', v_d.number),\n'
          || E'            format(E''%s – %s: %s:%s wird zu %s:%s.\\nGrund: %s'', v_home, v_away, v_m.home_goals, v_m.away_goals, p_home_chances, p_away_chances, btrim(p_reason)),\n'
          || E'            auth.uid(),\n'
          || E'            case when coalesce(v_last, 0) + 2 <= v_max then ''spieltag'' else ''saisonende'' end,\n'
          || E'            v_d.season_id,\n'
          || E'            case when coalesce(v_last, 0) + 2 <= v_max then coalesce(v_last, 0) + 2 end);\n'
          || E'  end;\n';
begin
  d := replace(pg_get_functiondef('public.admin_correct_result(uuid,integer,integer,text)'::regprocedure), E'\r\n', E'\n');
  if position('Korrektur als Meldung' in d) > 0 then return; end if;
  if position(s in d) = 0 then raise exception 'admin_correct_result: Stelle nicht gefunden'; end if;
  d := replace(d, s, s || add);
  execute d;
end $$;

-- ---------- Mitgliederverwaltung ----------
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
     order by lower(p.display_name);
end $$;

create or replace function public.admin_set_password(p_user uuid, p_password text)
returns void language plpgsql security definer set search_path = public as $$
declare v_name text;
begin
  perform public._require_admin();
  if char_length(coalesce(p_password, '')) < 6 then raise exception 'Das Passwort braucht mindestens 6 Zeichen'; end if;
  select display_name into v_name from public.profiles where user_id = p_user;
  if v_name is null then raise exception 'Mitglied nicht gefunden'; end if;
  update auth.users set encrypted_password = extensions.crypt(p_password, extensions.gen_salt('bf')), updated_at = now()
   where id = p_user;
  perform public._log('passwort_gesetzt', format('Neues Passwort für %s', v_name), null, jsonb_build_object('user_id', p_user));
end $$;

-- ---------- Rechte ----------
revoke all on function public.comments_list(text, text[]) from public, anon;
revoke all on function public.add_comment(text, text, text) from public, anon;
revoke all on function public.delete_comment(bigint) from public, anon;
revoke all on function public.league_table_at(uuid, int) from public, anon;
revoke all on function public.admin_members() from public, anon;
revoke all on function public.admin_set_password(uuid, text) from public, anon;
grant execute on function public.comments_list(text, text[]) to authenticated;
grant execute on function public.add_comment(text, text, text) to authenticated;
grant execute on function public.delete_comment(bigint) to authenticated;
grant execute on function public.league_table_at(uuid, int) to authenticated;
grant execute on function public.admin_members() to authenticated;
grant execute on function public.admin_set_password(uuid, text) to authenticated;
revoke all on function public._trg_comments_gone() from public, anon, authenticated;
