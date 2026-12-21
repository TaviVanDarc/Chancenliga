-- =====================================================================
-- Chancenliga 1.5, Teil 3: Spielzeiten, Auf- und Abstieg, Saisonvorbereitung für alle Ligen
-- Eine Spielzeit (z. B. „Saison 2“) fasst die Saisons aller Ligen zusammen. Alle Ligen starten
-- gemeinsam; ihr letzter Spieltag liegt am selben Tag, danach folgen Pokalfinale und CL-Finale.
-- Ablauf für den Haupt-Admin: admin_prepare_period → (Vereine verschieben) → admin_plan_period
-- → (Liga-Admins passen ihren Spielplan an) → admin_start_period. Mehrfach ausführbar.
-- =====================================================================

-- ---------- Spielzeiten ----------
create table if not exists public.periods (
  id              uuid primary key default gen_random_uuid(),
  name            text not null unique check (char_length(btrim(name)) between 1 and 60),
  status          text not null default 'planung' check (status in ('planung', 'laufend', 'beendet')),
  supercup_at     timestamptz,
  final_at        timestamptz,
  pokal_final_at  timestamptz,
  cl_final_at     timestamptz,
  created_at      timestamptz not null default now()
);
alter table public.periods enable row level security;
revoke all on public.periods from anon, authenticated;
grant select on public.periods to authenticated;
drop policy if exists read_periods on public.periods;
create policy read_periods on public.periods for select to authenticated using (true);

alter table public.seasons add column if not exists period_id uuid references public.periods(id);
-- Auf- und Abstieg am Ende dieser Saison (direkt, nach Tabellenplatz, ohne Relegation)
alter table public.seasons add column if not exists promote int not null default 0 check (promote between 0 and 6);
alter table public.seasons add column if not exists relegate int not null default 0 check (relegate between 0 and 6);

-- Bestand: jede Saison bekommt eine Spielzeit gleichen Namens
do $$
declare r record; v uuid;
begin
  for r in select name, min(created_at) as c,
                  case when bool_or(status = 'laufend') then 'laufend' when bool_or(status = 'planung') then 'planung' else 'beendet' end as st
             from public.seasons where period_id is null group by name order by min(created_at) loop
    insert into public.periods (name, status, created_at) values (r.name, 'beendet', r.c)
    on conflict (name) do nothing returning id into v;
    if v is null then select id into v from public.periods where name = r.name; end if;
    update public.seasons set period_id = v where name = r.name and period_id is null;
  end loop;
  -- höchstens eine offene Spielzeit: die jüngste offene bekommt ihren Status, ältere gelten als beendet
  update public.periods p set status = x.st from (
    select s.period_id, case when bool_or(s.status = 'laufend') then 'laufend' when bool_or(s.status = 'planung') then 'planung' else 'beendet' end as st
      from public.seasons s group by s.period_id) x
   where p.id = x.period_id and x.st <> 'beendet'
     and p.id = (select s.period_id from public.seasons s where s.status in ('laufend', 'planung')
                  order by (s.status = 'laufend') desc, s.created_at desc limit 1)
     and not exists (select 1 from public.periods o where o.status in ('planung', 'laufend') and o.id <> p.id);
end $$;
create unique index if not exists seasons_period_league on public.seasons (period_id, league_id) where period_id is not null;

-- Löschschutz: Historische Daten bleiben geschützt; Saisons, Spieltage und Spiele einer Saison in Planung
-- dürfen weg (Spielplan zurücksetzen, Spielzeit neu vorbereiten).
create or replace function public.forbid_delete()
returns trigger language plpgsql as $$
begin
  -- verschachtelt, weil plpgsql „and“ nicht abkürzt: old.status gibt es nur bei seasons
  if tg_table_name = 'seasons' then
    if old.status = 'planung' then return old; end if;
  elsif tg_table_name = 'matchdays' then
    if (select status from public.seasons where id = old.season_id) = 'planung' then return old; end if;
  elsif tg_table_name = 'matches' then
    if (select s.status from public.matchdays d join public.seasons s on s.id = d.season_id
         where d.id = old.matchday_id) = 'planung' then return old; end if;
  end if;
  raise exception 'Historische Daten dürfen nicht gelöscht werden (%)', tg_table_name;
end $$;

-- ---------- Hilfsfunktionen ----------
create or replace function public._open_period()
returns uuid language sql stable security definer set search_path = public as $$
  select id from public.periods where status in ('planung', 'laufend') order by created_at desc limit 1;
$$;

-- Vorige (beendete) Spielzeit vor einer Spielzeit
create or replace function public._prev_period(p_period uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select o.id from public.periods p join public.periods o on o.status = 'beendet' and o.created_at < p.created_at
   where p.id = p_period order by o.created_at desc limit 1;
$$;

-- Saison eines Vereins in einer Spielzeit
create or replace function public._club_season_in(p_period uuid, p_club uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select s.id from public.seasons s join public.season_clubs sc on sc.season_id = s.id and sc.club_id = p_club
   where s.period_id = p_period limit 1;
$$;

-- Saison in Planung für neue Anmeldungen: unterste Liga des ersten Systems in der Spielzeit in Planung
create or replace function public._planning_season()
returns uuid language sql stable security definer set search_path = public as $$
  select s.id from public.seasons s
    join public.leagues l on l.id = s.league_id join public.league_systems y on y.id = l.system_id
   where s.status = 'planung' and not exists (select 1 from public.matchdays d where d.season_id = s.id)
   order by s.created_at desc, y.sort, l.level desc limit 1;
$$;

-- An- und Abmelden: Abmelden nimmt den Verein aus jeder Saison in Planung
create or replace function public._apply_registration(p_club uuid, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
declare v_s uuid := public._planning_season();
begin
  update public.clubs set registered = p_on where id = p_club;
  if p_on then
    if v_s is not null and not exists (select 1 from public.season_clubs sc join public.seasons s on s.id = sc.season_id
                                         where sc.club_id = p_club and s.status = 'planung') then
      insert into public.season_clubs (season_id, club_id) values (v_s, p_club) on conflict do nothing;
    end if;
  else
    delete from public.season_clubs sc using public.seasons s
     where s.id = sc.season_id and s.status = 'planung' and sc.club_id = p_club
       and not exists (select 1 from public.matchdays d where d.season_id = s.id);
  end if;
end $$;

-- ---------- Auf- und Abstieg festlegen (Liga-Admin, vor dem Saisonstart) ----------
create or replace function public.league_set_movement(p_season uuid, p_promote int, p_relegate int)
returns void language plpgsql security definer set search_path = public as $$
declare s record; v_n int;
begin
  perform public._require_league_admin(public._league_of_season(p_season));
  select x.*, l.level, l.system_id into s from public.seasons x join public.leagues l on l.id = x.league_id where x.id = p_season;
  if s.id is null then raise exception 'Saison nicht gefunden'; end if;
  if s.status <> 'planung' then raise exception 'Auf- und Abstieg legst du vor dem Saisonstart fest'; end if;
  if coalesce(p_promote, 0) < 0 or coalesce(p_relegate, 0) < 0 then raise exception 'Bitte keine negativen Zahlen'; end if;
  if s.level = 1 and coalesce(p_promote, 0) > 0 then raise exception 'Aus der obersten Liga steigt niemand auf'; end if;
  select count(*) into v_n from public.season_clubs where season_id = p_season;
  if coalesce(p_promote, 0) + coalesce(p_relegate, 0) > greatest(v_n - 2, 0) then
    raise exception 'Zu viele Auf- und Absteiger für % Vereine', v_n;
  end if;
  update public.seasons set promote = coalesce(p_promote, 0), relegate = coalesce(p_relegate, 0) where id = p_season;
  perform public._log('auf_abstieg', format('Auf- und Abstieg festgelegt: %s hoch, %s runter', coalesce(p_promote, 0), coalesce(p_relegate, 0)),
    jsonb_build_object('season_id', p_season, 'promote', s.promote, 'relegate', s.relegate),
    jsonb_build_object('season_id', p_season, 'promote', coalesce(p_promote, 0), 'relegate', coalesce(p_relegate, 0)));
end $$;

-- ---------- Spielzeit vorbereiten: Vereine auf die Ligen verteilen ----------
-- Angemeldete Vereine (ohne KI) kommen in ihre bisherige Liga, Auf- und Absteiger eine Ebene höher bzw. tiefer.
-- Neue Vereine kommen in die unterste Liga ihres Systems (ohne bisheriges System: erstes System).
-- Mehr als 14 Vereine in einer Liga: die Letzten rutschen eine Liga tiefer; gibt es keine, wird gleichmäßig
-- auf eine neue Liga geteilt.
create or replace function public.admin_prepare_period(p_name text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_name text := btrim(coalesce(p_name, '')); v_period uuid; v_prev uuid; v_sys record; v_lvl int; v_max int; v_n int;
  v_keep int; v_league uuid; v_new uuid; v_season uuid; g record; v_sum jsonb := '[]';
begin
  perform public._require_admin();
  if v_name = '' then raise exception 'Bitte einen Namen für die Spielzeit angeben'; end if;
  if exists (select 1 from public.seasons where status = 'laufend') then raise exception 'Es läuft noch eine Saison'; end if;
  if exists (select 1 from public.periods where status in ('planung', 'laufend')) then
    raise exception 'Es gibt schon eine Spielzeit in Planung';
  end if;
  if exists (select 1 from public.periods where lower(name) = lower(v_name)) then raise exception 'Diesen Namen gibt es schon'; end if;
  -- alte Saisons in Planung ohne Spielzeit (aus der Zeit vor 1.5) aufräumen
  delete from public.season_clubs sc using public.seasons s where s.id = sc.season_id and s.status = 'planung' and s.period_id is null
     and not exists (select 1 from public.matchdays d where d.season_id = s.id);
  delete from public.seasons s where s.status = 'planung' and s.period_id is null
     and not exists (select 1 from public.matchdays d where d.season_id = s.id);

  insert into public.periods (name) values (v_name) returning id into v_period;
  v_prev := (select id from public.periods where status = 'beendet' order by created_at desc limit 1);

  create temp table if not exists _place (club_id uuid primary key, system_id uuid, level int, ord numeric) on commit drop;
  truncate _place;
  insert into _place (club_id, system_id, level, ord)
  select c.id,
         coalesce(ps.system_id, (select id from public.league_systems order by sort, created_at limit 1)),
         case when ps.season_id is null then 99
              else ps.level - (case when ps.rank <= ps.promote then 1 else 0 end)
                            + (case when ps.rank > ps.n - ps.relegate then 1 else 0 end) end,
         case when ps.season_id is null then 1000000 + extract(epoch from c.created_at) / 1e9
              else ps.level * 1000 + ps.rank end
    from public.clubs c
    left join lateral (
      select s.id as season_id, l.system_id, l.level, s.promote, s.relegate, t.rank,
             (select count(*) from public.season_clubs x where x.season_id = s.id)::int as n
        from public.season_clubs sc join public.seasons s on s.id = sc.season_id
        join public.leagues l on l.id = s.league_id
        left join lateral (select tt.rank from public.league_table(s.id) tt where tt.club_id = c.id) t on true
       where sc.club_id = c.id and s.status = 'beendet'
       order by (s.period_id = v_prev) desc, coalesce(s.start_at, s.created_at) desc limit 1) ps on true
   where c.registered and not c.is_ai;

  -- Ebenen auf vorhandene Ligen begrenzen (neue Vereine: unterste Liga)
  update _place p set level = least(greatest(p.level, 1), (select max(level) from public.leagues l where l.system_id = p.system_id));

  for v_sys in select id, name from public.league_systems order by sort, created_at loop
    v_lvl := 1;
    loop
      select max(level) into v_max from public.leagues where system_id = v_sys.id;
      exit when v_lvl > v_max;
      select count(*) into v_n from _place where system_id = v_sys.id and level = v_lvl;
      if v_n > 14 then
        if v_lvl = v_max then
          -- keine tiefere Liga: gleichmäßig auf eine neue Liga teilen
          v_keep := ceil(v_n / 2.0);
          insert into public.leagues (system_id, name, level)
          values (v_sys.id, format('%s. %s', v_lvl + 1, v_sys.name), v_lvl + 1) returning id into v_new;
          perform public._log('liga_angelegt', format('Neue Liga „%s. %s“ (mehr als 14 Vereine)', v_lvl + 1, v_sys.name), null,
            jsonb_build_object('league_id', v_new, 'system_id', v_sys.id, 'level', v_lvl + 1));
        else
          v_keep := 14;
        end if;
        update _place p set level = v_lvl + 1, ord = 0
         where p.club_id in (select club_id from _place where system_id = v_sys.id and level = v_lvl order by ord desc limit v_n - v_keep);
      end if;
      v_lvl := v_lvl + 1;
    end loop;
  end loop;

  for g in select l.id as league_id, l.name, count(p.club_id)::int as n, array_agg(p.club_id order by p.ord) as clubs
             from public.leagues l join _place p on p.system_id = l.system_id and p.level = l.level
            group by l.id, l.name loop
    insert into public.seasons (name, league_id, period_id) values (v_name, g.league_id, v_period) returning id into v_season;
    insert into public.season_clubs (season_id, club_id) select v_season, unnest(g.clubs);
    v_sum := v_sum || jsonb_build_object('league', g.name, 'season_id', v_season, 'clubs', g.n,
                                         'hinweis', case when g.n < 4 then 'zu wenige Vereine (mindestens 4)' end);
  end loop;
  perform public._log('spielzeit_vorbereitet', format('Spielzeit „%s“ vorbereitet', v_name), null,
    jsonb_build_object('period_id', v_period, 'ligen', v_sum));
  return jsonb_build_object('period_id', v_period, 'ligen', v_sum);
end $$;

-- ---------- Verein in eine andere Liga verschieben (vor dem Spielplan) ----------
-- Haupt-Admin: jede Liga. Liga-Admin: wenn er Admin der bisherigen oder der neuen Liga ist, innerhalb eines Systems.
create or replace function public.admin_move_club(p_club uuid, p_league uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_period uuid := public._open_period(); v_from uuid; v_from_league uuid; v_to uuid; v_name text;
begin
  select s.id, s.league_id into v_from, v_from_league from public.seasons s join public.season_clubs sc on sc.season_id = s.id
   where sc.club_id = p_club and s.period_id = v_period and s.status = 'planung';
  if v_from is null then raise exception 'Der Verein ist in keiner Saison in Planung'; end if;
  if not public.is_admin() then
    if not (public.is_league_admin(v_from_league) or public.is_league_admin(p_league)) then
      raise exception 'Nur für Administratoren dieser Liga';
    end if;
    if (select system_id from public.leagues where id = v_from_league) is distinct from (select system_id from public.leagues where id = p_league) then
      raise exception 'Zwischen Ligasystemen verschiebt nur der Haupt-Admin';
    end if;
  end if;
  if v_from_league = p_league then return; end if;
  select s.id into v_to from public.seasons s where s.period_id = v_period and s.league_id = p_league;
  if v_to is null then
    if not exists (select 1 from public.leagues where id = p_league) then raise exception 'Liga nicht gefunden'; end if;
    insert into public.seasons (name, league_id, period_id) values ((select name from public.periods where id = v_period), p_league, v_period)
    returning id into v_to;
  end if;
  if (select status from public.seasons where id = v_to) <> 'planung' then raise exception 'Die Zielsaison läuft schon'; end if;
  if exists (select 1 from public.matchdays where season_id in (v_from, v_to)) then
    raise exception 'Erst den Spielplan der betroffenen Ligen zurücksetzen';
  end if;
  -- Verein und Saison eines Teilnehmers sind unveränderlich: austragen und neu eintragen
  delete from public.season_clubs where season_id = v_from and club_id = p_club;
  insert into public.season_clubs (season_id, club_id) values (v_to, p_club);
  select name into v_name from public.clubs where id = p_club;
  perform public._log('verein_verschoben', format('%s verschoben', v_name),
    jsonb_build_object('club_id', p_club, 'league_id', v_from_league), jsonb_build_object('club_id', p_club, 'league_id', p_league));
end $$;

-- Spielplan einer Saison in Planung zurücksetzen (Haupt-Admin oder Liga-Admin)
create or replace function public.admin_reset_schedule(p_season uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public._require_league_admin(public._league_of_season(p_season));
  if (select status from public.seasons where id = p_season) <> 'planung' then
    raise exception 'Der Spielplan kann nur vor Saisonstart zurückgesetzt werden';
  end if;
  delete from public.matches where matchday_id in (select id from public.matchdays where season_id = p_season);
  delete from public.matchdays where season_id = p_season;
  perform public._log('spielplan_zurueckgesetzt', 'Spielplan zurückgesetzt', null, jsonb_build_object('season_id', p_season));
end $$;

-- Letzter Spieltag aller Ligen am selben Tag (der späteste), Finaltermine der Pokale danach
create or replace function public._align_period(p_period uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_final timestamptz; v_first timestamptz;
begin
  select max(d.deadline), min(d.deadline) into v_final, v_first
    from public.matchdays d join public.seasons s on s.id = d.season_id where s.period_id = p_period;
  if v_final is null then return; end if;
  update public.matchdays d set deadline = v_final
    from public.seasons s where s.id = d.season_id and s.period_id = p_period
     and d.number = (select max(x.number) from public.matchdays x where x.season_id = d.season_id);
  update public.periods set final_at = v_final,
         supercup_at = v_first - interval '1 day',
         pokal_final_at = v_final + interval '2 days',
         cl_final_at = v_final + interval '4 days'
   where id = p_period;
end $$;

-- ---------- Ein Klick: Spielplan für alle Ligen der Spielzeit ----------
-- Ungerade Vereinszahl: ein freier KI-Verein kommt dazu. Doppelte Runde nur bis 8 Vereine (sonst einfache).
create or replace function public.admin_plan_period(p_start date, p_weekdays int[], p_time time default '20:00', p_double boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_period uuid := public._open_period(); s record; v_ai uuid; v_n int; v_sum jsonb := '[]'; v_md int;
begin
  perform public._require_admin();
  if v_period is null or (select status from public.periods where id = v_period) <> 'planung' then
    raise exception 'Keine Spielzeit in Planung';
  end if;
  for s in select x.id, l.name from public.seasons x join public.leagues l on l.id = x.league_id
            where x.period_id = v_period order by l.system_id, l.level loop
    perform public.admin_reset_schedule(s.id);
    select count(*) into v_n from public.season_clubs where season_id = s.id;
    if v_n % 2 = 1 then
      select c.id into v_ai from public.clubs c
       where c.is_ai and not exists (select 1 from public.season_clubs sc join public.seasons z on z.id = sc.season_id
                                      where sc.club_id = c.id and z.period_id = v_period)
       order by c.created_at limit 1;
      if v_ai is null then
        raise exception 'Die % hat eine ungerade Zahl an Vereinen. Bitte zuerst einen weiteren KI-Verein anlegen', s.name;
      end if;
      insert into public.season_clubs (season_id, club_id) values (s.id, v_ai);
      v_n := v_n + 1;
    end if;
    v_md := public.admin_generate_schedule(s.id, p_start, p_weekdays, p_time, coalesce(p_double, false) and v_n <= 8);
    v_sum := v_sum || jsonb_build_object('league', s.name, 'clubs', v_n, 'spieltage', v_md);
  end loop;
  perform public._align_period(v_period);
  return jsonb_build_object('ligen', v_sum, 'periode', (select to_jsonb(p) from public.periods p where p.id = v_period));
end $$;

-- ---------- Saisonstart einer Liga: Prämien aus der Saison, die der Verein tatsächlich gespielt hat ----------
create or replace function public.admin_start_season(p_season uuid, p_previous_season uuid default null, p_bonus int[] default null)
returns void language plpgsql security definer set search_path = public as $$
declare v_status text; v_n int; v_bonus int[]; r record; i int; v_double boolean; v_prev_period uuid; v_paid jsonb := '[]';
        v_period uuid;
begin
  perform public._require_admin();
  select status, double_round, period_id into v_status, v_double, v_period from public.seasons where id = p_season for update;
  if v_status is null then raise exception 'Saison nicht gefunden'; end if;
  if v_status <> 'planung' then raise exception 'Die Saison wurde bereits gestartet'; end if;
  select count(*) into v_n from public.season_clubs where season_id = p_season;
  if v_n not between 4 and 16 then raise exception 'Eine Saison braucht 4 bis 16 Vereine (aktuell %)', v_n; end if;
  if not exists (select 1 from public.matchdays where season_id = p_season) then
    raise exception 'Bitte zuerst den Spielplan erstellen';
  end if;
  if p_previous_season is not null and (select status from public.seasons where id = p_previous_season) is distinct from 'beendet' then
    raise exception 'Die Vorsaison ist noch nicht beendet';
  end if;
  -- Zeitung früherer Spielzeiten leeren (Ergebnisse und Tabellen bleiben); andere Ligen derselben Spielzeit bleiben
  delete from public.match_reports mr using public.seasons s
   where s.id = mr.season_id and s.id <> p_season and s.period_id is distinct from v_period and s.status <> 'laufend';

  -- Prämien dieser Saison (Standard: schon festgelegte Werte, sonst die der letzten Saison dieser Liga, sonst 3,1,0,0,0)
  v_bonus := coalesce(p_bonus, (select bonus_scheme from public.seasons where id = p_season and cardinality(bonus_scheme) = 5),
    (select x.bonus_scheme from public.seasons x where x.id <> p_season and cardinality(x.bonus_scheme) = 5
       and x.league_id = (select league_id from public.seasons where id = p_season) order by x.created_at desc limit 1),
    '{3,1,0,0,0}');
  if cardinality(v_bonus) <> 5 or exists (select 1 from unnest(v_bonus) b where b is null or b not between 0 and 10) then
    raise exception 'Bitte für Platz 1 bis 5 je 0 bis 10 Prämienchancen angeben';
  end if;
  for i in 2 .. 5 loop
    if v_bonus[i] > v_bonus[i - 1] then
      raise exception 'Platz % darf keine höhere Prämie bekommen als Platz %', i, i - 1;
    end if;
  end loop;

  -- Prämien der Vorsaison: je Verein aus der Saison, die er in der vorigen Spielzeit gespielt hat
  v_prev_period := (select period_id from public.seasons where id = p_previous_season);
  update public.season_clubs set bonus_chances = 0 where season_id = p_season;
  for r in select sc.club_id, ps.id as prev_season, ps.name as prev_name, ps.bonus_scheme, t.rank
             from public.season_clubs sc
             left join public.seasons ps on ps.id = public._club_season_in(v_prev_period, sc.club_id) and ps.status = 'beendet'
             left join lateral (select tt.rank from public.league_table(ps.id) tt where tt.club_id = sc.club_id) t on true
            where sc.season_id = p_season loop
    insert into public.budget_ledger (season_id, club_id, kind, amount, reason, created_by)
    values (p_season, r.club_id, 'start', (v_n - 1) * (case when v_double then 10 else 5 end),
            format('Startbudget: %s Gegner × %s Chancen', v_n - 1, case when v_double then 10 else 5 end), auth.uid());
    if r.prev_season is not null and cardinality(r.bonus_scheme) = 5 and r.rank between 1 and 5 and r.bonus_scheme[r.rank] > 0 then
      update public.season_clubs set bonus_chances = r.bonus_scheme[r.rank] where season_id = p_season and club_id = r.club_id;
      insert into public.budget_ledger (season_id, club_id, kind, amount, reason, created_by)
      values (p_season, r.club_id, 'bonus', r.bonus_scheme[r.rank], format('Prämie für Platz %s in %s', r.rank, r.prev_name), auth.uid());
      v_paid := v_paid || jsonb_build_object('club_id', r.club_id, 'platz', r.rank, 'chancen', r.bonus_scheme[r.rank]);
    end if;
    if r.prev_season is not null then perform public._iv_payout_club(r.prev_season, p_season, r.club_id); end if;
  end loop;

  update public.seasons set status = 'laufend', start_at = now(), bonus_scheme = v_bonus where id = p_season;
  if v_period is not null then update public.periods set status = 'laufend' where id = v_period; end if;
  perform public._iv_seed(p_season);
  perform public._log('saison_gestartet', 'Saison freigegeben',
    jsonb_build_object('season_id', p_season, 'status', 'planung'),
    jsonb_build_object('season_id', p_season, 'status', 'laufend', 'vereine', v_n,
                       'praemien_dieser_saison', v_bonus, 'ausgezahlt_aus', v_prev_period, 'ausgezahlte_praemien', v_paid));
end $$;

-- Interview-Prämie für einen Verein aus seiner Vorsaison
create or replace function public._iv_payout_club(p_prev uuid, p_season uuid, p_club uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_b int[]; v_name text; v_n int; v_a int; v_pct numeric; v_amt int; v_stufe int;
begin
  select interview_bonus, name into v_b, v_name from public.seasons where id = p_prev;
  if v_b is null or cardinality(v_b) <> 4 then return; end if;
  select count(*), count(*) filter (where answered_at is not null) into v_n, v_a
    from public.interviews where season_id = p_prev and club_id = p_club;
  if v_n = 0 then return; end if;
  v_pct := v_a * 100.0 / v_n;
  v_stufe := case when v_pct >= 100 then 100 when v_pct >= 75 then 75 when v_pct >= 50 then 50 when v_pct >= 25 then 25 else 0 end;
  v_amt := case v_stufe when 100 then v_b[1] when 75 then v_b[2] when 50 then v_b[3] when 25 then v_b[4] else 0 end;
  if v_amt > 0 then
    insert into public.budget_ledger (season_id, club_id, kind, amount, reason, created_by)
    values (p_season, p_club, 'bonus', v_amt,
            format('Interview-Prämie %s: %s von %s Interviews beantwortet (Stufe %s %%)', v_name, v_a, v_n, v_stufe), auth.uid());
  end if;
end $$;

-- Alte Variante (eine Vorsaison für alle Vereine) bleibt für Aufrufer erhalten und nutzt die neue je Verein
create or replace function public._iv_payout(p_prev uuid, p_season uuid)
returns void language plpgsql security definer set search_path = public as $$
declare c uuid;
begin
  for c in select club_id from public.season_clubs where season_id = p_season loop
    perform public._iv_payout_club(p_prev, p_season, c);
  end loop;
end $$;

-- ---------- Alle Ligen der Spielzeit gemeinsam starten ----------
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
  perform public._log('spielzeit_gestartet', format('Spielzeit „%s“ gestartet', (select name from public.periods where id = v_period)),
    null, jsonb_build_object('period_id', v_period, 'ligen', v_n));
  return v_n;
end $$;

-- Saisonende einer Liga; ist es die letzte laufende Liga, endet die Spielzeit und die Anmeldephase beginnt
create or replace function public.admin_finish_season(p_season uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_status text; v_period uuid;
begin
  perform public._require_admin();
  select status, period_id into v_status, v_period from public.seasons where id = p_season for update;
  if v_status is distinct from 'laufend' then raise exception 'Die Saison läuft nicht'; end if;
  if exists (select 1 from public.matchdays where season_id = p_season and evaluated_at is null) then
    raise exception 'Es sind noch nicht alle Spieltage ausgewertet';
  end if;
  update public.seasons set status = 'beendet' where id = p_season;
  if not exists (select 1 from public.seasons where status = 'laufend') then
    update public.clubs set registered = false where registered;
  end if;
  if v_period is not null and not exists (select 1 from public.seasons where period_id = v_period and status <> 'beendet') then
    update public.periods set status = 'beendet' where id = v_period;
  end if;
  perform public._log('saison_beendet', 'Saison abgeschlossen, Restchancen verfallen, Anmeldephase beginnt',
    jsonb_build_object('season_id', p_season, 'status', 'laufend'),
    jsonb_build_object('season_id', p_season, 'status', 'beendet'));
end $$;

-- Neue Saisons ohne Spielzeit (alter Weg über admin_create_season) bekommen die offene Spielzeit oder eine eigene
create or replace function public._trg_season_period()
returns trigger language plpgsql security definer set search_path = public as $$
declare v uuid;
begin
  if new.period_id is null then
    select id into v from public.periods where status = 'planung' order by created_at desc limit 1;
    if v is null or exists (select 1 from public.seasons where period_id = v and league_id = new.league_id) then
      insert into public.periods (name, status) values (new.name || case when exists (select 1 from public.periods where name = new.name)
                                                          then ' (' || left(new.id::text, 4) || ')' else '' end, 'planung')
      returning id into v;
    end if;
    new.period_id := v;
  end if;
  return new;
end $$;
drop trigger if exists season_period on public.seasons;
create trigger season_period before insert on public.seasons for each row execute function public._trg_season_period();

-- ---------- Rechte ----------
revoke all on function public._open_period(), public._prev_period(uuid), public._club_season_in(uuid, uuid),
  public._align_period(uuid), public._iv_payout_club(uuid, uuid, uuid), public._trg_season_period()
  from public, anon, authenticated;
revoke all on function public.league_set_movement(uuid, int, int), public.admin_prepare_period(text),
  public.admin_move_club(uuid, uuid), public.admin_reset_schedule(uuid), public.admin_plan_period(date, int[], time, boolean),
  public.admin_start_period(int[]) from public, anon;
grant execute on function public.league_set_movement(uuid, int, int), public.admin_prepare_period(text),
  public.admin_move_club(uuid, uuid), public.admin_reset_schedule(uuid), public.admin_plan_period(date, int[], time, boolean),
  public.admin_start_period(int[]) to authenticated;
