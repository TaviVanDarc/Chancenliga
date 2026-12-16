-- =====================================================================
-- Chancenliga – Schritt 2c: Spieltage pro Woche einstellbar
-- Regeländerung freigegeben vom Projektinhaber am 07.12.2026:
--   Standard bleiben höchstens 2 Spieltage pro Woche. Der Administrator
--   kann den Höchstwert je Saison zwischen 1 und 7 festlegen, auch
--   während der Saison (wirkt beim Spielplan und beim Verschieben).
-- Voraussetzung: Schritt 1, 2 und 2b sind eingespielt.
-- Diese Datei kann gefahrlos mehrfach ausgeführt werden.
-- =====================================================================

alter table public.seasons
  add column if not exists max_per_week int not null default 2;

do $$ begin
  alter table public.seasons add constraint seasons_max_per_week_check check (max_per_week between 1 and 7);
exception when duplicate_object then null; end $$;

-- Höchstwert ändern (Administrator, wird protokolliert)
create or replace function public.admin_set_max_per_week(p_season uuid, p_max int)
returns void language plpgsql security definer set search_path = public as $$
declare v_old int;
begin
  perform public._require_admin();
  if p_max is null or p_max not between 1 and 7 then
    raise exception 'Bitte eine Zahl von 1 bis 7 angeben';
  end if;
  select max_per_week into v_old from public.seasons where id = p_season for update;
  if not found then raise exception 'Saison nicht gefunden'; end if;
  update public.seasons set max_per_week = p_max where id = p_season;
  perform public._log('spieltage_pro_woche', 'Höchstzahl Spieltage pro Woche geändert',
    jsonb_build_object('season_id', p_season, 'max_per_week', v_old),
    jsonb_build_object('season_id', p_season, 'max_per_week', p_max));
end $$;

-- Spielplan: so viele Wochentage wie der Höchstwert der Saison erlaubt
create or replace function public.admin_generate_schedule(
  p_season uuid, p_start date, p_weekdays int[], p_time time default '20:00')
returns int language plpgsql security definer set search_path = public as $$
declare
  v_status text; v_max int; v_n int; v_m int; v_rounds int;
  v_arr uuid[]; v_tmp uuid[]; v_a uuid; v_b uuid; v_home uuid; v_away uuid;
  v_date date := p_start; v_deadlines timestamptz[] := '{}';
  v_md uuid; v_rueck uuid; r int; i int; k int;
begin
  perform public._require_admin();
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
  if v_n % 2 = 1 then v_arr := v_arr || null::uuid; end if;
  v_m := cardinality(v_arr);
  v_rounds := v_m - 1;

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

    v_tmp := array[v_arr[1], v_arr[v_m]];
    for k in 2 .. v_m - 1 loop
      v_tmp := v_tmp || v_arr[k];
    end loop;
    v_arr := v_tmp;
  end loop;

  perform public._log('spielplan_erstellt', 'Spielplan automatisch erstellt', null,
    jsonb_build_object('season_id', p_season, 'spieltage', 2 * v_rounds, 'erste_deadline', v_deadlines[1],
                       'wochentage', p_weekdays));
  return 2 * v_rounds;
end $$;

-- Verschieben: Höchstwert der Saison statt fest 2
create or replace function public.admin_move_matchday(p_matchday uuid, p_new_deadline timestamptz, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare v_d public.matchdays%rowtype; v_count int; v_max int;
begin
  perform public._require_admin();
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
    jsonb_build_object('matchday_id', p_matchday, 'deadline', p_new_deadline));
end $$;

revoke execute on function public.admin_set_max_per_week(uuid, int) from public, anon;
grant execute on function public.admin_set_max_per_week(uuid, int) to authenticated;
