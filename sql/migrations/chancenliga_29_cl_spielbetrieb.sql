-- =====================================================================
-- Chancenliga 2.0, Teil 3: Champions League – Spielbetrieb
-- Beschlüsse 17.–21.12.2026:
--  * Viertelfinale und Halbfinale mit Hin- und Rückspiel (Summe zählt, Auswärtstore nicht doppelt), Finale ein Spiel.
--  * Viertelfinale: Topf 1 gegen Topf 2. Ab dem Halbfinale frei gelost.
--  * Mit Chancen wie Liga und Pokal (Tore = Chancen), CL-Budget 16, keine Bonus-Chancen.
--  * Gleichstand (Summe bzw. Finale): Elfmeterschießen, Schätzfrage, Rest-Chancen, Abgabezeit, Aktivität, Los.
--    Elfmeter und Schätzzahl gibt man im Rückspiel bzw. im Finale mit ab.
--  * Versäumt: 0 Chancen, alle Elfmeter verschossen, Torwart hält keinen, Schätzfrage verloren.
--  * Prämie: Sieger 3, Finalgegner 1 Bonus-Chance für das Ligabudget der folgenden Saison (nicht für Gäste).
--  * Termine zwischen den Ligaspieltagen, Finale am CL-Finaltag der Spielzeit (nach dem Pokalfinale).
-- Zeitungsberichte und Push kommen mit Teil 5. Mehrfach ausführbar.
-- =====================================================================

create table if not exists public.cl_rounds (
  id            uuid primary key default gen_random_uuid(),
  cl_id         uuid not null references public.champions_leagues(id),
  number        int not null check (number between 1 and 5),
  name          text not null,
  stage         text not null check (stage in ('viertelfinale', 'halbfinale', 'finale')),
  leg           int check (leg in (1, 2)),                     -- null beim Finale
  deadline      timestamptz not null,
  drawn_at      timestamptz,
  evaluated_at  timestamptz,
  unique (cl_id, number)
);
create table if not exists public.cl_ties (
  id             uuid primary key default gen_random_uuid(),
  cl_id          uuid not null references public.champions_leagues(id),
  stage          text not null check (stage in ('viertelfinale', 'halbfinale', 'finale')),
  club_a         uuid not null references public.clubs(id),
  club_b         uuid not null references public.clubs(id),
  pen_a          int,
  pen_b          int,
  pen_log        jsonb,
  guess_target   numeric(4, 2),
  decided_by     text check (decided_by in ('regulaer', 'elfmeter', 'schaetzfrage', 'restchancen', 'abgabezeit', 'aktivitaet', 'los')),
  winner_club_id uuid references public.clubs(id)
);
create table if not exists public.cl_matches (
  id            uuid primary key default gen_random_uuid(),
  tie_id        uuid not null references public.cl_ties(id),
  round_id      uuid not null references public.cl_rounds(id),
  home_club_id  uuid not null references public.clubs(id),
  away_club_id  uuid not null references public.clubs(id),
  home_goals    int,
  away_goals    int,
  home_missed   boolean not null default false,
  away_missed   boolean not null default false
);
create index if not exists cl_matches_round on public.cl_matches (round_id);
create table if not exists public.cl_submissions (
  match_id    uuid not null references public.cl_matches(id),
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

alter table public.cl_rounds enable row level security;
alter table public.cl_ties enable row level security;
alter table public.cl_matches enable row level security;
alter table public.cl_submissions enable row level security;
revoke all on public.cl_rounds, public.cl_ties, public.cl_matches, public.cl_submissions from anon, authenticated;
grant select on public.cl_rounds to authenticated;
drop policy if exists read_cl_rounds on public.cl_rounds;
create policy read_cl_rounds on public.cl_rounds for select to authenticated using (true);
-- Spiele, Paarungen und Abgaben nur über die Funktionen (Abgaben bleiben bis zur Auswertung geheim)

-- ---------- Hilfen ----------
create or replace function public._cl_budget(p_cl uuid, p_club uuid)
returns int language sql stable security definer set search_path = public as $$
  select x.budget - coalesce((select sum(s.chances) from public.cl_submissions s join public.cl_matches m on m.id = s.match_id
                                join public.cl_rounds r on r.id = m.round_id
                               where r.cl_id = p_cl and s.club_id = p_club), 0)::int
    from public.cl_clubs x where x.cl_id = p_cl and x.club_id = p_club;
$$;

create or replace function public._cl_round_name(p_number int)
returns text language sql immutable as $$
  select (array['Viertelfinale, Hinspiel', 'Viertelfinale, Rückspiel', 'Halbfinale, Hinspiel', 'Halbfinale, Rückspiel', 'Finale'])[p_number];
$$;

-- Termine: Runden 1–4 verteilt zwischen den Ligaspieltagen der obersten Liga (je zwei Tage danach, Pokal liegt einen Tag danach),
-- das Finale am CL-Finaltag der Spielzeit. Uhrzeit wie die Liga.
create or replace function public._cl_schedule(p_cl uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_period uuid; v_md timestamptz[]; v_m int; v_final timestamptz; i int; k int; v_dl timestamptz;
begin
  if p_cl is null or exists (select 1 from public.cl_rounds where cl_id = p_cl) then return; end if;
  select period_id into v_period from public.champions_leagues where id = p_cl;
  v_final := coalesce((select cl_final_at from public.periods where id = v_period),
                      (select max(d.deadline) from public.matchdays d join public.seasons s on s.id = d.season_id where s.period_id = v_period)
                        + interval '4 days');
  select array_agg(x.dl order by x.dl) into v_md from (
    select distinct d.deadline as dl from public.matchdays d join public.seasons s on s.id = d.season_id
      join public.leagues l on l.id = s.league_id where s.period_id = v_period and l.level = 1) x;
  v_m := coalesce(cardinality(v_md), 0);
  for i in 1 .. 5 loop
    if i = 5 then v_dl := v_final;
    elsif v_m >= 2 then
      k := greatest(1, least(v_m - 1, round(i * (v_m - 1)::numeric / 5)::int));
      v_dl := v_md[k] + interval '2 days';
    else v_dl := v_final - (5 - i) * interval '3 days';
    end if;
    -- Reihenfolge sichern, falls zwei Runden auf denselben Spieltag fallen
    if i > 1 and v_dl <= (select deadline from public.cl_rounds where cl_id = p_cl and number = i - 1) then
      v_dl := (select deadline from public.cl_rounds where cl_id = p_cl and number = i - 1) + interval '1 day';
    end if;
    insert into public.cl_rounds (cl_id, number, name, stage, leg, deadline)
    values (p_cl, i, public._cl_round_name(i),
            case when i <= 2 then 'viertelfinale' when i <= 4 then 'halbfinale' else 'finale' end,
            case when i = 5 then null when i % 2 = 1 then 1 else 2 end, v_dl);
  end loop;
end $$;

-- Paarung mit Hin- und Rückspiel bzw. Finale anlegen; der Gastgeber des Hinspiels wird gelost
create or replace function public._cl_tie(p_cl uuid, p_stage text, p_a uuid, p_b uuid, p_round1 uuid, p_round2 uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_tie uuid; v_h uuid; v_g uuid;
begin
  if random() < 0.5 then v_h := p_a; v_g := p_b; else v_h := p_b; v_g := p_a; end if;
  insert into public.cl_ties (cl_id, stage, club_a, club_b) values (p_cl, p_stage, v_h, v_g) returning id into v_tie;
  insert into public.cl_matches (tie_id, round_id, home_club_id, away_club_id) values (v_tie, p_round1, v_h, v_g);
  if p_round2 is not null then
    insert into public.cl_matches (tie_id, round_id, home_club_id, away_club_id) values (v_tie, p_round2, v_g, v_h);
  end if;
  return v_tie;
end $$;

-- Viertelfinale auslosen (Topf 1 gegen Topf 2). Offene Wahlen entscheidet vorher die Automatik.
create or replace function public._cl_draw_qf(p_cl uuid)
returns void language plpgsql security definer set search_path = public as $$
declare a uuid[]; b uuid[]; i int; r1 uuid; r2 uuid;
begin
  if (select status from public.champions_leagues where id = p_cl) <> 'qualifikation' then raise exception 'Das Viertelfinale ist schon ausgelost'; end if;
  perform public._cl_schedule(p_cl);
  perform public._cl_auto_choose(p_cl);
  perform public._cl_fill_guests(p_cl);
  select array_agg(club_id order by random()) into a from public.cl_clubs where cl_id = p_cl and pot = 1 and not withdrawn;
  select array_agg(club_id order by random()) into b from public.cl_clubs where cl_id = p_cl and pot = 2 and not withdrawn;
  if coalesce(cardinality(a), 0) <> 4 or coalesce(cardinality(b), 0) <> 4 then raise exception 'Die Lostöpfe sind nicht vollständig'; end if;
  select id into r1 from public.cl_rounds where cl_id = p_cl and number = 1;
  select id into r2 from public.cl_rounds where cl_id = p_cl and number = 2;
  for i in 1 .. 4 loop perform public._cl_tie(p_cl, 'viertelfinale', a[i], b[i], r1, r2); end loop;
  update public.cl_rounds set drawn_at = now() where cl_id = p_cl and number in (1, 2);
  update public.champions_leagues set status = 'laufend' where id = p_cl;
  perform public._log('cl_auslosung', 'Champions League: Viertelfinale ausgelost', null, jsonb_build_object('cl_id', p_cl));
end $$;

-- Halbfinale frei auslosen, Finale aus den Halbfinal-Siegern
create or replace function public._cl_draw_next(p_cl uuid, p_after int)
returns void language plpgsql security definer set search_path = public as $$
declare w uuid[]; r1 uuid; r2 uuid;
begin
  if p_after = 2 then
    select array_agg(winner_club_id order by random()) into w from public.cl_ties where cl_id = p_cl and stage = 'viertelfinale';
    select id into r1 from public.cl_rounds where cl_id = p_cl and number = 3;
    select id into r2 from public.cl_rounds where cl_id = p_cl and number = 4;
    perform public._cl_tie(p_cl, 'halbfinale', w[1], w[2], r1, r2);
    perform public._cl_tie(p_cl, 'halbfinale', w[3], w[4], r1, r2);
    update public.cl_rounds set drawn_at = now() where cl_id = p_cl and number in (3, 4);
  elsif p_after = 4 then
    select array_agg(winner_club_id order by random()) into w from public.cl_ties where cl_id = p_cl and stage = 'halbfinale';
    select id into r1 from public.cl_rounds where cl_id = p_cl and number = 5;
    perform public._cl_tie(p_cl, 'finale', w[1], w[2], r1, null);
    update public.cl_rounds set drawn_at = now() where cl_id = p_cl and number = 5;
  end if;
end $$;

-- ---------- Abgabe ----------
create or replace function public.cl_submit(p_match uuid, p_club uuid, p_chances int, p_shots text default null, p_dives text default null, p_guess numeric default null)
returns void language plpgsql security definer set search_path = public as $$
declare m record; v_club uuid; v_left int; v_old int;
begin
  v_club := public._resolve_club(p_club);
  select cm.*, cr.deadline, cr.evaluated_at, cr.cl_id, cr.leg, cr.stage into m
    from public.cl_matches cm join public.cl_rounds cr on cr.id = cm.round_id where cm.id = p_match;
  if m.id is null then raise exception 'CL-Spiel nicht gefunden'; end if;
  if v_club not in (m.home_club_id, m.away_club_id) then raise exception 'Dein Verein spielt nicht in diesem CL-Spiel'; end if;
  if m.evaluated_at is not null or now() >= m.deadline then raise exception 'Der Abgabeschluss ist vorbei'; end if;
  if p_chances is null or p_chances < 0 then raise exception 'Bitte 0 oder mehr Chancen eintragen'; end if;
  if m.leg = 1 and (p_shots is not null or p_dives is not null or p_guess is not null) then
    raise exception 'Elfmeter und Schätzzahl gibst du erst im Rückspiel ab';
  end if;
  if p_shots is not null and upper(p_shots) !~ '^[LMR]{10}$' then raise exception 'Bitte alle 10 Elfmeter festlegen (links, Mitte, rechts)'; end if;
  if p_dives is not null and upper(p_dives) !~ '^[LMR]{10}$' then raise exception 'Bitte alle 10 Torwartsprünge festlegen (links, Mitte, rechts)'; end if;
  if p_guess is not null and (p_guess < 1 or p_guess > 50 or p_guess <> round(p_guess, 2)) then
    raise exception 'Die Schätzzahl liegt zwischen 1,00 und 50,00 (höchstens zwei Nachkommastellen)';
  end if;
  perform pg_advisory_xact_lock(hashtext('cl:' || m.cl_id || ':' || v_club));
  select chances into v_old from public.cl_submissions where match_id = p_match and club_id = v_club;
  v_left := public._cl_budget(m.cl_id, v_club) + coalesce(v_old, 0);
  if p_chances > v_left then raise exception 'In der Champions League hast du noch % Chancen', v_left; end if;
  insert into public.cl_submissions (match_id, club_id, chances, shots, dives, guess)
  values (p_match, v_club, p_chances, upper(p_shots), upper(p_dives), p_guess)
  on conflict (match_id, club_id) do update set chances = excluded.chances, shots = excluded.shots, dives = excluded.dives,
     guess = excluded.guess, updated_at = now(), source = 'manager';
end $$;

-- KI (Liga-KI und Gäste): Chancen etwa gleichmäßig auf die höchstens noch möglichen Spiele, Elfmeter und Schätzzahl zufällig
create or replace function public._cl_ai(p_match uuid, p_club uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_cl uuid; v_num int; v_leg int; v_left int; v_ch int; v_s text := ''; v_d text := ''; i int;
begin
  select r.cl_id, r.number, r.leg into v_cl, v_num, v_leg
    from public.cl_matches m join public.cl_rounds r on r.id = m.round_id where m.id = p_match;
  v_left := public._cl_budget(v_cl, p_club);
  v_ch := least(v_left, greatest(0, floor(v_left::numeric / (5 - v_num + 1))::int + (random() < 0.5)::int));
  if v_leg is distinct from 1 then
    for i in 1 .. 10 loop
      v_s := v_s || substr('LMR', 1 + floor(random() * 3)::int, 1);
      v_d := v_d || substr('LMR', 1 + floor(random() * 3)::int, 1);
    end loop;
  end if;
  insert into public.cl_submissions (match_id, club_id, chances, shots, dives, guess, source)
  values (p_match, p_club, v_ch, nullif(v_s, ''), nullif(v_d, ''),
          case when v_leg is distinct from 1 then round((1 + random() * 49)::numeric, 2) end, 'ki')
  on conflict do nothing;
end $$;

-- ---------- Entscheidung einer Paarung (nach dem Rückspiel bzw. im Finale) ----------
create or replace function public._cl_decide_tie(p_tie uuid, p_last uuid)
returns void language plpgsql security definer set search_path = public as $$
declare t record; m record; sh record; sa record; p record; ga int; gb int; v_win uuid; v_by text; v_target numeric(4, 2);
        dh numeric; da numeric; rh int; ra int; mh int; ma int; v_period uuid;
begin
  select * into t from public.cl_ties where id = p_tie;
  select * into m from public.cl_matches where id = p_last;
  select coalesce(sum(case when x.home_club_id = t.club_a then x.home_goals else x.away_goals end), 0),
         coalesce(sum(case when x.home_club_id = t.club_b then x.home_goals else x.away_goals end), 0)
    into ga, gb from public.cl_matches x where x.tie_id = p_tie;
  if ga <> gb then
    v_win := case when ga > gb then t.club_a else t.club_b end; v_by := 'regulaer';
  else
    -- Elfmeter und Schätzzahl aus dem letzten Spiel; die Heimelf dieses Spiels schießt zuerst
    select * into sh from public.cl_submissions where match_id = m.id and club_id = m.home_club_id;
    select * into sa from public.cl_submissions where match_id = m.id and club_id = m.away_club_id;
    select * into p from public._cup_penalties(sh.shots, sh.dives, sa.shots, sa.dives);
    update public.cl_ties set pen_a = case when t.club_a = m.home_club_id then p.ph else p.pa end,
                              pen_b = case when t.club_b = m.home_club_id then p.ph else p.pa end, pen_log = p.log where id = p_tie;
    if p.ph <> p.pa then
      v_win := case when p.ph > p.pa then m.home_club_id else m.away_club_id end; v_by := 'elfmeter';
    else
      v_target := round((1 + random() * 49)::numeric, 2);
      update public.cl_ties set guess_target = v_target where id = p_tie;
      dh := abs(sh.guess - v_target); da := abs(sa.guess - v_target);
      if dh is distinct from da and (dh is not null or da is not null) then
        v_win := case when da is null or (dh is not null and dh < da) then m.home_club_id else m.away_club_id end; v_by := 'schaetzfrage';
      else
        rh := public._cl_budget(t.cl_id, m.home_club_id); ra := public._cl_budget(t.cl_id, m.away_club_id);
        select period_id into v_period from public.champions_leagues where id = t.cl_id;
        mh := public._missed_in_period(v_period, m.home_club_id); ma := public._missed_in_period(v_period, m.away_club_id);
        if rh <> ra then
          v_win := case when rh > ra then m.home_club_id else m.away_club_id end; v_by := 'restchancen';
        elsif sh.updated_at is distinct from sa.updated_at and sh.club_id is not null and sa.club_id is not null then
          v_win := case when sh.updated_at < sa.updated_at then m.home_club_id else m.away_club_id end; v_by := 'abgabezeit';
        elsif mh <> ma then
          v_win := case when mh < ma then m.home_club_id else m.away_club_id end; v_by := 'aktivitaet';
        else
          v_win := case when random() < 0.5 then m.home_club_id else m.away_club_id end; v_by := 'los';
        end if;
      end if;
    end if;
  end if;
  update public.cl_ties set winner_club_id = v_win, decided_by = v_by where id = p_tie;
end $$;

-- ---------- Auswertung einer Runde ----------
create or replace function public._cl_evaluate_round(p_round uuid)
returns int language plpgsql security definer set search_path = public as $$
declare r record; m record; c record; sh record; sa record; v_n int := 0; t record; v_loser uuid;
begin
  select * into r from public.cl_rounds where id = p_round for update;
  if r.id is null then raise exception 'CL-Runde nicht gefunden'; end if;
  if r.evaluated_at is not null then raise exception 'Die Runde ist schon ausgewertet'; end if;
  if r.drawn_at is null then raise exception 'Die Runde ist noch nicht ausgelost'; end if;
  if now() < r.deadline then raise exception 'Der Abgabeschluss ist noch nicht erreicht'; end if;
  for m in select * from public.cl_matches where round_id = p_round order by id loop
    for c in select x.club_id from (values (m.home_club_id), (m.away_club_id)) x(club_id)
               join public.clubs cl on cl.id = x.club_id and cl.is_ai loop
      perform public._cl_ai(m.id, c.club_id);
    end loop;
    select * into sh from public.cl_submissions where match_id = m.id and club_id = m.home_club_id;
    select * into sa from public.cl_submissions where match_id = m.id and club_id = m.away_club_id;
    update public.cl_matches set home_goals = coalesce(sh.chances, 0), away_goals = coalesce(sa.chances, 0),
           home_missed = sh.club_id is null, away_missed = sa.club_id is null where id = m.id;
    if r.leg is distinct from 1 then
      perform public._cl_decide_tie(m.tie_id, m.id);
      select * into t from public.cl_ties where id = m.tie_id;
      v_loser := case when t.winner_club_id = t.club_a then t.club_b else t.club_a end;
      update public.cl_clubs set out_round = r.number where cl_id = r.cl_id and club_id = v_loser;
    end if;
    v_n := v_n + 1;
  end loop;
  update public.cl_rounds set evaluated_at = now() where id = p_round;
  if r.number in (2, 4) then
    perform public._cl_draw_next(r.cl_id, r.number);
  elsif r.number = 5 then
    update public.champions_leagues set status = 'beendet',
           winner_club_id = (select winner_club_id from public.cl_ties where cl_id = r.cl_id and stage = 'finale')
     where id = r.cl_id;
  end if;
  perform public._log('cl_auswertung', format('Champions League: %s ausgewertet', r.name), null, jsonb_build_object('round_id', p_round));
  return v_n;
end $$;

-- ---------- Prämie: zum Start der nächsten Spielzeit ins Ligabudget ----------
create or replace function public._cl_payout(p_prev uuid, p_period uuid)
returns int language plpgsql security definer set search_path = public as $$
declare v_cl record; v_fin uuid; v_season uuid; v_n int := 0; x record;
begin
  select * into v_cl from public.champions_leagues where period_id = p_prev and status = 'beendet';
  if v_cl.id is null or v_cl.winner_club_id is null then return 0; end if;
  select case when t.club_a = v_cl.winner_club_id then t.club_b else t.club_a end into v_fin
    from public.cl_ties t where t.cl_id = v_cl.id and t.stage = 'finale';
  for x in select * from (values (v_cl.winner_club_id, 3, 'Champions-League-Sieg'), (v_fin, 1, 'Champions-League-Finale')) z(club_id, amount, reason) loop
    v_season := public._club_season_in(p_period, x.club_id);
    if v_season is not null and not exists (select 1 from public.budget_ledger where season_id = v_season and club_id = x.club_id and reason = x.reason) then
      insert into public.budget_ledger (season_id, club_id, kind, amount, reason) values (v_season, x.club_id, 'bonus', x.amount, x.reason);
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
end $$;

-- ---------- Verwaltung ----------
create or replace function public.admin_cl_draw()
returns void language plpgsql security definer set search_path = public as $$
declare v_cl uuid := public._cl_open();
begin
  perform public._require_admin();
  if v_cl is null then raise exception 'Keine Champions League in der Qualifikation'; end if;
  perform public._cl_draw_qf(v_cl);
end $$;

create or replace function public.admin_cl_evaluate(p_round uuid)
returns int language plpgsql security definer set search_path = public as $$
begin
  perform public._require_admin();
  return public._cl_evaluate_round(p_round);
end $$;

create or replace function public.admin_move_cl_round(p_round uuid, p_deadline timestamptz)
returns void language plpgsql security definer set search_path = public as $$
declare r record;
begin
  perform public._require_admin();
  select * into r from public.cl_rounds where id = p_round;
  if r.id is null then raise exception 'CL-Runde nicht gefunden'; end if;
  if r.evaluated_at is not null then raise exception 'Die Runde ist schon ausgewertet'; end if;
  if exists (select 1 from public.cl_rounds x where x.cl_id = r.cl_id and
             ((x.number < r.number and x.deadline >= p_deadline) or (x.number > r.number and x.deadline <= p_deadline))) then
    raise exception 'Die Reihenfolge der CL-Runden muss erhalten bleiben';
  end if;
  update public.cl_rounds set deadline = p_deadline where id = p_round;
  perform public._log('cl_runde_verschoben', format('Champions League: %s verschoben', r.name),
    jsonb_build_object('round_id', p_round, 'deadline', r.deadline), jsonb_build_object('round_id', p_round, 'deadline', p_deadline));
end $$;

-- ---------- Zeitsteuerung: Auslosung 3 Tage vor dem Viertelfinale, Auswertung um 20 Uhr ----------
create or replace function public._cron_cl(p_force boolean default false)
returns int language plpgsql security definer set search_path = public as $$
declare d record; v_n int := 0;
begin
  for d in select c.id from public.champions_leagues c join public.cl_rounds r on r.cl_id = c.id and r.number = 1
            where c.status = 'qualifikation' and now() >= r.deadline - interval '3 days' loop
    begin
      perform public._cl_draw_qf(d.id);
    exception when others then
      raise warning 'Automatische CL-Auslosung von % fehlgeschlagen: %', d.id, sqlerrm;
    end;
  end loop;
  if not p_force and extract(hour from now() at time zone 'Europe/Berlin') <> 20 then return 0; end if;
  for d in select r.id from public.cl_rounds r join public.champions_leagues c on c.id = r.cl_id
            where c.status = 'laufend' and r.evaluated_at is null and r.drawn_at is not null and r.deadline <= now()
            order by r.deadline loop
    begin
      perform public._cl_evaluate_round(d.id);
      v_n := v_n + 1;
    exception when others then
      raise warning 'Automatische CL-Auswertung von % fehlgeschlagen: %', d.id, sqlerrm;
    end;
  end loop;
  return v_n;
end $$;

do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'chancenliga_cl';
    perform cron.schedule('chancenliga_cl', '7 18,19 * * *', 'select public._cron_cl()');
  end if;
end $$;

-- ---------- Für die Seite ----------
-- Überblick: Runden, Paarungen, Ergebnisse. Abgaben erscheinen nur als Ergebnis nach der Auswertung.
create or replace function public.cl_overview(p_cl uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_cl uuid := coalesce(p_cl, (select id from public.champions_leagues order by created_at desc limit 1));
begin
  if auth.uid() is null or v_cl is null then return null; end if;
  return jsonb_build_object(
    'cl', (select jsonb_build_object('id', c.id, 'status', c.status, 'budget', c.budget, 'winner_club_id', c.winner_club_id,
             'period', (select name from public.periods where id = c.period_id)) from public.champions_leagues c where c.id = v_cl),
    'clubs', (select jsonb_agg(jsonb_build_object('club_id', x.club_id, 'pot', x.pot, 'source', x.source, 'international', k.international,
               'out_round', x.out_round) order by x.pot, k.name)
                from public.cl_clubs x join public.clubs k on k.id = x.club_id where x.cl_id = v_cl and not x.withdrawn),
    'rounds', (select jsonb_agg(jsonb_build_object('id', r.id, 'number', r.number, 'name', r.name, 'stage', r.stage, 'leg', r.leg,
                'deadline', r.deadline, 'drawn', r.drawn_at is not null, 'evaluated', r.evaluated_at is not null,
                'matches', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'tie_id', m.tie_id, 'home', m.home_club_id, 'away', m.away_club_id,
                              'home_goals', case when r.evaluated_at is not null then m.home_goals end,
                              'away_goals', case when r.evaluated_at is not null then m.away_goals end,
                              'home_missed', m.home_missed and r.evaluated_at is not null, 'away_missed', m.away_missed and r.evaluated_at is not null) order by m.id), '[]')
                              from public.cl_matches m where m.round_id = r.id)) order by r.number)
                 from public.cl_rounds r where r.cl_id = v_cl),
    'ties', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'stage', t.stage, 'a', t.club_a, 'b', t.club_b, 'pen_a', t.pen_a, 'pen_b', t.pen_b,
               'guess_target', t.guess_target, 'decided_by', t.decided_by, 'winner', t.winner_club_id)), '[]')
               from public.cl_ties t where t.cl_id = v_cl));
end $$;

-- Für den eigenen Verein: Budget, nächstes Spiel, eigene Abgabe, Hinspiel-Ergebnis
create or replace function public.my_cl(p_club uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_club uuid := public._resolve_club(p_club); v_cl uuid; x record; m record; s record; h record;
begin
  select c.id into v_cl from public.champions_leagues c join public.cl_clubs k on k.cl_id = c.id and k.club_id = v_club and not k.withdrawn
   where c.status in ('qualifikation', 'laufend') order by c.created_at desc limit 1;
  if v_cl is null then return null; end if;
  select * into x from public.cl_clubs where cl_id = v_cl and club_id = v_club;
  select cm.*, r.name, r.leg, r.stage, r.deadline, r.number into m
    from public.cl_matches cm join public.cl_rounds r on r.id = cm.round_id
   where r.cl_id = v_cl and r.evaluated_at is null and v_club in (cm.home_club_id, cm.away_club_id)
   order by r.number limit 1;
  if m.id is not null then
    select * into s from public.cl_submissions where match_id = m.id and club_id = v_club;
    select hm.home_club_id, hm.home_goals, hm.away_goals into h from public.cl_matches hm join public.cl_rounds hr on hr.id = hm.round_id
     where hm.tie_id = m.tie_id and hm.id <> m.id and hr.evaluated_at is not null;
  end if;
  return jsonb_build_object('cl_id', v_cl, 'club_id', v_club, 'budget', public._cl_budget(v_cl, v_club), 'start_budget', x.budget,
    'out_round', x.out_round, 'pot', x.pot,
    'next', case when m.id is null then null else jsonb_build_object('match_id', m.id, 'round', m.name, 'stage', m.stage, 'leg', m.leg,
       'deadline', m.deadline, 'home', m.home_club_id = v_club,
       'opponent', case when m.home_club_id = v_club then m.away_club_id else m.home_club_id end,
       'penalties', m.leg is distinct from 1,
       'first_leg', case when h.home_club_id is null then null
                         else jsonb_build_object('own', case when h.home_club_id = v_club then h.home_goals else h.away_goals end,
                                                 'opp', case when h.home_club_id = v_club then h.away_goals else h.home_goals end) end,
       'mine', case when s.club_id is null then null
                    else jsonb_build_object('chances', s.chances, 'shots', s.shots, 'dives', s.dives, 'guess', s.guess) end) end);
end $$;

-- ---------- Spielzeit starten: zusätzlich CL-Termine und die CL-Prämie der Vorsaison ----------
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
  perform public._cl_schedule(public._cl_create(v_period));
  perform public._cl_payout(v_prev, v_period);
  perform public._log('spielzeit_gestartet', format('Spielzeit „%s“ gestartet', (select name from public.periods where id = v_period)),
    null, jsonb_build_object('period_id', v_period, 'ligen', v_n));
  return v_n;
end $$;

-- ---------- Rechte ----------
revoke all on function public._cl_budget(uuid, uuid), public._cl_round_name(int), public._cl_schedule(uuid),
  public._cl_tie(uuid, text, uuid, uuid, uuid, uuid), public._cl_draw_qf(uuid), public._cl_draw_next(uuid, int),
  public._cl_ai(uuid, uuid), public._cl_decide_tie(uuid, uuid), public._cl_evaluate_round(uuid), public._cl_payout(uuid, uuid),
  public._cron_cl(boolean) from public, anon, authenticated;
revoke all on function public.cl_submit(uuid, uuid, int, text, text, numeric), public.admin_cl_draw(), public.admin_cl_evaluate(uuid),
  public.admin_move_cl_round(uuid, timestamptz), public.cl_overview(uuid), public.my_cl(uuid) from public, anon;
grant execute on function public.cl_submit(uuid, uuid, int, text, text, numeric), public.admin_cl_draw(), public.admin_cl_evaluate(uuid),
  public.admin_move_cl_round(uuid, timestamptz), public.cl_overview(uuid), public.my_cl(uuid) to authenticated;
