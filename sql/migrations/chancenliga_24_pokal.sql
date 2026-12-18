-- =====================================================================
-- Chancenliga 1.5, Teil 5: Pokal
-- Je Ligasystem und Spielzeit ein Pokal mit allen Vereinen des Systems (auch KI). K.-o., jede Runde neu
-- ausgelost; ist die Teilnehmerzahl keine Zweierpotenz, gibt es eine Vorrunde mit Freilosen (Freilos-Vereine
-- starten mit 3 Chancen weniger). Eigenes Budget: 3 Chancen je Runde plus 1; Sieg in den 90 Minuten = 1 Chance zurück.
-- Unentschieden: Elfmeterschießen (10 Schüsse, 10 Sprünge; 5 regulär, dann Sudden Death) → Schätzfrage
-- (1,00–50,00) → mehr Rest-Chancen → frühere Abgabe → weniger verpasste Abgaben → Los.
-- Versäumte Abgabe: 0 Chancen, alle Elfmeter verschossen, Torwart hält keinen, Schätzfrage verloren.
-- Mehrfach ausführbar.
-- =====================================================================

-- ---------- Tabellen ----------
create table if not exists public.cups (
  id             uuid primary key default gen_random_uuid(),
  system_id      uuid not null references public.league_systems(id),
  period_id      uuid not null references public.periods(id),
  name           text not null,
  rounds         int not null,
  status         text not null default 'laufend' check (status in ('laufend', 'beendet')),
  winner_club_id uuid references public.clubs(id),
  created_at     timestamptz not null default now(),
  unique (system_id, period_id)
);
create table if not exists public.cup_rounds (
  id            uuid primary key default gen_random_uuid(),
  cup_id        uuid not null references public.cups(id),
  number        int not null,
  name          text not null,
  deadline      timestamptz not null,
  drawn_at      timestamptz,
  evaluated_at  timestamptz,
  unique (cup_id, number)
);
create table if not exists public.cup_clubs (
  cup_id      uuid not null references public.cups(id),
  club_id     uuid not null references public.clubs(id),
  budget      int not null,
  freilos     boolean not null default false,
  bonus       int not null default 0,
  out_round   int,
  primary key (cup_id, club_id)
);
create table if not exists public.cup_matches (
  id             uuid primary key default gen_random_uuid(),
  round_id       uuid not null references public.cup_rounds(id),
  home_club_id   uuid not null references public.clubs(id),
  away_club_id   uuid not null references public.clubs(id),
  home_goals     int,
  away_goals     int,
  home_missed    boolean not null default false,
  away_missed    boolean not null default false,
  pen_home       int,
  pen_away       int,
  pen_log        jsonb,
  guess_target   numeric(4, 2),
  decided_by     text check (decided_by in ('regulaer', 'elfmeter', 'schaetzfrage', 'restchancen', 'abgabezeit', 'aktivitaet', 'los')),
  winner_club_id uuid references public.clubs(id)
);
create index if not exists cup_matches_round on public.cup_matches (round_id);
create table if not exists public.cup_submissions (
  match_id    uuid not null references public.cup_matches(id),
  club_id     uuid not null references public.clubs(id),
  chances     int not null check (chances >= 0),
  shots       text check (shots ~ '^[LMR]{10}$'),
  dives       text check (dives ~ '^[LMR]{10}$'),
  guess       numeric(4, 2) check (guess between 1 and 50),
  source      text not null default 'manager',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  primary key (match_id, club_id)
);
create table if not exists public.cup_reports (
  match_id    uuid primary key references public.cup_matches(id),
  category    text not null,
  weight      int not null,
  headline    text not null,
  body        text not null,
  created_at  timestamptz not null default now()
);

alter table public.cups enable row level security;
alter table public.cup_rounds enable row level security;
alter table public.cup_clubs enable row level security;
alter table public.cup_matches enable row level security;
alter table public.cup_submissions enable row level security;
alter table public.cup_reports enable row level security;
revoke all on public.cups, public.cup_rounds, public.cup_clubs, public.cup_matches, public.cup_submissions, public.cup_reports
  from anon, authenticated;
grant select on public.cups, public.cup_rounds, public.cup_reports to authenticated;
drop policy if exists read_cups on public.cups;
create policy read_cups on public.cups for select to authenticated using (true);
drop policy if exists read_cup_rounds on public.cup_rounds;
create policy read_cup_rounds on public.cup_rounds for select to authenticated using (true);
drop policy if exists read_cup_reports on public.cup_reports;
create policy read_cup_reports on public.cup_reports for select to authenticated using (true);
-- Spiele, Budgets und Abgaben nur über Funktionen (Abgaben bleiben bis zur Auswertung geheim)

-- ---------- Grundbausteine ----------
create or replace function public._cup_round_name(p_rounds int, p_number int, p_vorrunde boolean)
returns text language sql immutable as $$
  select case when p_vorrunde and p_number = 1 then 'Vorrunde'
              else case p_rounds - p_number when 0 then 'Finale' when 1 then 'Halbfinale' when 2 then 'Viertelfinale'
                                            when 3 then 'Achtelfinale'
                                            else (p_number - case when p_vorrunde then 1 else 0 end) || '. Runde' end end;
$$;

-- Restbudget eines Vereins im Pokal (Start + Boni − alle eingetragenen Chancen)
create or replace function public._cup_budget(p_cup uuid, p_club uuid)
returns int language sql stable security definer set search_path = public as $$
  select cc.budget + cc.bonus - coalesce((select sum(s.chances) from public.cup_submissions s
                                            join public.cup_matches m on m.id = s.match_id
                                            join public.cup_rounds r on r.id = m.round_id
                                           where r.cup_id = p_cup and s.club_id = p_club), 0)::int
    from public.cup_clubs cc where cc.cup_id = p_cup and cc.club_id = p_club;
$$;

-- Elfmeterschießen: Heim beginnt. Tor, wenn der Torwart in eine andere Ecke springt. Fehlende Schüsse
-- sind verschossen, fehlende Sprünge halten nichts. 5 regulär (vorzeitig entschieden), dann Sudden Death bis 10.
create or replace function public._cup_penalties(p_hs text, p_hd text, p_as text, p_ad text, out ph int, out pa int, out log jsonb)
language plpgsql immutable as $$
declare i int; s text; d text; g boolean;
begin
  ph := 0; pa := 0; log := '[]';
  for i in 1 .. 10 loop
    -- Heim schießt gegen den Torwart der Gäste
    s := substr(coalesce(p_hs, ''), i, 1); d := substr(coalesce(p_ad, ''), i, 1);
    g := s <> '' and s is distinct from d;
    if g then ph := ph + 1; end if;
    log := log || jsonb_build_object('n', i, 'seite', 'heim', 'schuss', nullif(s, ''), 'sprung', nullif(d, ''), 'tor', g);
    if i <= 5 and (ph > pa + (5 - i + 1) or pa > ph + (5 - i)) then return; end if;
    -- Gäste schießen gegen den Torwart der Heimelf
    s := substr(coalesce(p_as, ''), i, 1); d := substr(coalesce(p_hd, ''), i, 1);
    g := s <> '' and s is distinct from d;
    if g then pa := pa + 1; end if;
    log := log || jsonb_build_object('n', i, 'seite', 'gast', 'schuss', nullif(s, ''), 'sprung', nullif(d, ''), 'tor', g);
    if i <= 5 and (ph > pa + (5 - i) or pa > ph + (5 - i)) then return; end if;
    if i > 5 and ph <> pa then return; end if;
  end loop;
end $$;

-- Verpasste Abgaben eines Vereins in einer Spielzeit (Liga und Pokal)
create or replace function public._missed_in_period(p_period uuid, p_club uuid)
returns int language sql stable security definer set search_path = public as $$
  select (select count(*) from public.matches m join public.matchdays d on d.id = m.matchday_id
            join public.seasons s on s.id = d.season_id
           where s.period_id = p_period and ((m.home_club_id = p_club and m.home_missed) or (m.away_club_id = p_club and m.away_missed)))::int
       + (select count(*) from public.cup_matches m join public.cup_rounds r on r.id = m.round_id join public.cups c on c.id = r.cup_id
           where c.period_id = p_period and ((m.home_club_id = p_club and m.home_missed) or (m.away_club_id = p_club and m.away_missed)))::int;
$$;

-- ---------- Pokal anlegen (beim Start der Spielzeit) ----------
create or replace function public._cup_create(p_period uuid, p_system uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_cup uuid; v_n int; v_p int := 1; v_rounds int; v_vor boolean; v_md timestamptz[]; v_m int; i int; k int;
        v_final timestamptz; v_dl timestamptz;
begin
  if exists (select 1 from public.cups where period_id = p_period and system_id = p_system) then return null; end if;
  select count(*) into v_n from public.season_clubs sc join public.seasons s on s.id = sc.season_id
    join public.leagues l on l.id = s.league_id where s.period_id = p_period and l.system_id = p_system;
  if v_n < 2 then return null; end if;
  while v_p * 2 <= v_n loop v_p := v_p * 2; end loop;
  v_vor := v_p < v_n;
  v_rounds := (ln(v_p) / ln(2))::int + case when v_vor then 1 else 0 end;
  insert into public.cups (system_id, period_id, name, rounds)
  values (p_system, p_period, 'Pokal ' || (select name from public.league_systems where id = p_system), v_rounds)
  returning id into v_cup;
  insert into public.cup_clubs (cup_id, club_id, budget)
  select v_cup, sc.club_id, 3 * v_rounds + 1
    from public.season_clubs sc join public.seasons s on s.id = sc.season_id
    join public.leagues l on l.id = s.league_id where s.period_id = p_period and l.system_id = p_system;

  -- Termine: Finale nach dem Saisonfinale, die übrigen Runden verteilt zwischen den Ligaspieltagen (je einen Tag danach)
  v_final := coalesce((select pokal_final_at from public.periods where id = p_period),
                      (select max(d.deadline) from public.matchdays d join public.seasons s on s.id = d.season_id where s.period_id = p_period)
                        + interval '2 days');
  select array_agg(x.dl order by x.dl) into v_md from (
    select distinct d.deadline as dl from public.matchdays d join public.seasons s on s.id = d.season_id
      join public.leagues l on l.id = s.league_id
     where s.period_id = p_period and l.system_id = p_system and l.level = 1) x;
  v_m := coalesce(cardinality(v_md), 0);
  for i in 1 .. v_rounds loop
    if i = v_rounds then v_dl := v_final;
    elsif v_m >= 2 then
      k := greatest(1, least(v_m - 1, round(i * (v_m - 1)::numeric / v_rounds)::int));
      v_dl := v_md[k] + interval '1 day';
    else v_dl := v_final - (v_rounds - i) * interval '3 days';
    end if;
    insert into public.cup_rounds (cup_id, number, name, deadline)
    values (v_cup, i, public._cup_round_name(v_rounds, i, v_vor), v_dl);
  end loop;
  perform public._cup_draw((select id from public.cup_rounds where cup_id = v_cup and number = 1));
  perform public._log('pokal_angelegt', format('%s mit %s Vereinen, %s Runden', (select name from public.cups where id = v_cup), v_n, v_rounds),
    null, jsonb_build_object('cup_id', v_cup, 'vereine', v_n, 'runden', v_rounds, 'vorrunde', v_vor));
  return v_cup;
end $$;

-- ---------- Auslosung einer Runde ----------
create or replace function public._cup_draw(p_round uuid)
returns int language plpgsql security definer set search_path = public as $$
declare r record; v_alive uuid[]; v_n int; v_p int := 1; v_play int; i int; v_cnt int := 0;
begin
  select cr.*, c.rounds into r from public.cup_rounds cr join public.cups c on c.id = cr.cup_id where cr.id = p_round;
  if r.drawn_at is not null then return 0; end if;
  select array_agg(club_id order by random()) into v_alive from public.cup_clubs where cup_id = r.cup_id and out_round is null;
  v_n := coalesce(cardinality(v_alive), 0);
  if r.number = 1 then
    while v_p * 2 <= v_n loop v_p := v_p * 2; end loop;
    if v_p < v_n then
      -- Vorrunde: 2·(n − p) Vereine spielen, die übrigen haben ein Freilos (3 Chancen weniger)
      v_play := 2 * (v_n - v_p);
      update public.cup_clubs set freilos = true, budget = budget - 3
       where cup_id = r.cup_id and club_id = any (v_alive[v_play + 1 : v_n]);
      v_alive := v_alive[1 : v_play];
      v_n := v_play;
    end if;
  end if;
  i := 1;
  while i < v_n loop
    insert into public.cup_matches (round_id, home_club_id, away_club_id) values (p_round, v_alive[i], v_alive[i + 1]);
    v_cnt := v_cnt + 1;
    i := i + 2;
  end loop;
  update public.cup_rounds set drawn_at = now() where id = p_round;
  return v_cnt;
end $$;

-- ---------- Abgabe ----------
create or replace function public.cup_submit(p_match uuid, p_club uuid, p_chances int, p_shots text, p_dives text, p_guess numeric)
returns void language plpgsql security definer set search_path = public as $$
declare m record; v_club uuid; v_left int; v_old int;
begin
  v_club := public._resolve_club(p_club);
  select cm.*, cr.deadline, cr.evaluated_at, cr.cup_id into m
    from public.cup_matches cm join public.cup_rounds cr on cr.id = cm.round_id where cm.id = p_match;
  if m.id is null then raise exception 'Pokalspiel nicht gefunden'; end if;
  if v_club not in (m.home_club_id, m.away_club_id) then raise exception 'Dein Verein spielt nicht in diesem Pokalspiel'; end if;
  if m.evaluated_at is not null or now() >= m.deadline then raise exception 'Der Abgabeschluss ist vorbei'; end if;
  if p_chances is null or p_chances < 0 then raise exception 'Bitte 0 oder mehr Chancen eintragen'; end if;
  if p_shots is not null and upper(p_shots) !~ '^[LMR]{10}$' then raise exception 'Bitte alle 10 Elfmeter festlegen (links, Mitte, rechts)'; end if;
  if p_dives is not null and upper(p_dives) !~ '^[LMR]{10}$' then raise exception 'Bitte alle 10 Torwartsprünge festlegen (links, Mitte, rechts)'; end if;
  if p_guess is not null and (p_guess < 1 or p_guess > 50 or p_guess <> round(p_guess, 2)) then
    raise exception 'Die Schätzzahl liegt zwischen 1,00 und 50,00 (höchstens zwei Nachkommastellen)';
  end if;
  perform pg_advisory_xact_lock(hashtext('cup:' || m.cup_id || ':' || v_club));
  select chances into v_old from public.cup_submissions where match_id = p_match and club_id = v_club;
  v_left := public._cup_budget(m.cup_id, v_club) + coalesce(v_old, 0);
  if p_chances > v_left then raise exception 'Im Pokal hast du noch % Chancen', v_left; end if;
  insert into public.cup_submissions (match_id, club_id, chances, shots, dives, guess)
  values (p_match, v_club, p_chances, upper(p_shots), upper(p_dives), p_guess)
  on conflict (match_id, club_id) do update set chances = excluded.chances, shots = excluded.shots, dives = excluded.dives,
     guess = excluded.guess, updated_at = now(), source = 'manager';
end $$;

-- KI-Verein: Chancen etwa gleichmäßig auf die verbleibenden Runden, Elfmeter und Schätzzahl zufällig
create or replace function public._cup_ai(p_match uuid, p_club uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_cup uuid; v_round int; v_rounds int; v_left int; v_ch int; v_s text := ''; v_d text := ''; i int;
begin
  select r.cup_id, r.number, c.rounds into v_cup, v_round, v_rounds
    from public.cup_matches m join public.cup_rounds r on r.id = m.round_id join public.cups c on c.id = r.cup_id where m.id = p_match;
  v_left := public._cup_budget(v_cup, p_club);
  v_ch := least(v_left, greatest(0, floor(v_left::numeric / (v_rounds - v_round + 1))::int + (random() < 0.5)::int));
  for i in 1 .. 10 loop
    v_s := v_s || substr('LMR', 1 + floor(random() * 3)::int, 1);
    v_d := v_d || substr('LMR', 1 + floor(random() * 3)::int, 1);
  end loop;
  insert into public.cup_submissions (match_id, club_id, chances, shots, dives, guess, source)
  values (p_match, p_club, v_ch, v_s, v_d, round((1 + random() * 49)::numeric, 2), 'ki')
  on conflict do nothing;
end $$;

-- ---------- Auswertung einer Runde ----------
create or replace function public._cup_evaluate_round(p_round uuid)
returns int language plpgsql security definer set search_path = public as $$
declare r record; m record; sh record; sa record; p record; v_win uuid; v_by text; v_target numeric(4, 2);
        dh numeric; da numeric; v_rh int; v_ra int; v_n int := 0; v_next uuid; v_period uuid; c record;
begin
  select cr.*, cu.rounds, cu.period_id, cu.id as cup into r
    from public.cup_rounds cr join public.cups cu on cu.id = cr.cup_id where cr.id = p_round for update of cr;
  if r.id is null then raise exception 'Pokalrunde nicht gefunden'; end if;
  if r.evaluated_at is not null then raise exception 'Die Runde ist schon ausgewertet'; end if;
  if now() < r.deadline then raise exception 'Der Abgabeschluss ist noch nicht erreicht'; end if;
  v_period := r.period_id;

  for m in select * from public.cup_matches where round_id = p_round order by id loop
    -- KI-Vereine geben selbst ab
    for c in select x.club_id from (values (m.home_club_id), (m.away_club_id)) x(club_id)
               join public.clubs cl on cl.id = x.club_id and cl.is_ai loop
      perform public._cup_ai(m.id, c.club_id);
    end loop;
    select * into sh from public.cup_submissions where match_id = m.id and club_id = m.home_club_id;
    select * into sa from public.cup_submissions where match_id = m.id and club_id = m.away_club_id;
    update public.cup_matches set home_goals = coalesce(sh.chances, 0), away_goals = coalesce(sa.chances, 0),
           home_missed = sh.club_id is null, away_missed = sa.club_id is null where id = m.id;
    v_win := null; v_by := null;
    if coalesce(sh.chances, 0) <> coalesce(sa.chances, 0) then
      v_win := case when coalesce(sh.chances, 0) > coalesce(sa.chances, 0) then m.home_club_id else m.away_club_id end;
      v_by := 'regulaer';
      -- Sieg in den 90 Minuten: eine Chance zurück ins Pokalbudget
      update public.cup_clubs set bonus = bonus + 1 where cup_id = r.cup and club_id = v_win;
    else
      select * into p from public._cup_penalties(sh.shots, sh.dives, sa.shots, sa.dives);
      update public.cup_matches set pen_home = p.ph, pen_away = p.pa, pen_log = p.log where id = m.id;
      if p.ph <> p.pa then
        v_win := case when p.ph > p.pa then m.home_club_id else m.away_club_id end; v_by := 'elfmeter';
      else
        v_target := round((1 + random() * 49)::numeric, 2);
        update public.cup_matches set guess_target = v_target where id = m.id;
        dh := abs(sh.guess - v_target); da := abs(sa.guess - v_target);
        if dh is distinct from da and (dh is not null or da is not null) then
          v_win := case when da is null or (dh is not null and dh < da) then m.home_club_id else m.away_club_id end; v_by := 'schaetzfrage';
        else
          v_rh := public._cup_budget(r.cup, m.home_club_id); v_ra := public._cup_budget(r.cup, m.away_club_id);
          if v_rh <> v_ra then
            v_win := case when v_rh > v_ra then m.home_club_id else m.away_club_id end; v_by := 'restchancen';
          elsif sh.updated_at is distinct from sa.updated_at and sh.club_id is not null and sa.club_id is not null then
            v_win := case when sh.updated_at < sa.updated_at then m.home_club_id else m.away_club_id end; v_by := 'abgabezeit';
          elsif public._missed_in_period(v_period, m.home_club_id) <> public._missed_in_period(v_period, m.away_club_id) then
            v_win := case when public._missed_in_period(v_period, m.home_club_id) < public._missed_in_period(v_period, m.away_club_id)
                          then m.home_club_id else m.away_club_id end; v_by := 'aktivitaet';
          else
            v_win := case when random() < 0.5 then m.home_club_id else m.away_club_id end; v_by := 'los';
          end if;
        end if;
      end if;
    end if;
    update public.cup_matches set winner_club_id = v_win, decided_by = v_by where id = m.id;
    update public.cup_clubs set out_round = r.number
     where cup_id = r.cup and club_id = case when v_win = m.home_club_id then m.away_club_id else m.home_club_id end;
    perform public._cup_report(m.id);
    v_n := v_n + 1;
  end loop;

  update public.cup_rounds set evaluated_at = now() where id = p_round;
  if r.number = r.rounds then
    update public.cups set status = 'beendet',
           winner_club_id = (select winner_club_id from public.cup_matches where round_id = p_round limit 1)
     where id = r.cup;
  else
    select id into v_next from public.cup_rounds where cup_id = r.cup and number = r.number + 1;
    perform public._cup_draw(v_next);
  end if;
  perform public._cup_push(p_round);
  return v_n;
end $$;

create or replace function public.admin_cup_evaluate(p_round uuid)
returns int language plpgsql security definer set search_path = public as $$
begin
  perform public._require_admin();
  return public._cup_evaluate_round(p_round);
end $$;

-- Pokalrunde verschieben (nur Haupt-Admin; Reihenfolge der Runden bleibt erhalten)
create or replace function public.admin_move_cup_round(p_round uuid, p_deadline timestamptz)
returns void language plpgsql security definer set search_path = public as $$
declare r record;
begin
  perform public._require_admin();
  select * into r from public.cup_rounds where id = p_round;
  if r.id is null then raise exception 'Pokalrunde nicht gefunden'; end if;
  if r.evaluated_at is not null then raise exception 'Die Runde ist schon ausgewertet'; end if;
  if exists (select 1 from public.cup_rounds x where x.cup_id = r.cup_id and
             ((x.number < r.number and x.deadline >= p_deadline) or (x.number > r.number and x.deadline <= p_deadline))) then
    raise exception 'Die Reihenfolge der Pokalrunden muss erhalten bleiben';
  end if;
  update public.cup_rounds set deadline = p_deadline where id = p_round;
  perform public._log('pokalrunde_verschoben', format('%s verschoben', r.name),
    jsonb_build_object('round_id', p_round, 'deadline', r.deadline), jsonb_build_object('round_id', p_round, 'deadline', p_deadline));
end $$;

-- Automatisch um 20:05 Uhr (wie die Liga)
create or replace function public._cron_cup(p_force boolean default false)
returns int language plpgsql security definer set search_path = public as $$
declare d record; v_n int := 0;
begin
  if not p_force and extract(hour from now() at time zone 'Europe/Berlin') <> 20 then return 0; end if;
  for d in select r.id from public.cup_rounds r join public.cups c on c.id = r.cup_id
            where c.status = 'laufend' and r.evaluated_at is null and r.drawn_at is not null and r.deadline <= now()
            order by r.deadline loop
    begin
      perform public._cup_evaluate_round(d.id);
      v_n := v_n + 1;
    exception when others then
      raise warning 'Automatische Pokalauswertung von % fehlgeschlagen: %', d.id, sqlerrm;
    end;
  end loop;
  return v_n;
end $$;

-- ---------- Für die Seite ----------
-- Überblick: alle Runden mit Spielen und Ergebnissen; Abgaben erst nach der Auswertung
create or replace function public.cup_overview(p_cup uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'cup', (select to_jsonb(c) from public.cups c where c.id = p_cup),
    'rounds', coalesce((select jsonb_agg(jsonb_build_object(
        'id', r.id, 'number', r.number, 'name', r.name, 'deadline', r.deadline, 'evaluated_at', r.evaluated_at,
        'matches', coalesce((select jsonb_agg(jsonb_build_object(
            'id', m.id, 'home', m.home_club_id, 'away', m.away_club_id, 'home_goals', m.home_goals, 'away_goals', m.away_goals,
            'pen_home', m.pen_home, 'pen_away', m.pen_away, 'decided_by', m.decided_by, 'winner', m.winner_club_id,
            'guess_target', m.guess_target,
            'guess_home', case when r.evaluated_at is not null then (select s.guess from public.cup_submissions s where s.match_id = m.id and s.club_id = m.home_club_id) end,
            'guess_away', case when r.evaluated_at is not null then (select s.guess from public.cup_submissions s where s.match_id = m.id and s.club_id = m.away_club_id) end,
            'pen_log', case when r.evaluated_at is not null then m.pen_log end) order by m.id)
          from public.cup_matches m where m.round_id = r.id), '[]')) order by r.number)
      from public.cup_rounds r where r.cup_id = p_cup), '[]'),
    'freilos', coalesce((select jsonb_agg(club_id) from public.cup_clubs where cup_id = p_cup and freilos), '[]'));
$$;

-- Eigener Stand: Budget und das nächste offene Pokalspiel samt eigener Abgabe
create or replace function public.my_cup(p_club uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_club uuid := public._resolve_club(p_club); v_cup uuid; m record; s record;
begin
  select cc.cup_id into v_cup from public.cup_clubs cc join public.cups c on c.id = cc.cup_id
   where cc.club_id = v_club order by (c.status = 'laufend') desc, c.created_at desc limit 1;
  if v_cup is null then return null; end if;
  select cm.*, cr.name as round_name, cr.deadline into m from public.cup_matches cm join public.cup_rounds cr on cr.id = cm.round_id
   where cr.cup_id = v_cup and cr.evaluated_at is null and v_club in (cm.home_club_id, cm.away_club_id) limit 1;
  select * into s from public.cup_submissions where match_id = m.id and club_id = v_club;
  return jsonb_build_object('cup_id', v_cup, 'budget', public._cup_budget(v_cup, v_club),
    'out_round', (select out_round from public.cup_clubs where cup_id = v_cup and club_id = v_club),
    'freilos', (select freilos from public.cup_clubs where cup_id = v_cup and club_id = v_club),
    'match', case when m.id is null then null else jsonb_build_object('id', m.id, 'round', m.round_name, 'deadline', m.deadline,
       'opponent', case when m.home_club_id = v_club then m.away_club_id else m.home_club_id end, 'home', m.home_club_id = v_club) end,
    'submission', case when s.match_id is null then null else jsonb_build_object('chances', s.chances, 'shots', s.shots, 'dives', s.dives,
       'guess', s.guess, 'updated_at', s.updated_at) end);
end $$;

-- ---------- Zeitung: Pokalberichte ----------
-- Platzhalter: {W}/{L} Sieger/Verlierer (mit Artikelformen), {H}/{A} Heim/Gast, {E} Ergebnis aus Siegersicht,
-- {ER} Ergebnis bei Gleichstand, {P} Elfmeterschießen aus Siegersicht, {R} Runde, {Z} Zielzahl, {GW}/{GL} Schätzungen
create or replace function public._cup_texts()
returns jsonb language sql immutable as $$
select '{
  "sieg": {"w": 60,
    "h": ["{W} zieht in die nächste Runde ein", "{R}: {W} schlägt {L}", "{^Wn} {W:löst|lösen} das Ticket für die nächste Runde"],
    "b": ["{R} im Pokal: {W} gewinnt mit {E} gegen {L} und steht eine Runde weiter.", "Für {L} ist der Pokal vorbei: {W} setzt sich mit {E} durch.", "{R} im Pokal: {W} besiegt {L} mit {E}."]},
  "klar": {"w": 65,
    "h": ["Pokalgala: {W} fegt {L} weg", "Keine Chance für {L}: {W} siegt {E}", "{W} marschiert weiter"],
    "b": ["Eine klare Angelegenheit: {W} gewinnt mit {E} gegen {L}.", "{L} hat im Pokal nichts zu bestellen, {W} siegt {E}."]},
  "knapp": {"w": 62,
    "h": ["Pokalzittern: {W} weiter", "Knapp, aber weiter: {W}", "{W} zittert sich in die nächste Runde"],
    "b": ["Mit dem knappsten aller Ergebnisse, {E}, setzt sich {W} gegen {L} durch.", "Ein Tor macht den Unterschied: {W} schlägt {L} mit {E}."]},
  "elfmeter": {"w": 80,
    "h": ["Elfmeterkrimi: {W} weiter", "Nervenstärke vom Punkt: {W} schlägt {L}", "{W} gewinnt das Elfmeterschießen"],
    "b": ["Nach dem {ER} in der regulären Spielzeit muss das Elfmeterschießen entscheiden. Mit {P} behält {W} die Nerven und wirft {L} aus dem Pokal.",
          "{H} und {A} trennen sich {ER}, also geht es vom Punkt weiter. {W} gewinnt das Elfmeterschießen mit {P}.",
          "Nach einem nervenaufreibenden Elfmeterschießen setzt sich {W} mit {P} gegen {L} durch."]},
  "schaetzfrage": {"w": 85,
    "h": ["Die Schätzfrage entscheidet: {W} weiter", "Ein Krimi bis zur letzten Zahl: {W} schlägt {L}", "Kopfrechnen statt Elfmeter: {W} weiter"],
    "b": ["Nach dem {ER} und einem Elfmeterschießen ohne Sieger muss die Schätzfrage her. Gesucht war die {Z}, {W} lag mit {GW} näher dran als {L} mit {GL}.",
          "Auch zehn Elfmeter brachten keine Entscheidung. Erst die Schätzfrage: Die Zahl lautete {Z}. {W} tippte {GW}, {L} {GL}."]},
  "restchancen": {"w": 85,
    "h": ["Am grünen Tisch: {W} weiter", "Die Restchancen entscheiden für {W}", "{W} weiter dank der besseren Haushaltsführung"],
    "b": ["{ER}, kein Sieger im Elfmeterschießen, gleich weit weg bei der Schätzfrage. Am Ende entscheiden die übrigen Pokalchancen: {W} hat mehr im Topf und ist weiter."]},
  "abgabezeit": {"w": 85,
    "h": ["Der frühe Vogel: {W} weiter", "Die Uhr entscheidet für {W}"],
    "b": ["Gleichstand nach 90 Minuten, kein Sieger vom Punkt, gleich nah an der Schätzzahl, gleich viele Chancen übrig. Dann zählt die Uhr: {W} hat früher abgegeben als {L} und zieht deshalb in die nächste Runde ein."]},
  "aktivitaet": {"w": 85,
    "h": ["Fleißkärtchen für {W}", "Die Zuverlässigkeit entscheidet: {W} weiter"],
    "b": ["Kein Sieger auf dem Platz, vom Punkt, bei der Schätzfrage, bei den übrigen Chancen und bei der Abgabezeit. {W} hat in dieser Saison weniger Abgaben verpasst als {L} und ist deshalb weiter."]},
  "los": {"w": 90,
    "h": ["Grippewelle: Losfee Hilde Hirsch entscheidet", "Hilde Hirsch zieht {W} aus dem Lostopf", "Pokal-Kuriosum: Das Los schickt {W} weiter"],
    "b": ["Grippewelle: Keine der beiden Mannschaften bekam eine komplette Elf auf den Platz. Entschieden hat das Spiel Losfee Hilde Hirsch. Sie zog {W}, für {L} ist der Pokal vorbei.",
          "Weder auf dem Platz noch vom Punkt noch bei der Schätzfrage gab es einen Sieger zwischen {H} und {A}. Am Ende griff Losfee Hilde Hirsch in den Topf: {W} ist weiter."]},
  "finale": {"w": 99,
    "h": ["{W} ist Pokalsieger!", "Der Pokal geht an {W}", "Triumph im Finale: {W} holt den Pokal"],
    "b": ["Das Finale ist entschieden: {W} schlägt {L} mit {E} und stemmt den Pokal in die Höhe. Für {L} bleibt nach einer starken Pokalsaison nur der zweite Platz.",
          "Großer Abend für {W}: Mit {E} gegen {L} {W:holt|holen} {Wn} den Pokal. Die Fans feiern bis tief in die Nacht."]},
  "finale_elfmeter": {"w": 99,
    "h": ["Elfmeterdrama im Finale: {W} ist Pokalsieger!", "Vom Punkt zum Pokal: {W} triumphiert"],
    "b": ["Was für ein Finale! Nach dem {ER} in der regulären Spielzeit fiel die Entscheidung vom Punkt. {W} gewinnt das Elfmeterschießen mit {P} gegen {L} und holt den Pokal."]},
  "finale_glueck": {"w": 99,
    "h": ["Pokalsieger am grünen Tisch: {W}", "Das kurioseste Finale: {W} holt den Pokal"],
    "b": ["Ein Finale, über das man noch lange sprechen wird: {ER} nach regulärer Spielzeit, kein Sieger im Elfmeterschießen. Erst {X} bringt die Entscheidung, und {W} darf den Pokal in die Höhe stemmen."]}
}'::jsonb;
$$;

create or replace function public._cup_report(p_match uuid)
returns void language plpgsql security definer set search_path = public as $$
declare m record; v_txt jsonb := public._cup_texts(); v_cat text; v_vars jsonb; v_seed int; v_los uuid; v_d int;
        v_gw numeric; v_gl numeric; v_final boolean;
begin
  select cm.*, cr.name as round_name, cr.number, cu.rounds into m
    from public.cup_matches cm join public.cup_rounds cr on cr.id = cm.round_id join public.cups cu on cu.id = cr.cup_id
   where cm.id = p_match;
  if m.winner_club_id is null then return; end if;
  v_final := m.number = m.rounds;
  v_los := case when m.winner_club_id = m.home_club_id then m.away_club_id else m.home_club_id end;
  v_d := abs(m.home_goals - m.away_goals);
  v_cat := case when m.decided_by = 'regulaer' then case when v_final then 'finale' when v_d >= 3 then 'klar' when v_d = 1 then 'knapp' else 'sieg' end
                when m.decided_by = 'elfmeter' then case when v_final then 'finale_elfmeter' else 'elfmeter' end
                when v_final then 'finale_glueck'
                else m.decided_by end;
  select guess into v_gw from public.cup_submissions where match_id = p_match and club_id = m.winner_club_id;
  select guess into v_gl from public.cup_submissions where match_id = p_match and club_id = v_los;
  v_vars := public._club_vars('W', m.winner_club_id) || public._club_vars('L', v_los)
         || public._club_vars('H', m.home_club_id) || public._club_vars('A', m.away_club_id)
         || jsonb_build_object(
              'E', case when m.winner_club_id = m.home_club_id then m.home_goals || ':' || m.away_goals else m.away_goals || ':' || m.home_goals end,
              'ER', m.home_goals || ':' || m.away_goals,
              'P', case when m.winner_club_id = m.home_club_id then m.pen_home || ':' || m.pen_away else m.pen_away || ':' || m.pen_home end,
              'R', m.round_name,
              'Z', replace(to_char(m.guess_target, 'FM90.00'), '.', ','),
              'GW', coalesce(replace(to_char(v_gw, 'FM90.00'), '.', ','), 'keine Zahl'),
              'GL', coalesce(replace(to_char(v_gl, 'FM90.00'), '.', ','), 'keine Zahl'),
              'X', case m.decided_by when 'schaetzfrage' then 'die Schätzfrage' when 'restchancen' then 'der Blick auf die übrigen Pokalchancen'
                                     when 'abgabezeit' then 'die frühere Abgabe' when 'aktivitaet' then 'die Zahl der verpassten Abgaben'
                                     else 'Losfee Hilde Hirsch' end);
  v_seed := abs(hashtext(p_match::text));
  insert into public.cup_reports (match_id, category, weight, headline, body)
  values (p_match, v_cat, (v_txt -> v_cat ->> 'w')::int,
          public._fill(v_txt -> v_cat -> 'h' ->> (v_seed % jsonb_array_length(v_txt -> v_cat -> 'h')), v_vars),
          public._fill(v_txt -> v_cat -> 'b' ->> ((v_seed / 7) % jsonb_array_length(v_txt -> v_cat -> 'b')), v_vars))
  on conflict (match_id) do nothing;
end $$;

-- ---------- Push: Pokalergebnis und Erinnerung ----------
create or replace function public._cup_push(p_round uuid)
returns void language plpgsql security definer set search_path = public as $$
declare r record; m record;
begin
  select cr.*, cu.name as cup_name into r from public.cup_rounds cr join public.cups cu on cu.id = cr.cup_id where cr.id = p_round;
  for m in select cm.*, h.name hn, a.name an, h.manager_id hm, a.manager_id am
             from public.cup_matches cm join public.clubs h on h.id = cm.home_club_id join public.clubs a on a.id = cm.away_club_id
            where cm.round_id = p_round loop
    perform public._push_add(x.mgr, 'zeitung', 'pk:' || p_round, format('%s: %s', r.cup_name, r.name),
      format('%s %s:%s %s%s', m.hn, m.home_goals, m.away_goals, m.an,
             case m.decided_by when 'regulaer' then '' when 'elfmeter' then format(' (i. E. %s:%s)', m.pen_home, m.pen_away) else ' (Entscheidung nach Elfmeterschießen)' end),
      './#pokal', 'append')
      from (values (m.hm), (m.am)) x(mgr) where x.mgr is not null;
  end loop;
end $$;

-- Erinnerung um 14 Uhr: Liga wie bisher, dazu Pokalspiele ohne Abgabe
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
  for r in
    select cr.id as rd, cr.name, c.id as club, c.manager_id, o.name as opp_name
      from public.cup_rounds cr join public.cups cu on cu.id = cr.cup_id and cu.status = 'laufend'
      join public.cup_matches m on m.round_id = cr.id
      cross join lateral (values (m.home_club_id, m.away_club_id), (m.away_club_id, m.home_club_id)) x(own, opp)
      join public.clubs c on c.id = x.own and c.manager_id is not null and not c.is_ai
      join public.clubs o on o.id = x.opp
     where cr.evaluated_at is null and cr.deadline > now()
       and (cr.deadline at time zone 'Europe/Berlin')::date = (now() at time zone 'Europe/Berlin')::date
       and not exists (select 1 from public.cup_submissions sb where sb.match_id = m.id and sb.club_id = c.id)
  loop
    perform public._push_add(r.manager_id, 'erinnerung', 'pk:' || r.rd || ':' || r.club,
      'Pokal: Abgabe bis 20 Uhr', format('%s gegen %s: Du hast noch nichts eingetragen.', r.name, r.opp_name), './#pokal');
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- ---------- Spielzeit starten: zusätzlich der Pokal je Ligasystem ----------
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
  perform public._log('spielzeit_gestartet', format('Spielzeit „%s“ gestartet', (select name from public.periods where id = v_period)),
    null, jsonb_build_object('period_id', v_period, 'ligen', v_n));
  return v_n;
end $$;

-- ---------- Zeitsteuerung (nur wo pg_cron vorhanden ist) ----------
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'chancenliga_pokal';
    -- 18:06 und 19:06 UTC; die Funktion arbeitet nur, wenn es in Berlin 20 Uhr ist
    perform cron.schedule('chancenliga_pokal', '6 18,19 * * *', 'select public._cron_cup()');
  end if;
end $$;

-- ---------- Rechte ----------
revoke all on function public._cup_round_name(int, int, boolean), public._cup_budget(uuid, uuid),
  public._cup_penalties(text, text, text, text), public._missed_in_period(uuid, uuid), public._cup_create(uuid, uuid),
  public._cup_draw(uuid), public._cup_ai(uuid, uuid), public._cup_evaluate_round(uuid), public._cron_cup(boolean),
  public._cup_texts(), public._cup_report(uuid), public._cup_push(uuid)
  from public, anon, authenticated;
revoke all on function public.cup_submit(uuid, uuid, int, text, text, numeric), public.admin_cup_evaluate(uuid),
  public.admin_move_cup_round(uuid, timestamptz), public.cup_overview(uuid), public.my_cup(uuid) from public, anon;
grant execute on function public.cup_submit(uuid, uuid, int, text, text, numeric), public.admin_cup_evaluate(uuid),
  public.admin_move_cup_round(uuid, timestamptz), public.cup_overview(uuid), public.my_cup(uuid) to authenticated;
