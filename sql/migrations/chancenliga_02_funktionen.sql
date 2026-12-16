-- =====================================================================
-- Chancenliga – Schritt 2: Spielregeln als Datenbank-Funktionen
-- Grundlage: Regelwerk Version 1.1 + Klarstellung vom 07.12.2026
--   (Admin-Korrektur wird abgelehnt, wenn ein Budget negativ würde)
-- Voraussetzung: Schritt 1 (chancenliga_01_schema.sql) ist eingespielt.
-- Ausführen: Supabase > SQL Editor > New query > komplett einfügen > Run
--
-- Festlegungen, die das Regelwerk offen lässt:
-- * Wird eine geplante Abgabe durch einen Strafabzug auf 0 reduziert,
--   bleibt sie als gültige 0-Abgabe stehen (der Manager hatte ja
--   abgegeben und kann bis zur Deadline nachbessern).
-- * Eine Ergebniskorrektur ändert nur Chancen, Tore und Budget.
--   Strafen und der Versäumnis-Zähler bleiben unverändert.
-- * Abgaben sind nur möglich, solange die Saison läuft.
-- * Bonus: Alle Vereine auf Rang 1 erhalten +3, Rang 2 erhält +1.
--   Teilen sich zwei Vereine Rang 1, gibt es keinen Rang 2.
-- =====================================================================

-- ---------- 1. Interne Helfer ----------------------------------------

create or replace function public._require_admin()
returns void language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'Nur für Administratoren';
  end if;
end $$;

create or replace function public._system_on()
returns void language sql security definer set search_path = public as $$
  select set_config('app.system', 'on', true);
$$;

create or replace function public._log(p_action text, p_reason text, p_old jsonb, p_new jsonb)
returns void language sql security definer set search_path = public as $$
  insert into public.change_log (user_id, action, reason, old_values, new_values)
  values (auth.uid(), p_action, p_reason, p_old, p_new);
$$;

-- Verein des Aufrufers bestimmen; Administrator darf für jeden Verein handeln
create or replace function public._resolve_club(p_club uuid)
returns uuid language plpgsql stable security definer set search_path = public as $$
declare v_club uuid;
begin
  if auth.uid() is null then
    raise exception 'Bitte zuerst anmelden';
  end if;
  if p_club is null then
    select id into v_club from public.clubs where manager_id = auth.uid();
    if v_club is null then
      raise exception 'Dir ist kein Verein zugeordnet';
    end if;
    return v_club;
  end if;
  if public.is_admin()
     or exists (select 1 from public.clubs where id = p_club and manager_id = auth.uid()) then
    return p_club;
  end if;
  raise exception 'Keine Berechtigung für diesen Verein';
end $$;

-- Strafabzug bei versäumter Abgabe (Abschnitt 7 + Klarstellung):
-- bis zu 2 Chancen, zuerst von den zeitlich spätesten Reservierungen,
-- danach vom freien Budget, nie unter 0.
create or replace function public._apply_penalty(p_season uuid, p_club uuid, p_match uuid, p_matchday uuid, p_number int)
returns int language plpgsql security definer set search_path = public as $$
declare
  v_total int; v_pen int; v_rest int; v_take int; r record;
begin
  select coalesce(sum(amount), 0) into v_total
    from public.budget_ledger where season_id = p_season and club_id = p_club;
  v_pen := least(2, greatest(v_total, 0));
  if v_pen = 0 then
    perform public._log('strafe', format('Versäumte Abgabe Spieltag %s: kein Budget mehr vorhanden', p_number),
                        null, jsonb_build_object('club_id', p_club, 'abzug', 0));
    return 0;
  end if;

  insert into public.budget_ledger (season_id, club_id, match_id, kind, amount, reason, created_by)
  values (p_season, p_club, p_match, 'strafe', -v_pen,
          format('Versäumte Abgabe Spieltag %s', p_number), auth.uid());

  v_rest := v_pen;
  for r in
    select s.id, s.chances, d.number
      from public.submissions s
      join public.matches m   on m.id = s.match_id
      join public.matchdays d on d.id = m.matchday_id
     where d.season_id = p_season and d.evaluated_at is null and d.id <> p_matchday
       and s.club_id = p_club and s.chances > 0
     order by d.deadline desc, d.number desc
  loop
    v_take := least(v_rest, r.chances);
    update public.submissions set chances = chances - v_take, updated_at = now() where id = r.id;
    perform public._log('strafe_reservierung',
      format('Strafabzug für Spieltag %s von der Abgabe für Spieltag %s', p_number, r.number),
      jsonb_build_object('submission_id', r.id, 'chances', r.chances),
      jsonb_build_object('submission_id', r.id, 'chances', r.chances - v_take));
    v_rest := v_rest - v_take;
    exit when v_rest = 0;
  end loop;
  return v_pen;
end $$;

-- Verein wird inaktiv (Abschnitt 8): künftige manuelle Abgaben werden
-- entfernt, ihre Reservierungen sind damit frei. Die Automatik setzt
-- bei jeder Auswertung bis zu 2 Chancen ein.
create or replace function public._set_inactive(p_season uuid, p_club uuid, p_matchday uuid, p_number int)
returns void language plpgsql security definer set search_path = public as $$
declare v_removed jsonb;
begin
  update public.season_clubs set is_inactive = true, reentry_requested = false
   where season_id = p_season and club_id = p_club;

  with del as (
    delete from public.submissions s
     using public.matches m, public.matchdays d
     where m.id = s.match_id and d.id = m.matchday_id
       and d.season_id = p_season and d.evaluated_at is null and d.id <> p_matchday
       and s.club_id = p_club
    returning s.match_id, s.chances
  )
  select coalesce(jsonb_agg(jsonb_build_object('match_id', match_id, 'chances', chances)), '[]'::jsonb)
    into v_removed from del;

  perform public._log('inaktiv',
    format('Vierte versäumte Abgabe in Folge (Spieltag %s): Verein inaktiv, Automatik aktiv', p_number),
    jsonb_build_object('club_id', p_club, 'entfernte_abgaben', v_removed),
    jsonb_build_object('club_id', p_club, 'is_inactive', true));
end $$;

-- ---------- 2. Saison, Teilnehmer, Spielplan (Administrator) ---------

create or replace function public.admin_create_season(p_name text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  perform public._require_admin();
  insert into public.seasons (name) values (p_name) returning id into v_id;
  perform public._log('saison_angelegt', 'Neue Saison', null, jsonb_build_object('season_id', v_id, 'name', p_name));
  return v_id;
end $$;

create or replace function public.admin_assign_manager(p_club uuid, p_user uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_old uuid;
begin
  perform public._require_admin();
  select manager_id into v_old from public.clubs where id = p_club;
  if not found then raise exception 'Verein nicht gefunden'; end if;
  update public.clubs set manager_id = p_user where id = p_club;
  perform public._log('manager_zugeordnet', 'Manager zugeordnet',
    jsonb_build_object('club_id', p_club, 'manager_id', v_old),
    jsonb_build_object('club_id', p_club, 'manager_id', p_user));
end $$;

create or replace function public.admin_add_club_to_season(p_season uuid, p_club uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public._require_admin();
  insert into public.season_clubs (season_id, club_id) values (p_season, p_club);
  perform public._log('teilnehmer_hinzugefuegt', 'Verein zur Saison hinzugefügt', null,
    jsonb_build_object('season_id', p_season, 'club_id', p_club));
end $$;

create or replace function public.admin_remove_club_from_season(p_season uuid, p_club uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public._require_admin();
  delete from public.season_clubs where season_id = p_season and club_id = p_club;
  if not found then raise exception 'Verein nimmt an dieser Saison nicht teil'; end if;
  perform public._log('teilnehmer_entfernt', 'Verein aus der Saison entfernt',
    jsonb_build_object('season_id', p_season, 'club_id', p_club), null);
end $$;

-- Spielplan nach dem Kreisverfahren. Hinrunde, dann Rückrunde mit
-- getauschtem Heimrecht. Bei ungerader Zahl ein spielfreier Verein
-- pro Spieltag (jeder Verein gleich oft). Deadlines an höchstens zwei
-- festen Wochentagen (ISO: 1 = Montag … 7 = Sonntag) zur festen Uhrzeit.
create or replace function public.admin_generate_schedule(
  p_season uuid, p_start date, p_weekdays int[], p_time time default '20:00')
returns int language plpgsql security definer set search_path = public as $$
declare
  v_status text; v_n int; v_m int; v_rounds int;
  v_arr uuid[]; v_tmp uuid[]; v_a uuid; v_b uuid; v_home uuid; v_away uuid;
  v_date date := p_start; v_deadlines timestamptz[] := '{}';
  v_md uuid; v_rueck uuid; r int; i int; k int;
begin
  perform public._require_admin();
  select status into v_status from public.seasons where id = p_season;
  if v_status is null then raise exception 'Saison nicht gefunden'; end if;
  if v_status <> 'planung' then raise exception 'Der Spielplan kann nur vor Saisonstart erstellt werden'; end if;
  if exists (select 1 from public.matchdays where season_id = p_season) then
    raise exception 'Für diese Saison gibt es bereits einen Spielplan';
  end if;
  if p_weekdays is null or cardinality(p_weekdays) not between 1 and 2
     or (select count(distinct x) from unnest(p_weekdays) x) <> cardinality(p_weekdays)
     or exists (select 1 from unnest(p_weekdays) x where x not between 1 and 7) then
    raise exception 'Bitte ein oder zwei verschiedene Wochentage angeben (1 = Montag … 7 = Sonntag)';
  end if;

  select array_agg(club_id order by random()) into v_arr
    from public.season_clubs where season_id = p_season;
  v_n := coalesce(cardinality(v_arr), 0);
  if v_n not between 4 and 16 then
    raise exception 'Eine Saison braucht 4 bis 16 Vereine (aktuell %)', v_n;
  end if;
  if v_n % 2 = 1 then v_arr := v_arr || null::uuid; end if;   -- Platzhalter = spielfrei
  v_m := cardinality(v_arr);
  v_rounds := v_m - 1;

  -- Deadlines für alle Spieltage bestimmen
  while cardinality(v_deadlines) < 2 * v_rounds loop
    if extract(isodow from v_date)::int = any (p_weekdays) then
      v_deadlines := v_deadlines || ((v_date + p_time) at time zone 'Europe/Berlin');
    end if;
    v_date := v_date + 1;
  end loop;

  for r in 0 .. v_rounds - 1 loop
    insert into public.matchdays (season_id, number, round, deadline)
    values (p_season, r + 1, 'hin', v_deadlines[r + 1]) returning id into v_md;
    insert into public.matchdays (season_id, number, round, deadline)
    values (p_season, r + 1 + v_rounds, 'rueck', v_deadlines[r + 1 + v_rounds]) returning id into v_rueck;

    for i in 0 .. v_m / 2 - 1 loop
      v_a := v_arr[i + 1];
      v_b := v_arr[v_m - i];
      continue when v_a is null or v_b is null;
      if (r + i) % 2 = 0 then v_home := v_a; v_away := v_b; else v_home := v_b; v_away := v_a; end if;
      insert into public.matches (matchday_id, home_club_id, away_club_id) values (v_md, v_home, v_away);
      insert into public.matches (matchday_id, home_club_id, away_club_id) values (v_rueck, v_away, v_home);
    end loop;

    -- Rotation: erster Platz bleibt, die anderen rücken weiter
    v_tmp := array[v_arr[1], v_arr[v_m]];
    for k in 2 .. v_m - 1 loop
      v_tmp := v_tmp || v_arr[k];
    end loop;
    v_arr := v_tmp;
  end loop;

  perform public._log('spielplan_erstellt', 'Spielplan automatisch erstellt', null,
    jsonb_build_object('season_id', p_season, 'spieltage', 2 * v_rounds, 'erste_deadline', v_deadlines[1]));
  return 2 * v_rounds;
end $$;

-- ---------- 3. Tabelle (Abschnitt 6) ----------------------------------

create or replace function public.league_table(p_season uuid)
returns table (
  rank int, club_id uuid, short_name text, name text,
  played int, won int, drawn int, lost int,
  goals_for int, goals_against int, goal_diff int, points int, is_inactive boolean)
language sql stable security definer set search_path = public as $$
  with sc as (
    select club_id, is_inactive from public.season_clubs where season_id = p_season
  ),
  games as (
    select m.home_club_id as club, m.away_club_id as opp, m.home_goals as gf, m.away_goals as ga
      from public.matches m join public.matchdays d on d.id = m.matchday_id
     where d.season_id = p_season and d.evaluated_at is not null
    union all
    select m.away_club_id, m.home_club_id, m.away_goals, m.home_goals
      from public.matches m join public.matchdays d on d.id = m.matchday_id
     where d.season_id = p_season and d.evaluated_at is not null
  ),
  base as (
    select sc.club_id, sc.is_inactive,
           count(g.club)::int                                   as played,
           (count(g.club) filter (where g.gf > g.ga))::int       as won,
           (count(g.club) filter (where g.gf = g.ga))::int       as drawn,
           (count(g.club) filter (where g.gf < g.ga))::int       as lost,
           coalesce(sum(g.gf), 0)::int                           as gf,
           coalesce(sum(g.ga), 0)::int                           as ga,
           coalesce(sum(case when g.gf > g.ga then 3 when g.gf = g.ga then 1 else 0 end), 0)::int as pts,
           coalesce(max(g.gf - g.ga) filter (where g.gf > g.ga), 0) as max_win,
           coalesce(max(g.ga - g.gf) filter (where g.ga > g.gf), 0) as max_loss
      from sc left join games g on g.club = sc.club_id
     group by sc.club_id, sc.is_inactive
  ),
  -- Direkter Vergleich: Mini-Tabelle nur gegen Vereine mit gleichen
  -- Punkten, gleicher Tordifferenz und gleich vielen Siegen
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

-- ---------- 4. Saisonstart und -ende (Administrator) ------------------

create or replace function public.admin_start_season(p_season uuid, p_previous_season uuid default null)
returns void language plpgsql security definer set search_path = public as $$
declare v_status text; v_n int; v_prev_status text; r record;
begin
  perform public._require_admin();
  select status into v_status from public.seasons where id = p_season for update;
  if v_status is null then raise exception 'Saison nicht gefunden'; end if;
  if v_status <> 'planung' then raise exception 'Die Saison wurde bereits gestartet'; end if;
  select count(*) into v_n from public.season_clubs where season_id = p_season;
  if v_n not between 4 and 16 then raise exception 'Eine Saison braucht 4 bis 16 Vereine (aktuell %)', v_n; end if;
  if not exists (select 1 from public.matchdays where season_id = p_season) then
    raise exception 'Bitte zuerst den Spielplan erstellen';
  end if;

  -- Bonuschancen aus der Vorsaison (Abschnitt 10)
  if p_previous_season is not null then
    select status into v_prev_status from public.seasons where id = p_previous_season;
    if v_prev_status is distinct from 'beendet' then
      raise exception 'Die Vorsaison ist noch nicht beendet';
    end if;
    update public.season_clubs sc
       set bonus_chances = case t.rank when 1 then 3 when 2 then 1 else 0 end
      from public.league_table(p_previous_season) t
     where sc.season_id = p_season and sc.club_id = t.club_id;
  end if;

  for r in select club_id, bonus_chances from public.season_clubs where season_id = p_season loop
    insert into public.budget_ledger (season_id, club_id, kind, amount, reason, created_by)
    values (p_season, r.club_id, 'start', (v_n - 1) * 5,
            format('Startbudget: %s Gegner × 5 Chancen', v_n - 1), auth.uid());
    if r.bonus_chances > 0 then
      insert into public.budget_ledger (season_id, club_id, kind, amount, reason, created_by)
      values (p_season, r.club_id, 'bonus', r.bonus_chances, 'Bonus aus der Vorsaison', auth.uid());
    end if;
  end loop;

  update public.seasons set status = 'laufend', start_at = now() where id = p_season;
  perform public._log('saison_gestartet', 'Saison freigegeben',
    jsonb_build_object('season_id', p_season, 'status', 'planung'),
    jsonb_build_object('season_id', p_season, 'status', 'laufend', 'vereine', v_n));
end $$;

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
  perform public._log('saison_beendet', 'Saison abgeschlossen, Restchancen verfallen',
    jsonb_build_object('season_id', p_season, 'status', 'laufend'),
    jsonb_build_object('season_id', p_season, 'status', 'beendet'));
end $$;

-- ---------- 5. Chancenabgabe (Manager, Abschnitt 4) -------------------

create or replace function public.submit_chances(p_match uuid, p_chances int, p_club uuid default null)
returns int language plpgsql security definer set search_path = public as $$
declare
  v_club uuid; v_m public.matches%rowtype; v_d public.matchdays%rowtype;
  v_status text; v_sc public.season_clubs%rowtype; v_old int; v_avail int;
begin
  if p_chances is null then raise exception 'Bitte eine ganze Zahl von 0 aufwärts eingeben'; end if;
  if p_chances < 0 then raise exception 'Negative Chancen sind nicht erlaubt'; end if;
  v_club := public._resolve_club(p_club);

  select * into v_m from public.matches where id = p_match;
  if not found then raise exception 'Spiel nicht gefunden'; end if;
  if v_club not in (v_m.home_club_id, v_m.away_club_id) then
    raise exception 'Dieser Verein spielt nicht in diesem Spiel';
  end if;
  select * into v_d from public.matchdays where id = v_m.matchday_id;
  select status into v_status from public.seasons where id = v_d.season_id;
  if v_status <> 'laufend' then raise exception 'Die Saison läuft nicht'; end if;

  -- Sperre pro Verein: verhindert gleichzeitige Buchungen
  select * into v_sc from public.season_clubs
   where season_id = v_d.season_id and club_id = v_club for update;
  if v_sc.is_inactive then
    raise exception 'Der Verein ist inaktiv, die Automatik setzt die Chancen. Bitte Wiedereinstieg beantragen.';
  end if;
  if v_d.evaluated_at is not null or now() >= v_d.deadline then
    raise exception 'Abgabeschluss überschritten';
  end if;
  if v_d.deadline > now() + interval '21 days' then
    raise exception 'Abgaben sind höchstens drei Wochen im Voraus möglich';
  end if;

  select chances into v_old from public.submissions where match_id = p_match and club_id = v_club;
  v_avail := public._budget_available(v_d.season_id, v_club) + coalesce(v_old, 0);
  if p_chances > v_avail then
    raise exception 'Nicht genug Chancen: verfügbar sind %', v_avail;
  end if;

  insert into public.submissions (match_id, club_id, chances, source)
  values (p_match, v_club, p_chances,
          case when v_club in (select public.my_club_ids()) then 'manager' else 'admin' end)
  on conflict (match_id, club_id)
  do update set chances = excluded.chances, source = excluded.source;

  return public._budget_available(v_d.season_id, v_club);
end $$;

create or replace function public.delete_submission(p_match uuid, p_club uuid default null)
returns int language plpgsql security definer set search_path = public as $$
declare v_club uuid; v_m public.matches%rowtype; v_d public.matchdays%rowtype; v_sc public.season_clubs%rowtype;
begin
  v_club := public._resolve_club(p_club);
  select * into v_m from public.matches where id = p_match;
  if not found then raise exception 'Spiel nicht gefunden'; end if;
  select * into v_d from public.matchdays where id = v_m.matchday_id;
  select * into v_sc from public.season_clubs
   where season_id = v_d.season_id and club_id = v_club for update;
  if v_sc.is_inactive then
    raise exception 'Der Verein ist inaktiv, die Automatik setzt die Chancen. Bitte Wiedereinstieg beantragen.';
  end if;
  if v_d.evaluated_at is not null or now() >= v_d.deadline then
    raise exception 'Abgabeschluss überschritten';
  end if;
  delete from public.submissions where match_id = p_match and club_id = v_club;
  if not found then raise exception 'Für dieses Spiel gibt es keine Abgabe'; end if;
  return public._budget_available(v_d.season_id, v_club);
end $$;

-- ---------- 6. Auswertung (Administrator, Abschnitte 6–8) -------------

create or replace function public.admin_evaluate_matchday(p_matchday uuid)
returns text language plpgsql security definer set search_path = public as $$
declare
  v_d public.matchdays%rowtype; v_status text; v_m record; v_side int;
  v_club uuid; v_sc public.season_clubs%rowtype; v_chances int; v_avail int;
  v_goals int[]; v_missed boolean[]; v_streak int;
begin
  perform public._require_admin();

  -- Zeilensperre: ein zweiter, gleichzeitiger Aufruf wartet hier und
  -- sieht danach „bereits ausgewertet"
  select * into v_d from public.matchdays where id = p_matchday for update;
  if not found then raise exception 'Spieltag nicht gefunden'; end if;
  if v_d.evaluated_at is not null then
    return format('Spieltag %s wurde bereits ausgewertet', v_d.number);
  end if;
  select status into v_status from public.seasons where id = v_d.season_id;
  if v_status <> 'laufend' then raise exception 'Die Saison läuft nicht'; end if;
  if now() < v_d.deadline then raise exception 'Der Abgabeschluss ist noch nicht erreicht'; end if;

  perform public._system_on();
  perform 1 from public.season_clubs where season_id = v_d.season_id order by club_id for update;

  for v_m in select * from public.matches where matchday_id = p_matchday order by id loop
    v_goals := array[0, 0]; v_missed := array[false, false];
    for v_side in 1 .. 2 loop
      v_club := case v_side when 1 then v_m.home_club_id else v_m.away_club_id end;
      select * into v_sc from public.season_clubs where season_id = v_d.season_id and club_id = v_club;

      if v_sc.is_inactive then
        -- Automatik: bis zu 2 Chancen, nur was vorhanden ist
        delete from public.submissions where match_id = v_m.id and club_id = v_club;
        v_avail := greatest(public._budget_available(v_d.season_id, v_club), 0);
        v_chances := least(2, v_avail);
        insert into public.submissions (match_id, club_id, chances, source)
        values (v_m.id, v_club, v_chances, 'auto');
        v_goals[v_side] := v_chances;
      else
        select chances into v_chances from public.submissions where match_id = v_m.id and club_id = v_club;
        if found then
          v_goals[v_side] := v_chances;
          update public.season_clubs set miss_streak = 0
           where season_id = v_d.season_id and club_id = v_club;
        else
          v_missed[v_side] := true;
          perform public._apply_penalty(v_d.season_id, v_club, v_m.id, v_d.id, v_d.number);
          update public.season_clubs set miss_streak = miss_streak + 1
           where season_id = v_d.season_id and club_id = v_club
          returning miss_streak into v_streak;
          if v_streak >= 4 then
            perform public._set_inactive(v_d.season_id, v_club, v_d.id, v_d.number);
          end if;
        end if;
      end if;
    end loop;

    update public.matches
       set home_goals = v_goals[1], away_goals = v_goals[2],
           home_missed = v_missed[1], away_missed = v_missed[2]
     where id = v_m.id;
  end loop;

  -- Verbrauch buchen; danach zählen diese Abgaben nicht mehr als Reservierung
  insert into public.budget_ledger (season_id, club_id, match_id, kind, amount, reason, created_by)
  select v_d.season_id, s.club_id, s.match_id, 'verbrauch', -s.chances,
         format('Spieltag %s: eingesetzte Chancen', v_d.number), auth.uid()
    from public.submissions s
    join public.matches m on m.id = s.match_id
   where m.matchday_id = p_matchday and s.chances > 0;

  update public.matchdays set evaluated_at = now() where id = p_matchday;
  perform public._log('spieltag_ausgewertet', format('Spieltag %s ausgewertet', v_d.number), null,
    jsonb_build_object('matchday_id', p_matchday, 'number', v_d.number));
  return format('Spieltag %s ausgewertet', v_d.number);
end $$;

-- ---------- 7. Administration (Abschnitt 9) ---------------------------

-- Ergebniskorrektur: setzt die eingesetzten Chancen neu, das Budget
-- gleicht sich um die Differenz an. Würde ein Budget negativ, wird die
-- Korrektur komplett abgelehnt.
create or replace function public.admin_correct_result(
  p_match uuid, p_home_chances int, p_away_chances int, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_m public.matches%rowtype; v_d public.matchdays%rowtype;
  v_side int; v_club uuid; v_new int; v_old int; v_delta int; v_avail int; v_short text;
begin
  perform public._require_admin();
  if coalesce(trim(p_reason), '') = '' then raise exception 'Bitte einen Grund angeben'; end if;
  if p_home_chances is null or p_away_chances is null or p_home_chances < 0 or p_away_chances < 0 then
    raise exception 'Bitte ganze Zahlen von 0 aufwärts eingeben';
  end if;
  select * into v_m from public.matches where id = p_match for update;
  if not found then raise exception 'Spiel nicht gefunden'; end if;
  select * into v_d from public.matchdays where id = v_m.matchday_id;
  if v_d.evaluated_at is null then
    raise exception 'Nur ausgewertete Spiele können korrigiert werden';
  end if;

  perform public._system_on();
  perform 1 from public.season_clubs
   where season_id = v_d.season_id and club_id in (v_m.home_club_id, v_m.away_club_id)
   order by club_id for update;

  for v_side in 1 .. 2 loop
    v_club := case v_side when 1 then v_m.home_club_id else v_m.away_club_id end;
    v_new  := case v_side when 1 then p_home_chances else p_away_chances end;
    select coalesce((select chances from public.submissions where match_id = p_match and club_id = v_club), 0)
      into v_old;
    v_delta := v_new - v_old;
    continue when v_delta = 0;

    insert into public.budget_ledger (season_id, club_id, match_id, kind, amount, reason, created_by)
    values (v_d.season_id, v_club, p_match, 'korrektur', -v_delta,
            format('Ergebniskorrektur: %s', p_reason), auth.uid());
    insert into public.submissions (match_id, club_id, chances, source)
    values (p_match, v_club, v_new, 'admin')
    on conflict (match_id, club_id) do update set chances = excluded.chances, source = 'admin', updated_at = now();

    v_avail := public._budget_available(v_d.season_id, v_club);
    if v_avail < 0 then
      select short_name into v_short from public.clubs where id = v_club;
      raise exception 'Korrektur abgelehnt: Das Budget von % würde negativ (es fehlen % Chancen)', v_short, -v_avail;
    end if;
  end loop;

  update public.matches set home_goals = p_home_chances, away_goals = p_away_chances where id = p_match;
  perform public._log('ergebniskorrektur', p_reason,
    jsonb_build_object('match_id', p_match, 'home_goals', v_m.home_goals, 'away_goals', v_m.away_goals),
    jsonb_build_object('match_id', p_match, 'home_goals', p_home_chances, 'away_goals', p_away_chances));
end $$;

-- Spieltag verschieben: vorhandene Abgaben bleiben, höchstens zwei
-- Spieltage pro Kalenderwoche (deutsche Zeit)
create or replace function public.admin_move_matchday(p_matchday uuid, p_new_deadline timestamptz, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare v_d public.matchdays%rowtype; v_count int;
begin
  perform public._require_admin();
  if coalesce(trim(p_reason), '') = '' then raise exception 'Bitte einen Grund angeben'; end if;
  if p_new_deadline is null then raise exception 'Bitte eine neue Deadline angeben'; end if;
  select * into v_d from public.matchdays where id = p_matchday for update;
  if not found then raise exception 'Spieltag nicht gefunden'; end if;
  if v_d.evaluated_at is not null then raise exception 'Ein ausgewerteter Spieltag kann nicht verschoben werden'; end if;

  select count(*) into v_count from public.matchdays
   where season_id = v_d.season_id and id <> p_matchday
     and date_trunc('week', deadline at time zone 'Europe/Berlin')
       = date_trunc('week', p_new_deadline at time zone 'Europe/Berlin');
  if v_count >= 2 then
    raise exception 'In dieser Woche liegen bereits zwei Spieltage';
  end if;

  update public.matchdays set deadline = p_new_deadline where id = p_matchday;
  perform public._log('spieltag_verschoben', p_reason,
    jsonb_build_object('matchday_id', p_matchday, 'deadline', v_d.deadline),
    jsonb_build_object('matchday_id', p_matchday, 'deadline', p_new_deadline));
end $$;

-- ---------- 8. Wiedereinstieg (Abschnitt 8) ---------------------------

create or replace function public.request_reentry(p_season uuid, p_club uuid default null)
returns void language plpgsql security definer set search_path = public as $$
declare v_club uuid; v_sc public.season_clubs%rowtype;
begin
  v_club := public._resolve_club(p_club);
  select * into v_sc from public.season_clubs where season_id = p_season and club_id = v_club for update;
  if not found then raise exception 'Verein nimmt an dieser Saison nicht teil'; end if;
  if not v_sc.is_inactive then raise exception 'Der Verein ist nicht inaktiv'; end if;
  update public.season_clubs set reentry_requested = true where season_id = p_season and club_id = v_club;
  perform public._log('wiedereinstieg_beantragt', 'Manager beantragt Wiedereinstieg', null,
    jsonb_build_object('season_id', p_season, 'club_id', v_club));
end $$;

create or replace function public.admin_confirm_reentry(p_season uuid, p_club uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare v_sc public.season_clubs%rowtype;
begin
  perform public._require_admin();
  if coalesce(trim(p_reason), '') = '' then raise exception 'Bitte einen Grund angeben'; end if;
  select * into v_sc from public.season_clubs where season_id = p_season and club_id = p_club for update;
  if not found then raise exception 'Verein nimmt an dieser Saison nicht teil'; end if;
  if not v_sc.is_inactive then raise exception 'Der Verein ist nicht inaktiv'; end if;
  update public.season_clubs
     set is_inactive = false, miss_streak = 0, reentry_requested = false
   where season_id = p_season and club_id = p_club;
  perform public._log('wiedereinstieg_bestaetigt', p_reason,
    jsonb_build_object('club_id', p_club, 'is_inactive', true, 'miss_streak', v_sc.miss_streak),
    jsonb_build_object('club_id', p_club, 'is_inactive', false, 'miss_streak', 0));
end $$;

-- ---------- 9. Rechte ------------------------------------------------
-- Erst alles sperren, dann gezielt freigeben. Interne Helfer (_...)
-- und Trigger-Funktionen sind von außen nicht aufrufbar.

revoke execute on all functions in schema public from public, anon, authenticated;

grant execute on function
  public.is_admin(),
  public.my_club_ids(),
  public.my_budget(uuid, uuid),
  public.league_table(uuid),
  public.submit_chances(uuid, int, uuid),
  public.delete_submission(uuid, uuid),
  public.request_reentry(uuid, uuid),
  public.admin_create_season(text),
  public.admin_assign_manager(uuid, uuid),
  public.admin_add_club_to_season(uuid, uuid),
  public.admin_remove_club_from_season(uuid, uuid),
  public.admin_generate_schedule(uuid, date, int[], time),
  public.admin_start_season(uuid, uuid),
  public.admin_finish_season(uuid),
  public.admin_evaluate_matchday(uuid),
  public.admin_correct_result(uuid, int, int, text),
  public.admin_move_matchday(uuid, timestamptz, text),
  public.admin_confirm_reentry(uuid, uuid, text)
to authenticated;
