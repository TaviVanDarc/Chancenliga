-- =====================================================================
-- Chancenliga 1.5, Teil 2: Liga-Admins
-- Ein Liga-Admin darf in seiner Liga: Spielplan und Spieltage verwalten, auswerten, verschieben
-- (nicht den letzten Spieltag), Ergebnisse korrigieren, Interviews, Derbys, Wiedereinstieg, Liga umbenennen.
-- Nicht: Mitglieder löschen, Passwörter setzen, Vereine anlegen, andere Ligen, Saison starten/beenden.
-- Liga-Admins sind keine Administratoren (is_admin bleibt falsch): fremde Abgaben sehen sie wie jeder
-- Spieler erst nach der Auswertung. Mehrfach ausführbar.
-- =====================================================================

-- ---------- Zuordnung zur Liga ----------
create or replace function public._league_of_season(p_season uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select league_id from public.seasons where id = p_season;
$$;
create or replace function public._league_of_matchday(p_matchday uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select s.league_id from public.matchdays d join public.seasons s on s.id = d.season_id where d.id = p_matchday;
$$;
create or replace function public._league_of_match(p_match uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select s.league_id from public.matches m join public.matchdays d on d.id = m.matchday_id
    join public.seasons s on s.id = d.season_id where m.id = p_match;
$$;
-- Liga eines Vereins: laufende Saison, sonst Saison in Planung, sonst zuletzt gespielte
create or replace function public._league_of_club(p_club uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select s.league_id from public.season_clubs sc join public.seasons s on s.id = sc.season_id
   where sc.club_id = p_club
   order by case s.status when 'laufend' then 0 when 'planung' then 1 else 2 end, coalesce(s.start_at, s.created_at) desc
   limit 1;
$$;

create or replace function public.is_league_admin(p_league uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_admin() or exists (select 1 from public.league_admins where league_id = p_league and user_id = auth.uid());
$$;

create or replace function public._require_league_admin(p_league uuid)
returns void language plpgsql stable security definer set search_path = public as $$
begin
  if coalesce(current_setting('app.cron', true), '') = 'on' then return; end if;
  if public.is_admin() then return; end if;
  if p_league is null or not exists (select 1 from public.league_admins where league_id = p_league and user_id = auth.uid()) then
    raise exception 'Nur für Administratoren dieser Liga';
  end if;
end $$;

-- ---------- Liga-Admins verwalten (nur Haupt-Admin) ----------
create or replace function public.admin_set_league_admin(p_league uuid, p_user uuid, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
declare v_name text; v_league text;
begin
  perform public._require_admin();
  select name into v_league from public.leagues where id = p_league;
  if v_league is null then raise exception 'Liga nicht gefunden'; end if;
  select display_name into v_name from public.profiles where user_id = p_user and deleted_at is null;
  if v_name is null then raise exception 'Mitglied nicht gefunden'; end if;
  if coalesce(p_on, false) then
    insert into public.league_admins (league_id, user_id) values (p_league, p_user) on conflict do nothing;
  else
    delete from public.league_admins where league_id = p_league and user_id = p_user;
  end if;
  perform public._log(case when p_on then 'liga_admin_ernannt' else 'liga_admin_entfernt' end,
    format('%s %s Liga-Admin der %s', v_name, case when p_on then 'ist jetzt' else 'ist nicht mehr' end, v_league),
    null, jsonb_build_object('league_id', p_league, 'user_id', p_user, 'on', coalesce(p_on, false)));
end $$;

create or replace function public.admin_league_admins()
returns table (league_id uuid, league_name text, user_id uuid, display_name text)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public._require_admin();
  return query select l.id, l.name, p.user_id, p.display_name
    from public.league_admins a join public.leagues l on l.id = a.league_id join public.profiles p on p.user_id = a.user_id
   order by l.name, p.display_name;
end $$;

-- Welche Ligen darf ich verwalten? Haupt-Admin: alle.
create or replace function public.my_admin_leagues()
returns table (league_id uuid, league_name text, level int, system_id uuid, system_name text, main_admin boolean)
language sql stable security definer set search_path = public as $$
  select l.id, l.name, l.level, y.id, y.name, public.is_admin()
    from public.leagues l join public.league_systems y on y.id = l.system_id
   where public.is_admin() or exists (select 1 from public.league_admins a where a.league_id = l.id and a.user_id = auth.uid())
   order by y.sort, y.created_at, l.level;
$$;

-- Liga umbenennen: Haupt-Admin oder Admin dieser Liga
create or replace function public.league_rename(p_league uuid, p_name text)
returns void language plpgsql security definer set search_path = public as $$
declare v_old text; v_new text := btrim(coalesce(p_name, ''));
begin
  perform public._require_league_admin(p_league);
  select name into v_old from public.leagues where id = p_league;
  if v_old is null then raise exception 'Liga nicht gefunden'; end if;
  if char_length(v_new) not between 2 and 40 then raise exception 'Der Name braucht 2 bis 40 Zeichen'; end if;
  if exists (select 1 from public.leagues where lower(name) = lower(v_new) and id <> p_league) then
    raise exception 'Diesen Namen hat schon eine andere Liga';
  end if;
  update public.leagues set name = v_new where id = p_league;
  perform public._log('liga_umbenannt', format('Liga „%s“ heißt jetzt „%s“', v_old, v_new),
    jsonb_build_object('league_id', p_league, 'name', v_old), jsonb_build_object('league_id', p_league, 'name', v_new));
end $$;

-- ---------- Bestehende Verwaltungsfunktionen: auch für Liga-Admins der betroffenen Liga ----------
-- admin_evaluate_matchday: Haupt-Admin oder Admin der betroffenen Liga
create or replace function public.admin_evaluate_matchday(p_matchday uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_d public.matchdays%rowtype; v_status text; v_m record; v_side int;
  v_club uuid; v_sc public.season_clubs%rowtype; v_chances int; v_avail int;
  v_goals int[]; v_missed boolean[]; v_streak int;
begin
  perform public._require_league_admin(public._league_of_matchday(p_matchday));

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
  perform public._ai_submit(p_matchday);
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
end $function$;

-- admin_move_matchday: Haupt-Admin oder Admin der betroffenen Liga
create or replace function public.admin_move_matchday(p_matchday uuid, p_new_deadline timestamp with time zone, p_reason text, p_publish boolean DEFAULT true)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_d public.matchdays%rowtype; v_count int; v_max int;
begin
  perform public._require_league_admin(public._league_of_matchday(p_matchday));
  -- Den letzten Spieltag (Saisonfinale aller Ligen) verschiebt nur der Haupt-Admin
  if not public.is_admin() and (select d.number >= (select max(x.number) from public.matchdays x where x.season_id = d.season_id)
                                  from public.matchdays d where d.id = p_matchday) then
    raise exception 'Den letzten Spieltag verschiebt nur der Haupt-Admin';
  end if;
  if coalesce(trim(p_reason), '') = '' then raise exception 'Bitte einen Grund angeben'; end if;
  if p_new_deadline is null then raise exception 'Bitte eine neue Deadline angeben'; end if;
  select * into v_d from public.matchdays where id = p_matchday for update;
  if not found then raise exception 'Spieltag nicht gefunden'; end if;
  if v_d.evaluated_at is not null then raise exception 'Ein ausgewerteter Spieltag kann nicht verschoben werden'; end if;
  select max_per_week into v_max from public.seasons where id = v_d.season_id;

  select count(*) into v_count from public.matchdays
   where season_id = v_d.season_id and id <> p_matchday
     and date_trunc('week', deadline at time zone 'Europe/Berlin')
       = date_trunc('week', p_new_deadline at time zone 'Europe/Berlin');
  if v_count >= v_max then
    raise exception 'In dieser Woche liegen bereits % Spieltage (erlaubt sind höchstens % pro Woche)', v_count, v_max;
  end if;

  update public.matchdays set deadline = p_new_deadline where id = p_matchday;
  perform public._log('spieltag_verschoben', p_reason,
    jsonb_build_object('matchday_id', p_matchday, 'deadline', v_d.deadline),
    jsonb_build_object('matchday_id', p_matchday, 'deadline', p_new_deadline, 'gemeldet', coalesce(p_publish, true)));
  if coalesce(p_publish, true) then
    insert into public.news (title, body, created_by, until_kind, until_season, until_number)
    values (format('Spieltag %s verschoben', v_d.number),
            format(E'Neuer Abgabeschluss: %s\nGrund: %s', public._berlin_text(p_new_deadline), btrim(p_reason)),
            auth.uid(), 'spieltag', v_d.season_id, v_d.number);
  end if;
end $function$;

-- admin_correct_result: Haupt-Admin oder Admin der betroffenen Liga
create or replace function public.admin_correct_result(p_match uuid, p_home_chances integer, p_away_chances integer, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_m public.matches%rowtype; v_d public.matchdays%rowtype;
  v_side int; v_club uuid; v_new int; v_old int; v_delta int; v_avail int; v_short text;
begin
  perform public._require_league_admin(public._league_of_match(p_match));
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
  -- Transparenz: Korrektur als Meldung für zwei Spieltage
  declare v_last int; v_max int; v_home text; v_away text;
  begin
    select max(number) filter (where evaluated_at is not null), max(number) into v_last, v_max
      from public.matchdays where season_id = v_d.season_id;
    select name into v_home from public.clubs where id = v_m.home_club_id;
    select name into v_away from public.clubs where id = v_m.away_club_id;
    insert into public.news (title, body, created_by, until_kind, until_season, until_number)
    values (format('Ergebnis korrigiert: Spieltag %s', v_d.number),
            format(E'%s – %s: %s:%s wird zu %s:%s.\nGrund: %s', v_home, v_away, v_m.home_goals, v_m.away_goals, p_home_chances, p_away_chances, btrim(p_reason)),
            auth.uid(),
            case when coalesce(v_last, 0) + 2 <= v_max then 'spieltag' else 'saisonende' end,
            v_d.season_id,
            case when coalesce(v_last, 0) + 2 <= v_max then coalesce(v_last, 0) + 2 end);
  end;
  perform public._log('ergebniskorrektur', p_reason,
    jsonb_build_object('match_id', p_match, 'home_goals', v_m.home_goals, 'away_goals', v_m.away_goals),
    jsonb_build_object('match_id', p_match, 'home_goals', p_home_chances, 'away_goals', p_away_chances));
end $function$;

-- admin_generate_schedule: Haupt-Admin oder Admin der betroffenen Liga
create or replace function public.admin_generate_schedule(p_season uuid, p_start date, p_weekdays integer[], p_time time without time zone DEFAULT '20:00:00'::time without time zone, p_double boolean DEFAULT false)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_status text; v_max int; v_n int; v_m int; v_rounds int; v_legs int;
  v_arr uuid[]; v_tmp uuid[]; v_a uuid; v_b uuid; v_home uuid; v_away uuid;
  v_date date := p_start; v_deadlines timestamptz[] := '{}';
  v_md uuid[]; r int; i int; k int; l int;
begin
  perform public._require_league_admin(public._league_of_season(p_season));
  select status, max_per_week into v_status, v_max from public.seasons where id = p_season;
  if v_status is null then raise exception 'Saison nicht gefunden'; end if;
  if v_status <> 'planung' then raise exception 'Der Spielplan kann nur vor Saisonstart erstellt werden'; end if;
  if exists (select 1 from public.matchdays where season_id = p_season) then
    raise exception 'Für diese Saison gibt es bereits einen Spielplan';
  end if;
  if p_weekdays is null or cardinality(p_weekdays) < 1 or cardinality(p_weekdays) > v_max
     or (select count(distinct x) from unnest(p_weekdays) x) <> cardinality(p_weekdays)
     or exists (select 1 from unnest(p_weekdays) x where x not between 1 and 7) then
    raise exception 'Bitte 1 bis % verschiedene Wochentage angeben (1 = Montag … 7 = Sonntag)', v_max;
  end if;

  select array_agg(club_id order by random()) into v_arr
    from public.season_clubs where season_id = p_season;
  v_n := coalesce(cardinality(v_arr), 0);
  if v_n not between 4 and 16 then
    raise exception 'Eine Saison braucht 4 bis 16 Vereine (aktuell %)', v_n;
  end if;
  if coalesce(p_double, false) and v_n > 8 then
    raise exception 'Die doppelte Hin- und Rückrunde gibt es nur bis 8 Vereine (aktuell %)', v_n;
  end if;
  v_legs := case when coalesce(p_double, false) then 4 else 2 end;
  if v_n % 2 = 1 then v_arr := v_arr || null::uuid; end if;
  v_m := cardinality(v_arr);
  v_rounds := v_m - 1;

  while cardinality(v_deadlines) < v_legs * v_rounds loop
    if extract(isodow from v_date)::int = any (p_weekdays) then
      v_deadlines := v_deadlines || ((v_date + p_time) at time zone 'Europe/Berlin');
    end if;
    v_date := v_date + 1;
  end loop;

  for r in 0 .. v_rounds - 1 loop
    v_md := '{}';
    for l in 0 .. v_legs - 1 loop
      insert into public.matchdays (season_id, number, round, deadline)
      values (p_season, r + 1 + l * v_rounds, case when l % 2 = 0 then 'hin' else 'rueck' end,
              v_deadlines[r + 1 + l * v_rounds])
      returning id into v_a;
      v_md := v_md || v_a;
    end loop;

    for i in 0 .. v_m / 2 - 1 loop
      v_a := v_arr[i + 1];
      v_b := v_arr[v_m - i];
      continue when v_a is null or v_b is null;
      if (r + i) % 2 = 0 then v_home := v_a; v_away := v_b; else v_home := v_b; v_away := v_a; end if;
      for l in 0 .. v_legs - 1 loop
        if l % 2 = 0 then
          insert into public.matches (matchday_id, home_club_id, away_club_id) values (v_md[l + 1], v_home, v_away);
        else
          insert into public.matches (matchday_id, home_club_id, away_club_id) values (v_md[l + 1], v_away, v_home);
        end if;
      end loop;
    end loop;

    v_tmp := array[v_arr[1], v_arr[v_m]];
    for k in 2 .. v_m - 1 loop
      v_tmp := v_tmp || v_arr[k];
    end loop;
    v_arr := v_tmp;
  end loop;

  update public.seasons set double_round = coalesce(p_double, false) where id = p_season;
  perform public._log('spielplan_erstellt', 'Spielplan automatisch erstellt', null,
    jsonb_build_object('season_id', p_season, 'spieltage', v_legs * v_rounds, 'erste_deadline', v_deadlines[1],
                       'wochentage', p_weekdays, 'doppelte_runde', coalesce(p_double, false)));
  return v_legs * v_rounds;
end $function$;

-- admin_set_max_per_week: Haupt-Admin oder Admin der betroffenen Liga
create or replace function public.admin_set_max_per_week(p_season uuid, p_max integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_old int;
begin
  perform public._require_league_admin(public._league_of_season(p_season));
  if p_max is null or p_max not between 1 and 7 then
    raise exception 'Bitte eine Zahl von 1 bis 7 angeben';
  end if;
  select max_per_week into v_old from public.seasons where id = p_season for update;
  if not found then raise exception 'Saison nicht gefunden'; end if;
  update public.seasons set max_per_week = p_max where id = p_season;
  perform public._log('spieltage_pro_woche', 'Höchstzahl Spieltage pro Woche geändert',
    jsonb_build_object('season_id', p_season, 'max_per_week', v_old),
    jsonb_build_object('season_id', p_season, 'max_per_week', p_max));
end $function$;

-- admin_set_interview_rules: Haupt-Admin oder Admin der betroffenen Liga
create or replace function public.admin_set_interview_rules(p_season uuid, p_min integer, p_max integer, p_bonus integer[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_status text; i int;
begin
  perform public._require_league_admin(public._league_of_season(p_season));
  select status into v_status from public.seasons where id = p_season;
  if v_status is null then raise exception 'Saison nicht gefunden'; end if;
  if v_status <> 'planung' then raise exception 'Die Interview-Regeln legst du vor dem Saisonstart fest'; end if;
  if p_min is not null and p_min < 0 or p_max is not null and p_max < 0 then raise exception 'Bitte keine negativen Zahlen'; end if;
  if p_min is not null and p_max is not null and p_min > p_max then raise exception 'Die Mindestzahl darf nicht größer als die Höchstzahl sein'; end if;
  if p_bonus is not null then
    if cardinality(p_bonus) <> 4 or exists (select 1 from unnest(p_bonus) b where b is null or b not between 0 and 10) then
      raise exception 'Prämien: vier Werte von 0 bis 10';
    end if;
    for i in 2..4 loop
      if p_bonus[i] > p_bonus[i - 1] then raise exception 'Eine niedrigere Stufe darf keine höhere Prämie bekommen'; end if;
    end loop;
  end if;
  update public.seasons set interview_min = p_min, interview_max = p_max, interview_bonus = p_bonus where id = p_season;
  perform public._log('interview_regeln', 'Interview-Regeln festgelegt', null,
    jsonb_build_object('season', p_season, 'min', p_min, 'max', p_max, 'bonus', p_bonus));
end $function$;

-- admin_interviews: Haupt-Admin oder Admin der betroffenen Liga
create or replace function public.admin_interviews(p_season uuid)
 RETURNS TABLE(id bigint, club_id uuid, club text, kind text, question text, answer text, matchday integer, deadline timestamp with time zone, status text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public._require_league_admin(public._league_of_season(p_season));
  return query
    select i.id, i.club_id, c.name, i.kind, i.question, i.answer_text, d.number, d.deadline,
           case when i.reported and i.answered_at is not null then (case when i.kind = 'meistertipp' then 'abgegeben' else 'im Bericht' end)
                when i.answered_at is not null then 'beantwortet'
                when d.evaluated_at is not null or d.deadline <= now() then 'nicht beantwortet' else 'offen' end
      from public.interviews i
      join public.clubs c on c.id = i.club_id
      join public.matches m on m.id = i.report_match_id
      join public.matchdays d on d.id = m.matchday_id
     where i.season_id = p_season
     order by d.number desc, c.name;
end $function$;

-- admin_interview_assign: Haupt-Admin oder Admin der betroffenen Liga
create or replace function public.admin_interview_assign(p_club uuid, p_question bigint, p_custom text DEFAULT NULL::text, p_answers text[] DEFAULT NULL::text[])
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_season uuid; v_q bigint; v_kind text; v_id bigint; i int; v_after int; v_last record;
begin
  perform public._require_league_admin(public._league_of_club(p_club));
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
end $function$;

-- admin_set_derbies: Haupt-Admin oder Admin der betroffenen Liga
create or replace function public.admin_set_derbies(p_club uuid, p_erz uuid, p_derby uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_old jsonb;
begin
  perform public._require_league_admin(public._league_of_club(p_club));
  -- Liga-Admins legen Derbys nur zwischen Vereinen ihrer eigenen Liga fest
  if not public.is_admin() and ((p_erz is not null and public._league_of_club(p_erz) is distinct from public._league_of_club(p_club))
                                or (p_derby is not null and public._league_of_club(p_derby) is distinct from public._league_of_club(p_club))) then
    raise exception 'Derbys legst du nur zwischen Vereinen deiner Liga fest';
  end if;
  if not exists (select 1 from public.clubs where id = p_club) then raise exception 'Verein nicht gefunden'; end if;
  if p_erz = p_club or p_derby = p_club then raise exception 'Ein Verein kann nicht sein eigener Derbygegner sein'; end if;
  if p_erz is not null and p_erz = p_derby then raise exception 'Erzrivale und Derbygegner müssen verschieden sein'; end if;
  if p_erz is null and p_derby is not null then raise exception 'Bitte zuerst den Erzrivalen wählen'; end if;
  select jsonb_agg(jsonb_build_object('rival', rival_id, 'rank', rank)) into v_old from public.club_derbies where club_id = p_club;
  delete from public.club_derbies where club_id = p_club;
  if p_erz is not null then insert into public.club_derbies values (p_club, p_erz, 1); end if;
  if p_derby is not null then insert into public.club_derbies values (p_club, p_derby, 2); end if;
  perform public._log('derbys_gesetzt', 'Derbygegner festgelegt',
    jsonb_build_object('club_id', p_club, 'derbys', v_old),
    jsonb_build_object('club_id', p_club, 'erzrivale', p_erz, 'derby', p_derby));
end $function$;

-- admin_confirm_reentry: Haupt-Admin oder Admin der betroffenen Liga
create or replace function public.admin_confirm_reentry(p_season uuid, p_club uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_sc public.season_clubs%rowtype;
begin
  perform public._require_league_admin(public._league_of_season(p_season));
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
end $function$;

-- ---------- Rechte ----------
revoke all on function public._league_of_season(uuid), public._league_of_matchday(uuid), public._league_of_match(uuid),
  public._league_of_club(uuid), public._require_league_admin(uuid) from public, anon, authenticated;
revoke all on function public.is_league_admin(uuid), public.admin_set_league_admin(uuid, uuid, boolean),
  public.admin_league_admins(), public.my_admin_leagues(), public.league_rename(uuid, text) from public, anon;
grant execute on function public.is_league_admin(uuid), public.admin_set_league_admin(uuid, uuid, boolean),
  public.admin_league_admins(), public.my_admin_leagues(), public.league_rename(uuid, text) to authenticated;
