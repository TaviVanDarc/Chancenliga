-- =====================================================================
-- Chancenliga 2.0, Teil 4: Supercup
-- Beschlüsse 17.–21.12.2026:
--  * Je Ligasystem zum Saisonstart: Meister gegen Pokalsieger der Vorsaison. Ist der Meister auch Pokalsieger,
--    übernimmt der Pokalfinalist; gab es keinen Pokal, spielt der Vizemeister.
--  * Taktik-Modus: je 7 Angriffe (Flügel F, Mitte M, langer Ball L) und 7 Abwehraktionen (Manndeckung D,
--    Abwehrriegel R, Abseitsfalle A). Angriff i trifft auf Abwehr i des Gegners. D stoppt F und M, R stoppt M und L,
--    A stoppt L und F. Kommt der Angriff durch, ist es ein Tor.
--  * Elfmeter-Joker: freiwillig 1 Chance aus dem Ligabudget, dafür ein sicheres Tor als 8. Angriff.
--  * Versäumt: Hat nur einer abgegeben, gewinnt er 2:0.
--  * Gleichstand: Elfmeterschießen, Schätzfrage, Abgabezeit, Aktivität, Los (keine Rest-Chancen).
--  * Belohnung: nur der Titel.
-- Außerdem (21.12.2026): „Aktivität“ zählt verpasste Abgaben in Liga, Pokal, Champions League und Supercup.
-- Mehrfach ausführbar.
-- =====================================================================

create table if not exists public.supercups (
  id             uuid primary key default gen_random_uuid(),
  period_id      uuid not null references public.periods(id),
  system_id      uuid not null references public.league_systems(id),
  home_club_id   uuid not null references public.clubs(id),     -- Meister
  away_club_id   uuid not null references public.clubs(id),     -- Pokalsieger bzw. Nachrücker
  away_source    text not null check (away_source in ('pokalsieger', 'pokalfinalist', 'vizemeister')),
  deadline       timestamptz not null,
  evaluated_at   timestamptz,
  home_goals     int,
  away_goals     int,
  home_missed    boolean not null default false,
  away_missed    boolean not null default false,
  home_joker     boolean not null default false,
  away_joker     boolean not null default false,
  play_log       jsonb,
  pen_home       int,
  pen_away       int,
  pen_log        jsonb,
  guess_target   numeric(4, 2),
  decided_by     text check (decided_by in ('regulaer', 'versaeumt', 'elfmeter', 'schaetzfrage', 'abgabezeit', 'aktivitaet', 'los')),
  winner_club_id uuid references public.clubs(id),
  unique (period_id, system_id)
);
create table if not exists public.supercup_submissions (
  supercup_id uuid not null references public.supercups(id),
  club_id     uuid not null references public.clubs(id),
  attacks     text not null check (attacks ~ '^[FML]{7}$'),
  defenses    text not null check (defenses ~ '^[DRA]{7}$'),
  joker       boolean not null default false,
  shots       text check (shots ~ '^[LMR]{10}$'),
  dives       text check (dives ~ '^[LMR]{10}$'),
  guess       numeric(4, 2) check (guess between 1 and 50),
  source      text not null default 'manager',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  primary key (supercup_id, club_id)
);
alter table public.supercups enable row level security;
alter table public.supercup_submissions enable row level security;
revoke all on public.supercups, public.supercup_submissions from anon, authenticated;

-- ---------- Aktivität: verpasste Abgaben in Liga, Pokal, Champions League und Supercup ----------
create or replace function public._missed_in_period(p_period uuid, p_club uuid)
returns int language sql stable security definer set search_path = public as $$
  select (select count(*) from public.matches m join public.matchdays d on d.id = m.matchday_id
            join public.seasons s on s.id = d.season_id
           where s.period_id = p_period and ((m.home_club_id = p_club and m.home_missed) or (m.away_club_id = p_club and m.away_missed)))::int
       + (select count(*) from public.cup_matches m join public.cup_rounds r on r.id = m.round_id join public.cups c on c.id = r.cup_id
           where c.period_id = p_period and ((m.home_club_id = p_club and m.home_missed) or (m.away_club_id = p_club and m.away_missed)))::int
       + (select count(*) from public.cl_matches m join public.cl_rounds r on r.id = m.round_id join public.champions_leagues c on c.id = r.cl_id
           where c.period_id = p_period and ((m.home_club_id = p_club and m.home_missed) or (m.away_club_id = p_club and m.away_missed)))::int
       + (select count(*) from public.supercups s
           where s.period_id = p_period and s.evaluated_at is not null
             and ((s.home_club_id = p_club and s.home_missed) or (s.away_club_id = p_club and s.away_missed)))::int;
$$;

-- ---------- Teilnehmer und Anlage ----------
create or replace function public._supercup_create(p_period uuid, p_system uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_prev uuid := public._prev_period(p_period); v_season uuid; v_tab uuid[]; v_cup record; v_fin uuid;
        v_home uuid; v_away uuid; v_src text; v_dl timestamptz; v_id uuid;
begin
  if exists (select 1 from public.supercups where period_id = p_period and system_id = p_system) then return null; end if;
  if v_prev is null then return null; end if;
  v_season := public._cl_top_season(v_prev, p_system);
  if v_season is null then return null; end if;
  select array_agg(t.club_id order by t.rank, t.points desc, t.goal_diff desc, t.short_name) into v_tab from public.league_table(v_season) t;
  if coalesce(cardinality(v_tab), 0) < 2 then return null; end if;
  v_home := v_tab[1];
  select c.winner_club_id, c.id into v_cup from public.cups c
   where c.period_id = v_prev and c.system_id = p_system and c.status = 'beendet' and c.winner_club_id is not null;
  if v_cup.winner_club_id is not null and v_cup.winner_club_id <> v_home then
    v_away := v_cup.winner_club_id; v_src := 'pokalsieger';
  elsif v_cup.winner_club_id is not null then
    select case when m.home_club_id = v_home then m.away_club_id else m.home_club_id end into v_fin
      from public.cup_matches m join public.cup_rounds r on r.id = m.round_id
     where r.cup_id = v_cup.id and v_home in (m.home_club_id, m.away_club_id) order by r.number desc limit 1;
    v_away := v_fin; v_src := 'pokalfinalist';
  end if;
  if v_away is null then v_away := v_tab[2]; v_src := 'vizemeister'; end if;
  v_dl := coalesce((select supercup_at from public.periods where id = p_period),
                   (select min(d.deadline) from public.matchdays d join public.seasons s on s.id = d.season_id where s.period_id = p_period) - interval '1 day');
  if v_dl is null then return null; end if;
  -- mindestens 12 Stunden zum Abgeben, sonst am nächsten Tag um 20 Uhr
  if v_dl < now() + interval '12 hours' then
    v_dl := ((date_trunc('day', now() at time zone 'Europe/Berlin') + interval '1 day 20 hours') at time zone 'Europe/Berlin');
  end if;
  insert into public.supercups (period_id, system_id, home_club_id, away_club_id, away_source, deadline)
  values (p_period, p_system, v_home, v_away, v_src, v_dl) returning id into v_id;
  perform public._log('supercup_angelegt', format('Supercup: %s gegen %s', (select name from public.clubs where id = v_home),
    (select name from public.clubs where id = v_away)), null, jsonb_build_object('supercup_id', v_id));
  return v_id;
end $$;

-- ---------- Abgabe ----------
create or replace function public.supercup_submit(p_supercup uuid, p_club uuid, p_attacks text, p_defenses text,
                                                  p_joker boolean default false, p_shots text default null, p_dives text default null,
                                                  p_guess numeric default null)
returns void language plpgsql security definer set search_path = public as $$
declare s record; v_club uuid; v_season uuid;
begin
  v_club := public._resolve_club(p_club);
  select * into s from public.supercups where id = p_supercup;
  if s.id is null then raise exception 'Supercup nicht gefunden'; end if;
  if v_club not in (s.home_club_id, s.away_club_id) then raise exception 'Dein Verein spielt nicht im Supercup'; end if;
  if s.evaluated_at is not null or now() >= s.deadline then raise exception 'Der Abgabeschluss ist vorbei'; end if;
  if upper(coalesce(p_attacks, '')) !~ '^[FML]{7}$' then raise exception 'Bitte alle 7 Angriffe festlegen'; end if;
  if upper(coalesce(p_defenses, '')) !~ '^[DRA]{7}$' then raise exception 'Bitte alle 7 Abwehraktionen festlegen'; end if;
  if p_shots is not null and upper(p_shots) !~ '^[LMR]{10}$' then raise exception 'Bitte alle 10 Elfmeter festlegen (links, Mitte, rechts)'; end if;
  if p_dives is not null and upper(p_dives) !~ '^[LMR]{10}$' then raise exception 'Bitte alle 10 Torwartsprünge festlegen (links, Mitte, rechts)'; end if;
  if p_guess is not null and (p_guess < 1 or p_guess > 50 or p_guess <> round(p_guess, 2)) then
    raise exception 'Die Schätzzahl liegt zwischen 1,00 und 50,00 (höchstens zwei Nachkommastellen)';
  end if;
  if coalesce(p_joker, false) then
    v_season := public._club_season_in(s.period_id, v_club);
    if v_season is null or public._budget_available(v_season, v_club) < 1 then
      raise exception 'Für den Elfmeter-Joker brauchst du 1 freie Chance im Ligabudget';
    end if;
  end if;
  insert into public.supercup_submissions (supercup_id, club_id, attacks, defenses, joker, shots, dives, guess)
  values (p_supercup, v_club, upper(p_attacks), upper(p_defenses), coalesce(p_joker, false), upper(p_shots), upper(p_dives), p_guess)
  on conflict (supercup_id, club_id) do update set attacks = excluded.attacks, defenses = excluded.defenses, joker = excluded.joker,
     shots = excluded.shots, dives = excluded.dives, guess = excluded.guess, updated_at = now(), source = 'manager';
end $$;

-- KI: alles zufällig, nie mit Joker
create or replace function public._supercup_ai(p_supercup uuid, p_club uuid)
returns void language plpgsql security definer set search_path = public as $$
declare a text := ''; d text := ''; sh text := ''; dv text := ''; i int;
begin
  for i in 1 .. 7 loop
    a := a || substr('FML', 1 + floor(random() * 3)::int, 1);
    d := d || substr('DRA', 1 + floor(random() * 3)::int, 1);
  end loop;
  for i in 1 .. 10 loop
    sh := sh || substr('LMR', 1 + floor(random() * 3)::int, 1);
    dv := dv || substr('LMR', 1 + floor(random() * 3)::int, 1);
  end loop;
  insert into public.supercup_submissions (supercup_id, club_id, attacks, defenses, joker, shots, dives, guess, source)
  values (p_supercup, p_club, a, d, false, sh, dv, round((1 + random() * 49)::numeric, 2), 'ki')
  on conflict do nothing;
end $$;

-- Stoppt die Abwehr d den Angriff a?
create or replace function public._supercup_stops(p_def text, p_att text)
returns boolean language sql immutable as $$
  select case p_def when 'D' then p_att in ('F', 'M') when 'R' then p_att in ('M', 'L') when 'A' then p_att in ('L', 'F') else false end;
$$;

-- ---------- Auswertung ----------
create or replace function public._supercup_evaluate(p_supercup uuid)
returns void language plpgsql security definer set search_path = public as $$
declare s record; sh record; sa record; c record; gh int := 0; ga int := 0; i int; v_log jsonb := '[]'; jh boolean := false; ja boolean := false;
        v_season uuid; v_win uuid; v_by text; p record; v_target numeric(4, 2); dh numeric; da numeric; mh int; ma int;
begin
  select * into s from public.supercups where id = p_supercup for update;
  if s.id is null then raise exception 'Supercup nicht gefunden'; end if;
  if s.evaluated_at is not null then raise exception 'Der Supercup ist schon ausgewertet'; end if;
  if now() < s.deadline then raise exception 'Der Abgabeschluss ist noch nicht erreicht'; end if;
  for c in select x.club_id from (values (s.home_club_id), (s.away_club_id)) x(club_id)
             join public.clubs cl on cl.id = x.club_id and cl.is_ai loop
    perform public._supercup_ai(p_supercup, c.club_id);
  end loop;
  select * into sh from public.supercup_submissions where supercup_id = p_supercup and club_id = s.home_club_id;
  select * into sa from public.supercup_submissions where supercup_id = p_supercup and club_id = s.away_club_id;

  if sh.club_id is not null and sa.club_id is not null then
    for i in 1 .. 7 loop
      v_log := v_log || jsonb_build_object('n', i, 'seite', 'heim', 'angriff', substr(sh.attacks, i, 1), 'abwehr', substr(sa.defenses, i, 1),
                                           'tor', not public._supercup_stops(substr(sa.defenses, i, 1), substr(sh.attacks, i, 1)));
      if not public._supercup_stops(substr(sa.defenses, i, 1), substr(sh.attacks, i, 1)) then gh := gh + 1; end if;
      v_log := v_log || jsonb_build_object('n', i, 'seite', 'gast', 'angriff', substr(sa.attacks, i, 1), 'abwehr', substr(sh.defenses, i, 1),
                                           'tor', not public._supercup_stops(substr(sh.defenses, i, 1), substr(sa.attacks, i, 1)));
      if not public._supercup_stops(substr(sh.defenses, i, 1), substr(sa.attacks, i, 1)) then ga := ga + 1; end if;
    end loop;
    -- Elfmeter-Joker: 1 Chance aus dem Ligabudget, falls noch frei; sonst verfällt er
    for c in select x.club_id, x.seite from (values (s.home_club_id, 'heim'), (s.away_club_id, 'gast')) x(club_id, seite) loop
      if (c.seite = 'heim' and sh.joker) or (c.seite = 'gast' and sa.joker) then
        v_season := public._club_season_in(s.period_id, c.club_id);
        if v_season is not null and public._budget_available(v_season, c.club_id) >= 1 then
          insert into public.budget_ledger (season_id, club_id, kind, amount, reason)
          values (v_season, c.club_id, 'verbrauch', -1, 'Elfmeter-Joker im Supercup');
          if c.seite = 'heim' then gh := gh + 1; jh := true; else ga := ga + 1; ja := true; end if;
          v_log := v_log || jsonb_build_object('n', 8, 'seite', c.seite, 'joker', true, 'tor', true);
        else
          v_log := v_log || jsonb_build_object('n', 8, 'seite', c.seite, 'joker', true, 'tor', false, 'verfallen', true);
        end if;
      end if;
    end loop;
  elsif sh.club_id is not null then gh := 2; v_by := 'versaeumt'; v_win := s.home_club_id;
  elsif sa.club_id is not null then ga := 2; v_by := 'versaeumt'; v_win := s.away_club_id;
  end if;

  update public.supercups set home_goals = gh, away_goals = ga, home_missed = sh.club_id is null, away_missed = sa.club_id is null,
         home_joker = jh, away_joker = ja, play_log = v_log where id = p_supercup;

  if v_win is null then
    if gh <> ga then
      v_win := case when gh > ga then s.home_club_id else s.away_club_id end; v_by := 'regulaer';
    else
      select * into p from public._cup_penalties(sh.shots, sh.dives, sa.shots, sa.dives);
      update public.supercups set pen_home = p.ph, pen_away = p.pa, pen_log = p.log where id = p_supercup;
      if p.ph <> p.pa then
        v_win := case when p.ph > p.pa then s.home_club_id else s.away_club_id end; v_by := 'elfmeter';
      else
        v_target := round((1 + random() * 49)::numeric, 2);
        update public.supercups set guess_target = v_target where id = p_supercup;
        dh := abs(sh.guess - v_target); da := abs(sa.guess - v_target);
        mh := public._missed_in_period(s.period_id, s.home_club_id); ma := public._missed_in_period(s.period_id, s.away_club_id);
        if dh is distinct from da and (dh is not null or da is not null) then
          v_win := case when da is null or (dh is not null and dh < da) then s.home_club_id else s.away_club_id end; v_by := 'schaetzfrage';
        elsif sh.updated_at is distinct from sa.updated_at and sh.club_id is not null and sa.club_id is not null then
          v_win := case when sh.updated_at < sa.updated_at then s.home_club_id else s.away_club_id end; v_by := 'abgabezeit';
        elsif mh <> ma then
          v_win := case when mh < ma then s.home_club_id else s.away_club_id end; v_by := 'aktivitaet';
        else
          v_win := case when random() < 0.5 then s.home_club_id else s.away_club_id end; v_by := 'los';
        end if;
      end if;
    end if;
  end if;
  update public.supercups set winner_club_id = v_win, decided_by = v_by, evaluated_at = now() where id = p_supercup;
  perform public._log('supercup_ausgewertet', format('Supercup %s:%s', gh, ga), null, jsonb_build_object('supercup_id', p_supercup, 'winner', v_win));
end $$;

-- ---------- Verwaltung ----------
create or replace function public.admin_supercup_evaluate(p_supercup uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public._require_admin();
  perform public._supercup_evaluate(p_supercup);
end $$;

create or replace function public.admin_move_supercup(p_supercup uuid, p_deadline timestamptz)
returns void language plpgsql security definer set search_path = public as $$
declare s record;
begin
  perform public._require_admin();
  select * into s from public.supercups where id = p_supercup;
  if s.id is null then raise exception 'Supercup nicht gefunden'; end if;
  if s.evaluated_at is not null then raise exception 'Der Supercup ist schon ausgewertet'; end if;
  update public.supercups set deadline = p_deadline where id = p_supercup;
  perform public._log('supercup_verschoben', 'Supercup verschoben', jsonb_build_object('deadline', s.deadline), jsonb_build_object('deadline', p_deadline));
end $$;

create or replace function public._cron_supercup(p_force boolean default false)
returns int language plpgsql security definer set search_path = public as $$
declare d record; v_n int := 0;
begin
  if not p_force and extract(hour from now() at time zone 'Europe/Berlin') <> 20 then return 0; end if;
  for d in select id from public.supercups where evaluated_at is null and deadline <= now() order by deadline loop
    begin
      perform public._supercup_evaluate(d.id);
      v_n := v_n + 1;
    exception when others then
      raise warning 'Automatische Supercup-Auswertung von % fehlgeschlagen: %', d.id, sqlerrm;
    end;
  end loop;
  return v_n;
end $$;

do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'chancenliga_supercup';
    perform cron.schedule('chancenliga_supercup', '8 18,19 * * *', 'select public._cron_supercup()');
  end if;
end $$;

-- ---------- Für die Seite ----------
create or replace function public.supercup_overview(p_period uuid default null)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'system', y.name, 'home', s.home_club_id, 'away', s.away_club_id,
           'away_source', s.away_source, 'deadline', s.deadline, 'evaluated', s.evaluated_at is not null,
           'home_goals', s.home_goals, 'away_goals', s.away_goals, 'home_missed', s.home_missed, 'away_missed', s.away_missed,
           'home_joker', s.home_joker, 'away_joker', s.away_joker,
           'play_log', case when s.evaluated_at is not null then s.play_log end,
           'pen_home', s.pen_home, 'pen_away', s.pen_away, 'guess_target', s.guess_target,
           'decided_by', s.decided_by, 'winner', s.winner_club_id) order by y.sort), '[]')
    from public.supercups s join public.league_systems y on y.id = s.system_id
   where auth.uid() is not null
     and s.period_id = coalesce(p_period, (select x.period_id from public.supercups x order by x.deadline desc limit 1));
$$;

create or replace function public.my_supercup(p_club uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_club uuid := public._resolve_club(p_club); s record; m record;
begin
  select * into s from public.supercups where evaluated_at is null and v_club in (home_club_id, away_club_id) order by deadline limit 1;
  if s.id is null then return null; end if;
  select * into m from public.supercup_submissions where supercup_id = s.id and club_id = v_club;
  return jsonb_build_object('supercup_id', s.id, 'club_id', v_club, 'deadline', s.deadline, 'home', s.home_club_id = v_club,
    'opponent', case when s.home_club_id = v_club then s.away_club_id else s.home_club_id end,
    'joker_possible', public._club_season_in(s.period_id, v_club) is not null
                      and public._budget_available(public._club_season_in(s.period_id, v_club), v_club) >= 1,
    'mine', case when m.club_id is null then null else jsonb_build_object('attacks', m.attacks, 'defenses', m.defenses, 'joker', m.joker,
             'shots', m.shots, 'dives', m.dives, 'guess', m.guess) end);
end $$;

-- Titel je Verein (für Vereinsseite und Historie)
create or replace function public.supercup_titles(p_club uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('period', p.name, 'system', y.name) order by s.deadline), '[]')
    from public.supercups s join public.periods p on p.id = s.period_id join public.league_systems y on y.id = s.system_id
   where s.winner_club_id = p_club;
$$;

-- ---------- Spielzeit starten: zusätzlich der Supercup je Ligasystem ----------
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
  perform public._cup_create(v_period, y.id) from public.league_systems y
   where exists (select 1 from public.seasons x join public.leagues l on l.id = x.league_id where x.period_id = v_period and l.system_id = y.id);
  perform public._supercup_create(v_period, y.id) from public.league_systems y
   where exists (select 1 from public.seasons x join public.leagues l on l.id = x.league_id where x.period_id = v_period and l.system_id = y.id);
  perform public._cl_schedule(public._cl_create(v_period));
  perform public._cl_payout(v_prev, v_period);
  perform public._log('spielzeit_gestartet', format('Spielzeit „%s“ gestartet', (select name from public.periods where id = v_period)),
    null, jsonb_build_object('period_id', v_period, 'ligen', v_n));
  return v_n;
end $$;

-- ---------- Rechte ----------
revoke all on function public._supercup_create(uuid, uuid), public._supercup_ai(uuid, uuid), public._supercup_stops(text, text),
  public._supercup_evaluate(uuid), public._cron_supercup(boolean), public._missed_in_period(uuid, uuid) from public, anon, authenticated;
revoke all on function public.supercup_submit(uuid, uuid, text, text, boolean, text, text, numeric), public.admin_supercup_evaluate(uuid),
  public.admin_move_supercup(uuid, timestamptz), public.supercup_overview(uuid), public.my_supercup(uuid), public.supercup_titles(uuid)
  from public, anon;
grant execute on function public.supercup_submit(uuid, uuid, text, text, boolean, text, text, numeric), public.admin_supercup_evaluate(uuid),
  public.admin_move_supercup(uuid, timestamptz), public.supercup_overview(uuid), public.my_supercup(uuid), public.supercup_titles(uuid)
  to authenticated;
