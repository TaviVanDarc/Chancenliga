-- =====================================================================
-- Chancenliga 1.5, Teil 1: Ligasysteme und Ligen
-- Jede Saison gehört zu genau einer Liga. Saisons derselben Spielzeit tragen denselben Namen.
-- Die laufende Saison 1 wird der Liga „Chancenliga“ im System „Chancenliga“ zugeordnet;
-- für die Spieler ändert sich dadurch nichts. Mehrfach ausführbar.
-- =====================================================================

-- ---------- Tabellen ----------
create table if not exists public.league_systems (
  id          uuid primary key default gen_random_uuid(),
  name        text not null unique check (char_length(btrim(name)) between 2 and 40),
  sort        int not null default 1,
  created_at  timestamptz not null default now()
);
create table if not exists public.leagues (
  id          uuid primary key default gen_random_uuid(),
  system_id   uuid not null references public.league_systems(id),
  name        text not null check (char_length(btrim(name)) between 2 and 40),
  level       int not null check (level between 1 and 9),
  created_at  timestamptz not null default now(),
  unique (system_id, level),
  unique (name)
);
create table if not exists public.league_admins (
  league_id   uuid not null references public.leagues(id) on delete cascade,
  user_id     uuid not null references public.profiles(user_id) on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (league_id, user_id)
);

alter table public.league_systems enable row level security;
alter table public.leagues enable row level security;
alter table public.league_admins enable row level security;
revoke all on public.league_systems, public.leagues, public.league_admins from anon, authenticated;
grant select on public.league_systems, public.leagues to authenticated;
drop policy if exists read_league_systems on public.league_systems;
create policy read_league_systems on public.league_systems for select to authenticated using (true);
drop policy if exists read_leagues on public.leagues;
create policy read_leagues on public.leagues for select to authenticated using (true);

-- ---------- Saison gehört zu einer Liga ----------
alter table public.seasons add column if not exists league_id uuid references public.leagues(id);

do $$
declare v_sys uuid; v_league uuid;
begin
  -- auch bei einer leeren Datenbank: ohne Liga ließe sich keine Saison anlegen
  if exists (select 1 from public.seasons where league_id is null) or not exists (select 1 from public.leagues) then
    insert into public.league_systems (name, sort) values ('Chancenliga', 1) on conflict (name) do nothing;
    select id into v_sys from public.league_systems where name = 'Chancenliga';
    insert into public.leagues (system_id, name, level) values (v_sys, 'Chancenliga', 1) on conflict do nothing;
    select id into v_league from public.leagues where system_id = v_sys and level = 1;
    update public.seasons set league_id = v_league where league_id is null;
  end if;
end $$;
alter table public.seasons alter column league_id set not null;
-- neue Saisons ohne Angabe landen in der obersten Liga des ersten Systems (bis der Saisonstart für mehrere Ligen kommt)
create or replace function public._default_league()
returns uuid language sql stable security definer set search_path = public as $$
  select l.id from public.leagues l join public.league_systems y on y.id = l.system_id
   order by y.sort, y.created_at, l.level limit 1;
$$;
alter table public.seasons alter column league_id set default public._default_league();

-- Saisonnamen sind je Liga eindeutig (alle Ligen einer Spielzeit heißen gleich, z. B. „Saison 2“)
alter table public.seasons drop constraint if exists seasons_name_key;
create unique index if not exists seasons_league_name on public.seasons (league_id, name);
-- je Liga höchstens eine laufende Saison
create unique index if not exists seasons_one_running on public.seasons (league_id) where status = 'laufend';

-- ---------- Hilfsfunktionen ----------
-- Vorsaison derselben Liga: die zuletzt gestartete beendete Saison vor dieser
create or replace function public._prev_season(p_season uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select p.id from public.seasons s join public.seasons p on p.league_id = s.league_id
   where s.id = p_season and p.status = 'beendet' and p.id <> s.id
     and coalesce(p.start_at, p.created_at) < coalesce(s.start_at, s.created_at)
   order by coalesce(p.start_at, p.created_at) desc limit 1;
$$;

create or replace function public._season_level(p_season uuid)
returns int language sql stable security definer set search_path = public as $$
  select l.level from public.seasons s join public.leagues l on l.id = s.league_id where s.id = p_season;
$$;

-- ---------- Meister: nur die oberste Liga jedes Systems zählt als Meistertitel ----------
create or replace function public.champions()
returns table (season_id uuid, season_name text, started_at timestamptz, club_id uuid, points int, goal_diff int, participants int)
language sql stable security definer set search_path = public as $$
  select s.id, s.name, coalesce(s.start_at, s.created_at), t.club_id, t.points, t.goal_diff,
         (select count(*)::int from public.season_clubs sc where sc.season_id = s.id)
    from public.seasons s
    join public.leagues l on l.id = s.league_id and l.level = 1
    cross join lateral public.league_table(s.id) t
   where s.status = 'beendet' and t.rank = 1 and t.played > 0
   order by coalesce(s.start_at, s.created_at) desc, t.club_id;
$$;

-- Erste aller Ligen (für die Historie: Titel unterer Ligen ohne Stern)
create or replace function public.league_winners()
returns table (season_id uuid, season_name text, started_at timestamptz, league_id uuid, league_name text, level int,
               system_id uuid, club_id uuid, points int)
language sql stable security definer set search_path = public as $$
  select s.id, s.name, coalesce(s.start_at, s.created_at), l.id, l.name, l.level, l.system_id, t.club_id, t.points
    from public.seasons s
    join public.leagues l on l.id = s.league_id
    cross join lateral public.league_table(s.id) t
   where s.status = 'beendet' and t.rank = 1 and t.played > 0
   order by coalesce(s.start_at, s.created_at) desc, l.level, t.club_id;
$$;

-- Ewige Tabelle je Ligasystem, nur oberste Liga. Ohne Angabe: das erste System.
drop function if exists public.eternal_table();
create or replace function public.eternal_table(p_system uuid default null)
returns table (rank int, club_id uuid, seasons int, played int, won int, drawn int, lost int,
               goals_for int, goals_against int, goal_diff int, points int, titles int)
language sql stable security definer set search_path = public as $$
  with sys as (
    select coalesce(p_system, (select id from public.league_systems order by sort, created_at limit 1)) as id
  ),
  all_rows as (
    select t.*, (t.rank = 1 and t.played > 0) as champ
      from public.seasons s
      join public.leagues l on l.id = s.league_id and l.level = 1 and l.system_id = (select id from sys)
      cross join lateral public.league_table(s.id) t
     where s.status = 'beendet'
  ),
  agg as (
    select club_id, count(*)::int as seasons, sum(played)::int as played, sum(won)::int as won,
           sum(drawn)::int as drawn, sum(lost)::int as lost, sum(goals_for)::int as gf,
           sum(goals_against)::int as ga, sum(points)::int as pts, (count(*) filter (where champ))::int as titles
      from all_rows group by club_id
  )
  select (rank() over (order by pts desc, gf - ga desc, won desc, titles desc))::int,
         club_id, seasons, played, won, drawn, lost, gf, ga, gf - ga, pts, titles
    from agg order by 1;
$$;

-- Saisonende einer Liga: Anmeldephase erst, wenn keine Liga mehr läuft
create or replace function public.admin_finish_season(p_season uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_status text;
begin
  perform public._require_admin();
  select status into v_status from public.seasons where id = p_season for update;
  if v_status is distinct from 'laufend' then raise exception 'Die Saison läuft nicht'; end if;
  if exists (select 1 from public.matchdays where season_id = p_season and evaluated_at is null) then
    raise exception 'Es sind noch nicht alle Spieltage ausgewertet';
  end if;
  update public.seasons set status = 'beendet' where id = p_season;
  if not exists (select 1 from public.seasons where status = 'laufend') then
    update public.clubs set registered = false where registered;
  end if;
  perform public._log('saison_beendet', 'Saison abgeschlossen, Restchancen verfallen, Anmeldephase beginnt',
    jsonb_build_object('season_id', p_season, 'status', 'laufend'),
    jsonb_build_object('season_id', p_season, 'status', 'beendet'));
end $$;

-- Schlagzeilen zum Saisonstart: „Meister“ ist der Meister der Vorsaison derselben Liga
create or replace function public._start_report(p_matchday uuid, p_match uuid, p_win uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_season uuid; v_no int; v_prev uuid; m public.matches%rowtype;
        v_club uuid; v_kind text; v_champs uuid[];
begin
  select season_id, number into v_season, v_no from public.matchdays where id = p_matchday;
  if v_no > 5 then return '{}'; end if;
  v_prev := public._prev_season(v_season);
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

-- Meisterbericht: Vorsaison derselben Liga; Titelzählung nur in der obersten Liga,
-- in unteren Ligen heißt es „gewinnt die <Liga>“ und gezählt werden die Erfolge in dieser Liga.
create or replace function public._generate_season_report(p_season uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_start timestamptz; v_champs uuid[]; v_c uuid; v_vars jsonb; v_h text; v_b text; v_seed int;
  t record; v_second record; v_titles int; v_prev uuid; v_defended boolean; best record; i int;
  v_names text[] := '{}'; v_parts text[] := '{}'; v_level int; v_league uuid; v_lname text;
begin
  select coalesce(s.start_at, s.created_at), l.level, l.id, l.name into v_start, v_level, v_league, v_lname
    from public.seasons s join public.leagues l on l.id = s.league_id where s.id = p_season;
  select coalesce(array_agg(club_id order by club_id), '{}') into v_champs
    from public.league_table(p_season) where rank = 1 and played > 0;
  if cardinality(v_champs) = 0 then return; end if;
  v_seed := abs(hashtext(p_season::text));
  v_prev := public._prev_season(p_season);

  if cardinality(v_champs) = 1 then
    v_c := v_champs[1];
    select * into t from public.league_table(p_season) x where x.club_id = v_c;
    select * into v_second from public.league_table(p_season) x where x.club_id <> v_c order by x.rank, x.points desc limit 1;
    select count(*) into v_titles from public.league_winners() w
     where w.league_id = v_league and w.club_id = v_c and w.started_at <= v_start;
    v_defended := v_prev is not null and exists (select 1 from public.league_table(v_prev) x where x.club_id = v_c and x.rank = 1 and x.played > 0);
    v_vars := public._club_vars('C', v_c) || jsonb_build_object('T', public._ordinal(v_titles), 'LG', v_lname);

    if v_level > 1 then
      v_h := (array['{^Cn} {C:gewinnt|gewinnen} die {LG}', 'Ganz oben in der {LG}: {C}', '{C} holt den Titel in der {LG}'])[1 + v_seed % 3];
    elsif v_titles = 1 then
      v_h := (array['{^Cn} {C:ist|sind} erstmals Meister!', 'Premiere: {C} holt den ersten Titel', 'Der erste Stern für {Ca}'])[1 + v_seed % 3];
    elsif v_defended then
      v_h := (array['Titel verteidigt: {C} bleibt Meister', '{^Cn} {C:verteidigt|verteidigen} die Meisterschaft', 'Wieder ganz oben: {C} ist erneut Meister'])[1 + v_seed % 3];
    else
      v_h := (array['{^Cn} {C:ist|sind} zum {T} Mal Meister!', '{T} Titel für {Ca}', '{C} holt die Meisterschaft zum {T} Mal'])[1 + v_seed % 3];
    end if;
    -- „{T} Titel für …“ braucht den Nominativ: „Zweiter Titel“
    v_h := replace(v_h, '{T} Titel für', initcap(regexp_replace(public._ordinal(v_titles), 'en$', 'er')) || ' Titel für');

    if t.lost = 0 then
      v_parts := array_append(v_parts, format('Ungeschlagen durch die Saison: %s %s und %s Unentschieden aus %s Spielen.',
        t.won, case when t.won = 1 then 'Sieg' else 'Siege' end, t.drawn, t.played));
    else
      v_parts := array_append(v_parts, format('Mit %s %s aus %s Spielen holt {C} den Titel.', t.won, case when t.won = 1 then 'Sieg' else 'Siegen' end, t.played));
    end if;

    select case when m.home_club_id = v_c then m.home_goals else m.away_goals end as own,
           case when m.home_club_id = v_c then m.away_goals else m.home_goals end as other,
           case when m.home_club_id = v_c then m.away_club_id else m.home_club_id end as opp
      into best
      from public.matches m join public.matchdays d on d.id = m.matchday_id
     where d.season_id = p_season and d.evaluated_at is not null and v_c in (m.home_club_id, m.away_club_id)
       and (case when m.home_club_id = v_c then m.home_goals - m.away_goals else m.away_goals - m.home_goals end) > 0
     order by abs(m.home_goals - m.away_goals) desc, greatest(m.home_goals, m.away_goals) desc, d.number
     limit 1;
    if best.opp is not null then
      v_vars := v_vars || public._club_vars('B', best.opp);
      v_parts := array_append(v_parts, format((array['Höhepunkt war das %s gegen {B}.', 'In Erinnerung bleibt vor allem das %s gegen {B}.'])[1 + (v_seed / 3) % 2],
                                   best.own || ':' || best.other));
    end if;

    if v_second.club_id is not null then
      if t.points > v_second.points then
        v_parts := array_append(v_parts, format('Am Ende stehen %s %s Vorsprung vor {Zd}.', t.points - v_second.points,
                                     case when t.points - v_second.points = 1 then 'Punkt' else 'Punkte' end));
      else
        v_parts := array_append(v_parts, 'Bei Punktgleichheit mit {Zd} entscheidet erst die weitere Tabellenwertung.');
      end if;
      v_vars := v_vars || public._club_vars('Z', v_second.club_id);
    end if;
    v_b := array_to_string(v_parts, ' ');
  else
    -- Geteilter erster Platz: alle werden genannt, keiner als alleiniger Sieger
    v_vars := jsonb_build_object('LG', v_lname);
    for i in 1 .. cardinality(v_champs) loop
      v_vars := v_vars || public._club_vars('K' || chr(64 + i), v_champs[i]);
      v_names := array_append(v_names, ('{K' || chr(64 + i) || '}'));
      select count(*) into v_titles from public.league_winners() w
       where w.league_id = v_league and w.club_id = v_champs[i] and w.started_at <= v_start;
      v_parts := array_append(v_parts, format('Für {K%s} ist es der %s Titel.', chr(64 + i), regexp_replace(public._ordinal(v_titles), 'en$', 'e')));
    end loop;
    select * into t from public.league_table(p_season) x where x.club_id = v_champs[1];
    v_h := case when v_level > 1 then 'Geteilter Titel in der {LG}: ' else 'Geteilte Meisterschaft: ' end
           || array_to_string(v_names[1:cardinality(v_names) - 1], ', ') || ' und ' || v_names[cardinality(v_names)];
    v_b := format('%s beenden die Saison mit je %s Punkten und auch in allen weiteren Wertungen gleichauf. Den Titel teilen sie sich. ',
                  array_to_string(v_names[1:cardinality(v_names) - 1], ', ') || ' und ' || v_names[cardinality(v_names)], t.points)
           || array_to_string(v_parts, ' ');
  end if;

  insert into public.season_reports (season_id, headline, body)
  values (p_season, public._fill(v_h, v_vars), public._fill(v_b, v_vars))
  on conflict (season_id) do nothing;
end $$;

-- ---------- Rechte ----------
revoke all on function public._prev_season(uuid), public._season_level(uuid), public._default_league() from public, anon, authenticated;
revoke all on function public.champions(), public.league_winners(), public.eternal_table(uuid) from public, anon;
grant execute on function public.champions(), public.league_winners(), public.eternal_table(uuid) to authenticated;
