-- =====================================================================
-- Chancenliga 2.0, Teil 2: Champions League – Qualifikation und Lostöpfe
-- Beschlüsse 17.–21.12.2026:
--  * 8 Plätze. Je Ligasystem 2 Plätze, ab 10 Vereinen in der obersten Liga 3.
--  * Reihenfolge: Meister, Pokalsieger, (Vizemeister). Ist der Pokalsieger schon drin, geht der Pokalplatz an den
--    Pokalfinalisten; ist auch der drin (oder gab es keinen Pokal), an den Nächsten der Tabelle.
--  * Qualifiziert sich ein Spieler mit zwei Vereinen, wählt er einen; für den anderen rückt der Nächste der Tabelle nach.
--  * Lostopf je Ligasystem (höchstens 2 Systeme), mit internationalen KI-Gästen auf 4 aufgefüllt.
--  * CL-Budget 16 Chancen, keine Bonus-Chancen.
-- Grundlage ist die vorige, beendete Spielzeit. Mehrfach ausführbar.
-- =====================================================================

create table if not exists public.champions_leagues (
  id             uuid primary key default gen_random_uuid(),
  period_id      uuid not null unique references public.periods(id),
  status         text not null default 'qualifikation' check (status in ('qualifikation', 'laufend', 'beendet')),
  budget         int not null default 16,
  winner_club_id uuid references public.clubs(id),
  created_at     timestamptz not null default now()
);
create table if not exists public.cl_clubs (
  cl_id      uuid not null references public.champions_leagues(id),
  club_id    uuid not null references public.clubs(id),
  system_id  uuid references public.league_systems(id),     -- null bei internationalen Gästen
  pot        int not null check (pot in (1, 2)),
  source     text not null check (source in ('meister', 'pokalsieger', 'pokalfinalist', 'vizemeister', 'tabelle', 'nachruecker', 'gast')),
  rank       int,                                           -- Tabellenplatz der Vorsaison (Gäste: null)
  budget     int not null,
  withdrawn  boolean not null default false,                -- abgegeben bei zwei qualifizierten Vereinen
  out_round  int,
  primary key (cl_id, club_id)
);
create table if not exists public.cl_choices (
  cl_id       uuid not null references public.champions_leagues(id),
  user_id     uuid not null references public.profiles(user_id),
  status      text not null default 'offen' check (status in ('offen', 'entschieden')),
  kept_club   uuid references public.clubs(id),
  decided_by  uuid references public.profiles(user_id),
  created_at  timestamptz not null default now(),
  decided_at  timestamptz,
  primary key (cl_id, user_id)
);

alter table public.champions_leagues enable row level security;
alter table public.cl_clubs enable row level security;
alter table public.cl_choices enable row level security;
revoke all on public.champions_leagues, public.cl_clubs, public.cl_choices from anon, authenticated;
grant select on public.champions_leagues, public.cl_clubs to authenticated;
drop policy if exists read_cl on public.champions_leagues;
create policy read_cl on public.champions_leagues for select to authenticated using (true);
drop policy if exists read_cl_clubs on public.cl_clubs;
create policy read_cl_clubs on public.cl_clubs for select to authenticated using (true);

-- Oberste Liga eines Systems in einer (beendeten) Spielzeit
create or replace function public._cl_top_season(p_period uuid, p_system uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select s.id from public.seasons s join public.leagues l on l.id = s.league_id
   where s.period_id = p_period and l.system_id = p_system and l.level = 1 and s.status = 'beendet'
   order by s.created_at limit 1;
$$;

-- Qualifizierte eines Systems in Reihenfolge der Plätze. p_exclude: Vereine, die nicht (mehr) in Frage kommen.
create or replace function public._cl_qualify_system(p_prev uuid, p_system uuid, p_exclude uuid[] default '{}')
returns table (club_id uuid, source text, rank int)
language plpgsql stable security definer set search_path = public as $$
declare v_season uuid := public._cl_top_season(p_prev, p_system); v_n int; v_slots int;
        v_tab uuid[]; v_rank int[]; v_list uuid[] := '{}'; v_src text[] := '{}';
        v_cup record; v_win uuid; v_fin uuid; v_next uuid; i int;
begin
  if v_season is null then return; end if;
  select count(*) into v_n from public.season_clubs sc where sc.season_id = v_season;
  v_slots := case when v_n >= 10 then 3 else 2 end;
  select array_agg(t.club_id order by t.rank, t.points desc, t.goal_diff desc, t.short_name),
         array_agg(t.rank order by t.rank, t.points desc, t.goal_diff desc, t.short_name)
    into v_tab, v_rank from public.league_table(v_season) t;
  -- 1. Meister
  if v_tab[1] is not null and not (v_tab[1] = any(coalesce(p_exclude, '{}'))) then
    v_list := v_list || v_tab[1]; v_src := v_src || 'meister'::text;
  end if;
  -- 2. Pokalplatz
  select c.winner_club_id, c.id into v_cup from public.cups c
   where c.period_id = p_prev and c.system_id = p_system and c.status = 'beendet' and c.winner_club_id is not null;
  if v_cup.winner_club_id is not null then
    v_win := v_cup.winner_club_id;
    select case when m.home_club_id = v_win then m.away_club_id else m.home_club_id end into v_fin
      from public.cup_matches m join public.cup_rounds r on r.id = m.round_id
     where r.cup_id = v_cup.id and v_win in (m.home_club_id, m.away_club_id)
     order by r.number desc limit 1;
    if not (v_win = any(v_list)) and not (v_win = any(coalesce(p_exclude, '{}'))) then
      v_list := v_list || v_win; v_src := v_src || 'pokalsieger'::text;
    elsif v_fin is not null and not (v_fin = any(v_list)) and not (v_fin = any(coalesce(p_exclude, '{}'))) then
      v_list := v_list || v_fin; v_src := v_src || 'pokalfinalist'::text;
    end if;
  end if;
  -- Rest nach Tabelle (Vizemeister bzw. Nachrücker)
  while cardinality(v_list) < v_slots loop
    v_next := null;
    for i in 1 .. coalesce(cardinality(v_tab), 0) loop
      if not (v_tab[i] = any(v_list)) and not (v_tab[i] = any(coalesce(p_exclude, '{}'))) then v_next := v_tab[i]; exit; end if;
    end loop;
    exit when v_next is null;
    v_list := v_list || v_next;
    v_src := v_src || (case when v_next = v_tab[2] then 'vizemeister' else 'tabelle' end);
  end loop;
  for i in 1 .. coalesce(cardinality(v_list), 0) loop
    club_id := v_list[i]; source := v_src[i];
    rank := (select x.r from unnest(v_tab, v_rank) as x(c, r) where x.c = v_list[i]);
    return next;
  end loop;
end $$;

-- Lostöpfe mit internationalen Gästen auf je 4 auffüllen
create or replace function public._cl_fill_guests(p_cl uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_budget int := (select budget from public.champions_leagues where id = p_cl); p int; v_need int; v uuid[]; g uuid;
begin
  for p in 1 .. 2 loop
    select 4 - count(*) into v_need from public.cl_clubs where cl_id = p_cl and pot = p and not withdrawn;
    if v_need > 0 then
      v := public._ki_pool_draw(v_need, (select coalesce(array_agg(club_id), '{}') from public.cl_clubs where cl_id = p_cl));
      foreach g in array v loop
        insert into public.cl_clubs (cl_id, club_id, system_id, pot, source, rank, budget) values (p_cl, g, null, p, 'gast', null, v_budget);
      end loop;
    end if;
  end loop;
end $$;

-- Spieler mit zwei qualifizierten Vereinen bekommen eine Wahl
create or replace function public._cl_detect_choices(p_cl uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into public.cl_choices (cl_id, user_id)
  select p_cl, c.manager_id from public.cl_clubs x join public.clubs c on c.id = x.club_id
   where x.cl_id = p_cl and not x.withdrawn and c.manager_id is not null
   group by c.manager_id having count(*) > 1
  on conflict (cl_id, user_id) do update set status = 'offen', kept_club = null, decided_by = null, decided_at = null
   where public.cl_choices.status = 'entschieden';
end $$;

-- Champions League einer Spielzeit anlegen (Qualifikation aus der vorigen Spielzeit). Ohne Vorsaison keine CL.
create or replace function public._cl_create(p_period uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_cl uuid; v_prev uuid := public._prev_period(p_period); v_sys uuid[]; i int; q record; v_budget int := 16;
begin
  select id into v_cl from public.champions_leagues where period_id = p_period;
  if v_cl is not null then return v_cl; end if;
  if v_prev is null then return null; end if;
  select array_agg(y.id order by y.sort, y.created_at) into v_sys from public.league_systems y
   where public._cl_top_season(v_prev, y.id) is not null;
  if v_sys is null then return null; end if;
  if cardinality(v_sys) > 2 then raise exception 'Die Champions League ist für höchstens zwei Ligasysteme ausgelegt'; end if;
  insert into public.champions_leagues (period_id, budget) values (p_period, v_budget) returning id into v_cl;
  for i in 1 .. cardinality(v_sys) loop
    for q in select * from public._cl_qualify_system(v_prev, v_sys[i]) loop
      insert into public.cl_clubs (cl_id, club_id, system_id, pot, source, rank, budget)
      values (v_cl, q.club_id, v_sys[i], i, q.source, q.rank, v_budget);
    end loop;
  end loop;
  perform public._cl_detect_choices(v_cl);
  perform public._cl_fill_guests(v_cl);
  perform public._log('cl_angelegt', 'Champions League angelegt', null,
    jsonb_build_object('cl_id', v_cl, 'period_id', p_period,
      'vereine', (select jsonb_agg(jsonb_build_object('club', c.short_name, 'topf', x.pot, 'quelle', x.source) order by x.pot, x.source)
                    from public.cl_clubs x join public.clubs c on c.id = x.club_id where x.cl_id = v_cl)));
  return v_cl;
end $$;

-- Wahl treffen: p_keep spielt, die anderen Vereine des Spielers geben ihren Platz ab; der Nächste der Tabelle rückt nach.
create or replace function public._cl_decide(p_cl uuid, p_user uuid, p_keep uuid, p_by uuid)
returns void language plpgsql security definer set search_path = public as $$
declare r record; q record; v_prev uuid; v_excl uuid[];
begin
  if (select status from public.champions_leagues where id = p_cl) <> 'qualifikation' then
    raise exception 'Die Champions League hat schon begonnen';
  end if;
  if not exists (select 1 from public.cl_choices where cl_id = p_cl and user_id = p_user and status = 'offen') then
    raise exception 'Keine offene Wahl';
  end if;
  if not exists (select 1 from public.cl_clubs x join public.clubs c on c.id = x.club_id
                  where x.cl_id = p_cl and x.club_id = p_keep and not x.withdrawn and c.manager_id = p_user) then
    raise exception 'Dieser Verein ist nicht für dich qualifiziert';
  end if;
  v_prev := public._prev_period((select period_id from public.champions_leagues where id = p_cl));
  for r in select x.* from public.cl_clubs x join public.clubs c on c.id = x.club_id
            where x.cl_id = p_cl and not x.withdrawn and c.manager_id = p_user and x.club_id <> p_keep loop
    update public.cl_clubs set withdrawn = true where cl_id = p_cl and club_id = r.club_id;
    -- Nachrücker: Nächster der Tabelle desselben Systems, der noch nicht in dieser CL steht (auch nicht abgegeben)
    select coalesce(array_agg(club_id), '{}') into v_excl from public.cl_clubs where cl_id = p_cl;
    q := null;
    select t.club_id, t.rank into q from public.league_table(public._cl_top_season(v_prev, r.system_id)) t
     where not (t.club_id = any(v_excl)) order by t.rank, t.points desc, t.goal_diff desc, t.short_name limit 1;
    if q.club_id is not null then
      insert into public.cl_clubs (cl_id, club_id, system_id, pot, source, rank, budget)
      values (p_cl, q.club_id, r.system_id, r.pot, 'nachruecker', q.rank, r.budget);
    end if;
  end loop;
  update public.cl_choices set status = 'entschieden', kept_club = p_keep, decided_by = p_by, decided_at = now()
   where cl_id = p_cl and user_id = p_user;
  perform public._cl_detect_choices(p_cl);
  perform public._cl_fill_guests(p_cl);
  perform public._log('cl_wahl', format('CL-Wahl: %s spielt', (select name from public.clubs where id = p_keep)), null,
    jsonb_build_object('cl_id', p_cl, 'user_id', p_user, 'kept', p_keep, 'by', p_by));
end $$;

-- Keine Wahl bis zur Auslosung (beschlossen am 21.12.2026): Es spielt der Verein mit dem höheren Tabellenplatz,
-- bei Gleichstand der aus dem ersten Ligasystem (Topf 1). decided_by bleibt leer = automatisch.
create or replace function public._cl_auto_choose(p_cl uuid)
returns int language plpgsql security definer set search_path = public as $$
declare ch record; v_keep uuid; n int := 0;
begin
  for ch in select user_id from public.cl_choices where cl_id = p_cl and status = 'offen' order by created_at loop
    select x.club_id into v_keep from public.cl_clubs x join public.clubs c on c.id = x.club_id
     where x.cl_id = p_cl and not x.withdrawn and c.manager_id = ch.user_id
     order by x.rank nulls last, x.pot limit 1;
    if v_keep is not null then
      perform public._cl_decide(p_cl, ch.user_id, v_keep, null);
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;

-- Aktuelle CL in der Qualifikation
create or replace function public._cl_open()
returns uuid language sql stable security definer set search_path = public as $$
  select id from public.champions_leagues where status = 'qualifikation' order by created_at desc limit 1;
$$;

create or replace function public.cl_choose(p_keep uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Bitte melde dich an'; end if;
  perform public._cl_decide(public._cl_open(), auth.uid(), p_keep, auth.uid());
end $$;

create or replace function public.admin_cl_choose(p_user uuid, p_keep uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public._require_admin();
  perform public._cl_decide(public._cl_open(), p_user, p_keep, auth.uid());
end $$;

-- Für „Mein Verein“: offene Wahl des angemeldeten Spielers
create or replace function public.my_cl_choice()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('cl_id', ch.cl_id, 'clubs',
           (select jsonb_agg(jsonb_build_object('club_id', x.club_id, 'name', c.name, 'source', x.source) order by c.name)
              from public.cl_clubs x join public.clubs c on c.id = x.club_id
             where x.cl_id = ch.cl_id and not x.withdrawn and c.manager_id = ch.user_id))
    from public.cl_choices ch
   where ch.user_id = auth.uid() and ch.status = 'offen' and ch.cl_id = public._cl_open();
$$;

-- Für die Verwaltung: Teilnehmer und offene Wahlen
create or replace function public.admin_cl_overview()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_cl uuid;
begin
  perform public._require_admin();
  select id into v_cl from public.champions_leagues order by created_at desc limit 1;
  if v_cl is null then return null; end if;
  return jsonb_build_object(
    'cl', (select to_jsonb(c) from public.champions_leagues c where c.id = v_cl),
    'clubs', (select jsonb_agg(jsonb_build_object('club_id', x.club_id, 'name', k.name, 'short_name', k.short_name, 'pot', x.pot,
               'source', x.source, 'rank', x.rank, 'withdrawn', x.withdrawn, 'system', y.name) order by x.pot, x.withdrawn, x.source)
                from public.cl_clubs x join public.clubs k on k.id = x.club_id left join public.league_systems y on y.id = x.system_id
               where x.cl_id = v_cl),
    'choices', (select coalesce(jsonb_agg(jsonb_build_object('user_id', ch.user_id, 'name', p.display_name, 'status', ch.status)), '[]')
                  from public.cl_choices ch join public.profiles p on p.user_id = ch.user_id where ch.cl_id = v_cl));
end $$;

-- Spielzeit starten: wie bisher, zusätzlich die Champions League anlegen
create or replace function public.admin_start_period(p_bonus int[] default null)
returns int language plpgsql security definer set search_path = public as $$
declare v_period uuid := public._open_period(); v_prev uuid; s record; v_n int := 0;
begin
  perform public._require_admin();
  if v_period is null or (select status from public.periods where id = v_period) <> 'planung' then
    raise exception 'Keine Spielzeit in Planung';
  end if;
  if exists (select 1 from public.seasons x where x.period_id = v_period
              and not exists (select 1 from public.matchdays d where d.season_id = x.id)) then
    raise exception 'Nicht jede Liga hat einen Spielplan';
  end if;
  perform public._align_period(v_period);
  v_prev := public._prev_period(v_period);
  for s in select x.id from public.seasons x join public.leagues l on l.id = x.league_id
            where x.period_id = v_period order by l.system_id, l.level loop
    perform public.admin_start_season(s.id,
      (select y.id from public.seasons y where y.period_id = v_prev and y.status = 'beendet' order by y.created_at limit 1), p_bonus);
    v_n := v_n + 1;
  end loop;
  -- Pokal je Ligasystem (alle Vereine des Systems, auch KI-Vereine)
  perform public._cup_create(v_period, y.id) from public.league_systems y
   where exists (select 1 from public.seasons x join public.leagues l on l.id = x.league_id where x.period_id = v_period and l.system_id = y.id);
  -- Champions League aus der vorigen Spielzeit
  perform public._cl_create(v_period);
  perform public._log('spielzeit_gestartet', format('Spielzeit „%s“ gestartet', (select name from public.periods where id = v_period)),
    null, jsonb_build_object('period_id', v_period, 'ligen', v_n));
  return v_n;
end $$;

-- ---------- Rechte ----------
revoke all on function public._cl_top_season(uuid, uuid), public._cl_qualify_system(uuid, uuid, uuid[]), public._cl_fill_guests(uuid),
  public._cl_detect_choices(uuid), public._cl_create(uuid), public._cl_decide(uuid, uuid, uuid, uuid), public._cl_open(),
  public._cl_auto_choose(uuid)
  from public, anon, authenticated;
revoke all on function public.cl_choose(uuid), public.admin_cl_choose(uuid, uuid), public.my_cl_choice(), public.admin_cl_overview()
  from public, anon;
grant execute on function public.cl_choose(uuid), public.admin_cl_choose(uuid, uuid), public.my_cl_choice(), public.admin_cl_overview()
  to authenticated;
