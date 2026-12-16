-- Chancenliga 0.9: Anmeldephase, Umfragen, doppelte Runde, KI-Verein, automatische Auswertung
-- =====================================================================
-- 0. Hilfsfunktion: Ablaufregeln (gleich wie bei Meldungen)
-- =====================================================================
create or replace function public._until_active(p_kind text, p_season uuid, p_number int, p_created timestamptz)
returns boolean language sql stable security definer set search_path = public as $$
  select case p_kind
    when 'dauerhaft' then true
    when 'auswertung' then not exists (select 1 from public.matchdays d where d.evaluated_at > p_created)
    when 'spieltag' then not exists (select 1 from public.matchdays d where d.season_id = p_season
                                       and d.number = p_number and d.evaluated_at is not null)
    when 'saisonende' then coalesce((select s.status from public.seasons s where s.id = p_season) <> 'beendet', true)
  end;
$$;

-- Abgelaufen vor dieser Auswertung (für das Aufräumen bei der nächsten Auswertung)
create or replace function public._until_gone(p_kind text, p_season uuid, p_number int, p_created timestamptz, p_matchday uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select case p_kind
    when 'auswertung' then coalesce((
            select d.id <> p_matchday from public.matchdays d
             where d.evaluated_at is not null and d.evaluated_at > p_created
             order by d.evaluated_at limit 1), false)
    when 'spieltag' then exists (
            select 1 from public.matchdays d
             where d.id <> p_matchday and d.season_id = p_season
               and d.number = p_number and d.evaluated_at is not null)
    when 'saisonende' then exists (select 1 from public.seasons s where s.id = p_season and s.status = 'beendet')
    else false
  end;
$$;

-- =====================================================================
-- 1. Neue Spalten
-- =====================================================================
alter table public.clubs add column if not exists registered boolean not null default false;
alter table public.clubs add column if not exists is_ai boolean not null default false;
alter table public.seasons add column if not exists double_round boolean not null default false;
alter table public.submissions drop constraint if exists submissions_source_check;
alter table public.submissions add constraint submissions_source_check
  check (source in ('manager', 'auto', 'admin', 'ki'));

-- =====================================================================
-- 2. Anmeldephase
-- =====================================================================
create or replace function public._registration_open()
returns boolean language sql stable security definer set search_path = public as $$
  select not exists (select 1 from public.seasons where status = 'laufend');
$$;

-- Saison in Planung ohne Spielplan: dort werden Anmeldungen sofort übernommen
create or replace function public._planning_season()
returns uuid language sql stable security definer set search_path = public as $$
  select s.id from public.seasons s
   where s.status = 'planung' and not exists (select 1 from public.matchdays d where d.season_id = s.id)
   order by s.created_at desc limit 1;
$$;

create or replace function public._apply_registration(p_club uuid, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
declare v_s uuid := public._planning_season();
begin
  update public.clubs set registered = p_on where id = p_club;
  if v_s is not null then
    if p_on then
      insert into public.season_clubs (season_id, club_id) values (v_s, p_club) on conflict do nothing;
    else
      delete from public.season_clubs where season_id = v_s and club_id = p_club;
    end if;
  end if;
end $$;

create or replace function public._auto_register(p_club uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public._registration_open() then perform public._apply_registration(p_club, true); end if;
end $$;

create or replace function public.register_club(p_club uuid, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
declare c public.clubs%rowtype;
begin
  select * into c from public.clubs where id = p_club for update;
  if not found then raise exception 'Verein nicht gefunden'; end if;
  if c.manager_id is distinct from auth.uid() and not public.is_admin() then
    raise exception 'Nur der Manager des Vereins kann ihn anmelden';
  end if;
  if c.is_ai then raise exception 'Den KI-Verein nimmt der Administrator selbst auf'; end if;
  if not public._registration_open() then raise exception 'Die Anmeldung ist erst nach dem Saisonende wieder möglich'; end if;
  perform public._apply_registration(p_club, coalesce(p_on, false));
  perform public._log(case when p_on then 'angemeldet' else 'abgemeldet' end,
    case when p_on then 'Für die nächste Saison angemeldet' else 'Von der nächsten Saison abgemeldet' end,
    null, jsonb_build_object('club_id', p_club));
end $$;

create or replace function public.admin_create_season(p_name text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_n int;
begin
  perform public._require_admin();
  insert into public.seasons (name) values (p_name) returning id into v_id;
  insert into public.season_clubs (season_id, club_id)
  select v_id, id from public.clubs where registered and not is_ai;
  get diagnostics v_n = row_count;
  perform public._log('saison_angelegt', 'Neue Saison', null,
    jsonb_build_object('season_id', v_id, 'name', p_name, 'angemeldete_vereine', v_n));
  return v_id;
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
  update public.clubs set registered = false where registered;
  perform public._log('saison_beendet', 'Saison abgeschlossen, Restchancen verfallen, Anmeldephase beginnt',
    jsonb_build_object('season_id', p_season, 'status', 'laufend'),
    jsonb_build_object('season_id', p_season, 'status', 'beendet'));
end $$;

-- Neu gegründete Vereine sind während der Anmeldephase automatisch angemeldet
do $m$
declare d text; d2 text;
begin
  d := pg_get_functiondef('public.create_my_club(text, text, text[])'::regprocedure);
  d := replace(d, E'\r\n', E'\n');
  if position('_auto_register' in d) > 0 then return; end if;
  d2 := replace(d, E'returning id into v_id;\n', E'returning id into v_id;\n  perform public._auto_register(v_id);\n');
  if d2 = d then raise exception 'create_my_club: Stelle nicht gefunden'; end if;
  execute d2;
end $m$;

-- =====================================================================
-- 3. KI-Verein
-- =====================================================================
create table if not exists public.ai_plans (
  season_id uuid not null references public.seasons(id),
  club_id   uuid not null references public.clubs(id),
  plan      text not null check (plan in ('gleichmaessig', 'heimstark', 'spaetzuender', 'launisch')),
  primary key (season_id, club_id)
);
alter table public.ai_plans enable row level security;
revoke all on public.ai_plans from public, anon, authenticated;

create or replace function public.admin_set_club_ai(p_club uuid, p_ai boolean)
returns void language plpgsql security definer set search_path = public as $$
declare c public.clubs%rowtype;
begin
  perform public._require_admin();
  select * into c from public.clubs where id = p_club for update;
  if not found then raise exception 'Verein nicht gefunden'; end if;
  if p_ai and c.manager_id is not null then raise exception 'Ein KI-Verein hat keinen Manager'; end if;
  update public.clubs set is_ai = coalesce(p_ai, false), registered = case when p_ai then false else registered end where id = p_club;
  perform public._log('ki_verein', case when p_ai then 'Verein spielt als KI' else 'Verein spielt nicht mehr als KI' end,
    null, jsonb_build_object('club_id', p_club, 'is_ai', p_ai));
end $$;

do $m$
declare d text; d2 text;
begin
  d := pg_get_functiondef('public.admin_assign_manager(uuid, uuid)'::regprocedure);
  d := replace(d, E'\r\n', E'\n');
  if position('KI-Verein hat keinen' in d) > 0 then return; end if;
  d2 := replace(d, E'if not found then raise exception ''Verein nicht gefunden''; end if;\n',
    E'if not found then raise exception ''Verein nicht gefunden''; end if;\n  if p_user is not null and (select is_ai from public.clubs where id = p_club) then raise exception ''Ein KI-Verein hat keinen Manager''; end if;\n');
  if d2 = d then raise exception 'admin_assign_manager: Stelle nicht gefunden'; end if;
  execute d2;
end $m$;

-- Der KI-Verein setzt seine Chancen bei der Auswertung, ohne fremde Abgaben zu kennen.
-- Er nutzt nur sein eigenes Budget, die Zahl seiner offenen Spiele, Heim/Auswärts und den Spieltag.
create or replace function public._ai_submit(p_matchday uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_d public.matchdays%rowtype; m record; v_club uuid; v_home boolean; v_plan text;
        v_avail int; v_g int; v_n int; v_base numeric; v_c int; v_side int;
begin
  select * into v_d from public.matchdays where id = p_matchday;
  select count(*) into v_n from public.matchdays where season_id = v_d.season_id;
  for m in select * from public.matches where matchday_id = p_matchday loop
    for v_side in 1 .. 2 loop
      v_club := case v_side when 1 then m.home_club_id else m.away_club_id end;
      v_home := v_side = 1;
      continue when not (select is_ai from public.clubs where id = v_club);
      continue when exists (select 1 from public.submissions where match_id = m.id and club_id = v_club);
      select plan into v_plan from public.ai_plans where season_id = v_d.season_id and club_id = v_club;
      if v_plan is null then
        v_plan := (array['gleichmaessig', 'heimstark', 'spaetzuender', 'launisch'])[1 + floor(random() * 4)::int];
        insert into public.ai_plans (season_id, club_id, plan) values (v_d.season_id, v_club, v_plan);
      end if;
      v_avail := greatest(public._budget_available(v_d.season_id, v_club), 0);
      select count(*) into v_g from public.matches x join public.matchdays d on d.id = x.matchday_id
       where d.season_id = v_d.season_id and d.evaluated_at is null and v_club in (x.home_club_id, x.away_club_id);
      v_g := greatest(v_g, 1);
      v_base := v_avail::numeric / v_g;
      if v_g = 1 then v_c := v_avail;
      elsif v_plan = 'gleichmaessig' then
        v_c := floor(v_base)::int + case when random() < v_base - floor(v_base) then 1 else 0 end;
      elsif v_plan = 'heimstark' then
        v_c := round(v_base * case when v_home then 1.5 else 0.5 end)::int;
      elsif v_plan = 'spaetzuender' then
        v_c := round(v_base * case when v_d.number <= v_n / 2 then 0.5 else 1.5 end)::int;
      else
        v_c := floor(random() * (least(v_avail, ceil(v_base * 2.5)::int) + 1))::int;
      end if;
      v_c := least(v_avail, greatest(0, v_c));
      insert into public.submissions (match_id, club_id, chances, source) values (m.id, v_club, v_c, 'ki');
    end loop;
  end loop;
end $$;

do $m$
declare d text; d2 text;
begin
  d := pg_get_functiondef('public.admin_evaluate_matchday(uuid)'::regprocedure);
  d := replace(d, E'\r\n', E'\n');
  if position('_ai_submit' in d) > 0 then return; end if;
  d2 := replace(d, E'perform public._system_on();\n', E'perform public._system_on();\n  perform public._ai_submit(p_matchday);\n');
  if d2 = d then raise exception 'admin_evaluate_matchday: Stelle nicht gefunden'; end if;
  execute d2;
end $m$;

-- =====================================================================
-- 4. Doppelte Hin- und Rückrunde (bis 8 Vereine, 10 Chancen pro Gegner)
-- =====================================================================
drop function if exists public.admin_generate_schedule(uuid, date, int[], time);
create or replace function public.admin_generate_schedule(
  p_season uuid, p_start date, p_weekdays int[], p_time time default '20:00', p_double boolean default false)
returns int language plpgsql security definer set search_path = public as $$
declare
  v_status text; v_max int; v_n int; v_m int; v_rounds int; v_legs int;
  v_arr uuid[]; v_tmp uuid[]; v_a uuid; v_b uuid; v_home uuid; v_away uuid;
  v_date date := p_start; v_deadlines timestamptz[] := '{}';
  v_md uuid[]; r int; i int; k int; l int;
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
end $$;

do $m$
declare d text; d2 text;
begin
  d := pg_get_functiondef('public.admin_start_season(uuid, uuid, int[])'::regprocedure);
  d := replace(d, E'\r\n', E'\n');
  if position('double_round' in d) > 0 then return; end if;
  d2 := replace(d, '(v_n - 1) * 5,',
    '(v_n - 1) * (case when (select double_round from public.seasons where id = p_season) then 10 else 5 end),');
  d2 := replace(d2, 'format(''Startbudget: %s Gegner × 5 Chancen'', v_n - 1)',
    'format(''Startbudget: %s Gegner × %s Chancen'', v_n - 1, case when (select double_round from public.seasons where id = p_season) then 10 else 5 end)');
  if d2 = d or position('× 5 Chancen' in d2) > 0 then raise exception 'admin_start_season: Stelle nicht gefunden'; end if;
  execute d2;
end $m$;

-- =====================================================================
-- 5. Umfragen
-- =====================================================================
create table if not exists public.polls (
  id           bigint generated always as identity primary key,
  question     text not null,
  multi        boolean not null default false,
  vote_kind    text not null check (vote_kind in ('auswertung', 'spieltag', 'saisonende', 'dauerhaft')),
  vote_season  uuid references public.seasons(id),
  vote_number  int,
  show_kind    text not null check (show_kind in ('auswertung', 'spieltag', 'saisonende', 'dauerhaft')),
  show_season  uuid references public.seasons(id),
  show_number  int,
  created_at   timestamptz not null default now(),
  created_by   uuid references public.profiles(user_id)
);
create table if not exists public.poll_options (
  id      bigint generated always as identity primary key,
  poll_id bigint not null references public.polls(id) on delete cascade,
  pos     int not null,
  label   text not null
);
create table if not exists public.poll_votes (
  poll_id    bigint not null references public.polls(id) on delete cascade,
  option_id  bigint not null references public.poll_options(id) on delete cascade,
  user_id    uuid not null,
  created_at timestamptz not null default now(),
  primary key (poll_id, user_id, option_id)
);
alter table public.polls enable row level security;
alter table public.poll_options enable row level security;
alter table public.poll_votes enable row level security;
revoke all on public.polls, public.poll_options, public.poll_votes from public, anon, authenticated;

create or replace function public._check_until(p_kind text, p_season uuid, p_number int)
returns void language plpgsql stable security definer set search_path = public as $$
begin
  if p_kind not in ('auswertung', 'spieltag', 'saisonende', 'dauerhaft') then raise exception 'Unbekannte Laufzeit'; end if;
  if p_kind in ('spieltag', 'saisonende') and p_season is null then raise exception 'Für diese Laufzeit wird eine Saison gebraucht'; end if;
  if p_kind = 'spieltag' and not exists (select 1 from public.matchdays where season_id = p_season and number = p_number) then
    raise exception 'Diesen Spieltag gibt es in der Saison nicht';
  end if;
end $$;

create or replace function public.admin_save_poll(p_question text, p_options text[], p_multi boolean,
  p_vote_until text, p_vote_number int, p_show_until text, p_show_number int, p_season uuid)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_opts text[]; i int;
begin
  perform public._require_admin();
  if coalesce(btrim(p_question), '') = '' then raise exception 'Bitte eine Frage eingeben'; end if;
  if char_length(btrim(p_question)) > 200 then raise exception 'Die Frage ist zu lang (höchstens 200 Zeichen)'; end if;
  select array_agg(btrim(o) order by n) into v_opts
    from unnest(p_options) with ordinality as t(o, n) where coalesce(btrim(o), '') <> '';
  if coalesce(cardinality(v_opts), 0) < 2 or cardinality(v_opts) > 10 then
    raise exception 'Bitte 2 bis 10 Antworten angeben';
  end if;
  if exists (select 1 from unnest(v_opts) o where char_length(o) > 100) then raise exception 'Eine Antwort ist zu lang (höchstens 100 Zeichen)'; end if;
  if (select count(distinct lower(o)) from unnest(v_opts) o) <> cardinality(v_opts) then raise exception 'Jede Antwort darf nur einmal vorkommen'; end if;
  perform public._check_until(p_vote_until, p_season, p_vote_number);
  perform public._check_until(p_show_until, p_season, p_show_number);
  insert into public.polls (question, multi, vote_kind, vote_season, vote_number, show_kind, show_season, show_number, created_by)
  values (btrim(p_question), coalesce(p_multi, false),
          p_vote_until, case when p_vote_until in ('spieltag', 'saisonende') then p_season end,
          case when p_vote_until = 'spieltag' then p_vote_number end,
          p_show_until, case when p_show_until in ('spieltag', 'saisonende') then p_season end,
          case when p_show_until = 'spieltag' then p_show_number end, auth.uid())
  returning id into v_id;
  for i in 1 .. cardinality(v_opts) loop
    insert into public.poll_options (poll_id, pos, label) values (v_id, i, v_opts[i]);
  end loop;
  perform public._log('umfrage_erstellt', btrim(p_question), null, jsonb_build_object('id', v_id));
  return v_id;
end $$;

create or replace function public.admin_delete_poll(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
declare v_q text;
begin
  perform public._require_admin();
  delete from public.polls where id = p_id returning question into v_q;
  if v_q is null then raise exception 'Umfrage nicht gefunden'; end if;
  perform public._log('umfrage_geloescht', v_q, jsonb_build_object('id', p_id), null);
end $$;

create or replace function public.vote_poll(p_poll bigint, p_options bigint[])
returns void language plpgsql security definer set search_path = public as $$
declare p public.polls%rowtype; v_n int;
begin
  if auth.uid() is null then raise exception 'Bitte zuerst anmelden'; end if;
  select * into p from public.polls where id = p_poll for update;
  if not found then raise exception 'Umfrage nicht gefunden'; end if;
  if not public._until_active(p.vote_kind, p.vote_season, p.vote_number, p.created_at) then
    raise exception 'Die Abstimmung ist bereits beendet';
  end if;
  if exists (select 1 from public.poll_votes where poll_id = p_poll and user_id = auth.uid()) then
    raise exception 'Du hast bei dieser Umfrage schon abgestimmt';
  end if;
  select count(distinct o) into v_n from unnest(p_options) o;
  if v_n < 1 then raise exception 'Bitte mindestens eine Antwort wählen'; end if;
  if v_n <> cardinality(p_options) then raise exception 'Jede Antwort nur einmal wählen'; end if;
  if not p.multi and v_n > 1 then raise exception 'Bei dieser Umfrage ist nur eine Antwort erlaubt'; end if;
  if exists (select 1 from unnest(p_options) o where not exists (select 1 from public.poll_options x where x.id = o and x.poll_id = p_poll)) then
    raise exception 'Unbekannte Antwort';
  end if;
  insert into public.poll_votes (poll_id, option_id, user_id) select p_poll, o, auth.uid() from unnest(p_options) o;
end $$;

-- Umfragen für die Zeitung; mit p_all (nur Administrator) auch abgelaufene
create or replace function public.polls_feed(p_all boolean default false)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v jsonb;
begin
  if auth.uid() is null then raise exception 'Bitte zuerst anmelden'; end if;
  if p_all then perform public._require_admin(); end if;
  select coalesce(jsonb_agg(x order by (x->>'created_at') desc), '[]'::jsonb) into v from (
    select jsonb_build_object(
      'id', p.id, 'question', p.question, 'multi', p.multi, 'created_at', p.created_at,
      'vote_kind', p.vote_kind, 'vote_number', p.vote_number, 'show_kind', p.show_kind, 'show_number', p.show_number,
      'voting_open', public._until_active(p.vote_kind, p.vote_season, p.vote_number, p.created_at),
      'visible', public._until_active(p.show_kind, p.show_season, p.show_number, p.created_at),
      'voters', (select count(distinct user_id) from public.poll_votes v where v.poll_id = p.id),
      'has_voted', exists (select 1 from public.poll_votes v where v.poll_id = p.id and v.user_id = auth.uid()),
      'my_options', coalesce((select jsonb_agg(option_id) from public.poll_votes v where v.poll_id = p.id and v.user_id = auth.uid()), '[]'::jsonb),
      'options', (select jsonb_agg(jsonb_build_object('id', o.id, 'label', o.label,
                    'votes', (select count(*) from public.poll_votes v where v.option_id = o.id)) order by o.pos)
                    from public.poll_options o where o.poll_id = p.id)) as x
      from public.polls p
     where p_all
        or public._until_active(p.show_kind, p.show_season, p.show_number, p.created_at)
        or public._until_active(p.vote_kind, p.vote_season, p.vote_number, p.created_at)
  ) t;
  return v;
end $$;

-- Aufräumen bei jeder Auswertung: abgelaufene Meldungen und Umfragen
create or replace function public._cleanup_news(p_matchday uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from public.news n
   where public._until_gone(n.until_kind, n.until_season, n.until_number, n.created_at, p_matchday);
  delete from public.polls p
   where public._until_gone(p.show_kind, p.show_season, p.show_number, p.created_at, p_matchday)
     and not public._until_active(p.vote_kind, p.vote_season, p.vote_number, p.created_at);
end $$;

-- =====================================================================
-- 6. Automatische Auswertung täglich um 20:05 Uhr deutscher Zeit
-- =====================================================================
create or replace function public._require_admin()
returns void language plpgsql stable security definer set search_path = public as $$
begin
  if coalesce(current_setting('app.cron', true), '') = 'on' then return; end if;
  if not public.is_admin() then
    raise exception 'Nur für Administratoren';
  end if;
end $$;

create or replace function public._cron_evaluate(p_force boolean default false)
returns int language plpgsql security definer set search_path = public as $$
declare d record; v_n int := 0;
begin
  if not p_force and extract(hour from now() at time zone 'Europe/Berlin') <> 20 then return 0; end if;
  for d in select md.id from public.matchdays md join public.seasons s on s.id = md.season_id
            where s.status = 'laufend' and md.evaluated_at is null and md.deadline <= now()
            order by md.deadline, md.number loop
    begin
      perform set_config('app.cron', 'on', true);
      perform public.admin_evaluate_matchday(d.id);
      perform set_config('app.cron', 'off', true);
      v_n := v_n + 1;
    exception when others then
      perform set_config('app.cron', 'off', true);
      raise warning 'Automatische Auswertung von % fehlgeschlagen: %', d.id, sqlerrm;
    end;
  end loop;
  return v_n;
end $$;

-- =====================================================================
-- 7. Rechte
-- =====================================================================
revoke execute on function public._until_active(text, uuid, int, timestamptz) from public, anon, authenticated;
revoke execute on function public._until_gone(text, uuid, int, timestamptz, uuid) from public, anon, authenticated;
revoke execute on function public._registration_open() from public, anon, authenticated;
revoke execute on function public._planning_season() from public, anon, authenticated;
revoke execute on function public._apply_registration(uuid, boolean) from public, anon, authenticated;
revoke execute on function public._auto_register(uuid) from public, anon, authenticated;
revoke execute on function public._ai_submit(uuid) from public, anon, authenticated;
revoke execute on function public._check_until(text, uuid, int) from public, anon, authenticated;
revoke execute on function public._cleanup_news(uuid) from public, anon, authenticated;
revoke execute on function public._cron_evaluate(boolean) from public, anon, authenticated;
revoke execute on function public._require_admin() from public, anon, authenticated;
revoke execute on function public.register_club(uuid, boolean) from public, anon;
revoke execute on function public.admin_create_season(text) from public, anon;
revoke execute on function public.admin_finish_season(uuid) from public, anon;
revoke execute on function public.admin_set_club_ai(uuid, boolean) from public, anon;
revoke execute on function public.admin_generate_schedule(uuid, date, int[], time, boolean) from public, anon;
revoke execute on function public.admin_save_poll(text, text[], boolean, text, int, text, int, uuid) from public, anon;
revoke execute on function public.admin_delete_poll(bigint) from public, anon;
revoke execute on function public.vote_poll(bigint, bigint[]) from public, anon;
revoke execute on function public.polls_feed(boolean) from public, anon;
grant execute on function public.register_club(uuid, boolean) to authenticated;
grant execute on function public.admin_create_season(text) to authenticated;
grant execute on function public.admin_finish_season(uuid) to authenticated;
grant execute on function public.admin_set_club_ai(uuid, boolean) to authenticated;
grant execute on function public.admin_generate_schedule(uuid, date, int[], time, boolean) to authenticated;
grant execute on function public.admin_save_poll(text, text[], boolean, text, int, text, int, uuid) to authenticated;
grant execute on function public.admin_delete_poll(bigint) to authenticated;
grant execute on function public.vote_poll(bigint, bigint[]) to authenticated;
grant execute on function public.polls_feed(boolean) to authenticated;
