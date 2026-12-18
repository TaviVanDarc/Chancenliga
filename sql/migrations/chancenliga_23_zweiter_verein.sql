-- =====================================================================
-- Chancenliga 1.5, Teil 4: zweiter Verein pro Konto
-- Höchstens zwei Vereine pro Konto, je Ligasystem einer (also nur in parallelen Systemen).
-- Der zweite Verein wird beantragt (neu gründen oder freien Verein übernehmen), der Admin entscheidet.
-- Jeder Verein hat ein Heimsystem (clubs.system_id); ohne Saison entscheidet es, wo er startet.
-- Mehrfach ausführbar.
-- =====================================================================

alter table public.clubs add column if not exists system_id uuid references public.league_systems(id);
alter table public.clubs drop constraint if exists clubs_manager_id_key;
create index if not exists clubs_manager on public.clubs (manager_id) where manager_id is not null;

-- Ligasystem eines Vereins: aus seiner letzten Saison, sonst Heimsystem, sonst erstes System
create or replace function public._club_system(p_club uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select coalesce(
    (select l.system_id from public.season_clubs sc join public.seasons s on s.id = sc.season_id
       join public.leagues l on l.id = s.league_id where sc.club_id = p_club
      order by case s.status when 'laufend' then 0 when 'planung' then 1 else 2 end, coalesce(s.start_at, s.created_at) desc limit 1),
    (select system_id from public.clubs where id = p_club),
    (select id from public.league_systems order by sort, created_at limit 1));
$$;

-- Regel in der Datenbank: höchstens zwei Vereine je Manager, nie zwei im selben System
create or replace function public._trg_club_managers()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_other uuid; v_n int; v_sys uuid;
begin
  if new.manager_id is null or (tg_op = 'UPDATE' and new.manager_id is not distinct from old.manager_id
                                and new.system_id is not distinct from old.system_id) then
    return new;
  end if;
  select count(*), min(id::text)::uuid into v_n, v_other from public.clubs where manager_id = new.manager_id and id <> new.id;
  if v_n >= 2 then raise exception 'Höchstens zwei Vereine pro Konto'; end if;
  if v_n = 1 then
    v_sys := coalesce(
      (select l.system_id from public.season_clubs sc join public.seasons s on s.id = sc.season_id
         join public.leagues l on l.id = s.league_id where sc.club_id = new.id
        order by case s.status when 'laufend' then 0 when 'planung' then 1 else 2 end, coalesce(s.start_at, s.created_at) desc limit 1),
      new.system_id, (select id from public.league_systems order by sort, created_at limit 1));
    if v_sys = public._club_system(v_other) then
      raise exception 'Pro Ligasystem nur ein Verein: der zweite Verein muss in einem anderen Ligasystem spielen';
    end if;
  end if;
  return new;
end $$;
drop trigger if exists club_managers on public.clubs;
create trigger club_managers before insert or update of manager_id, system_id on public.clubs
  for each row execute function public._trg_club_managers();

-- Ohne Vereinsangabe: nur eindeutig, wenn man genau einen Verein hat
create or replace function public._resolve_club(p_club uuid)
returns uuid language plpgsql stable security definer set search_path = public as $$
declare v_club uuid; v_n int;
begin
  if auth.uid() is null then raise exception 'Bitte zuerst anmelden'; end if;
  if p_club is null then
    select count(*), min(id::text)::uuid into v_n, v_club from public.clubs where manager_id = auth.uid();
    if v_n = 0 then raise exception 'Dir ist kein Verein zugeordnet'; end if;
    if v_n > 1 then raise exception 'Bitte wähle zuerst den Verein'; end if;
    return v_club;
  end if;
  if public.is_admin() or exists (select 1 from public.clubs where id = p_club and manager_id = auth.uid()) then
    return p_club;
  end if;
  raise exception 'Keine Berechtigung für diesen Verein';
end $$;

-- Anmeldung: in die unterste Liga des Systems, in dem der Verein spielt (bzw. seines Heimsystems)
create or replace function public._apply_registration(p_club uuid, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
declare v_s uuid;
begin
  update public.clubs set registered = p_on where id = p_club;
  if p_on then
    select s.id into v_s from public.seasons s
      join public.leagues l on l.id = s.league_id
     where s.status = 'planung' and l.system_id = public._club_system(p_club)
       and not exists (select 1 from public.matchdays d where d.season_id = s.id)
     order by s.created_at desc, l.level desc limit 1;
    -- Spielzeit in Planung, aber noch keine Saison in diesem System: unterste Liga des Systems anlegen
    if v_s is null and exists (select 1 from public.periods where status = 'planung') then
      insert into public.seasons (name, league_id, period_id)
      select p.name, (select l.id from public.leagues l where l.system_id = public._club_system(p_club) order by l.level desc limit 1), p.id
        from public.periods p where p.status = 'planung' order by p.created_at desc limit 1
      returning id into v_s;
    end if;
    if v_s is null then v_s := public._planning_season(); end if;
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

-- Heimsystem eines Vereins festlegen (Haupt-Admin), z. B. für neue Spieler bei mehreren Systemen
create or replace function public.admin_set_club_system(p_club uuid, p_system uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_old uuid;
begin
  perform public._require_admin();
  select system_id into v_old from public.clubs where id = p_club;
  if not found then raise exception 'Verein nicht gefunden'; end if;
  if p_system is not null and not exists (select 1 from public.league_systems where id = p_system) then
    raise exception 'Ligasystem nicht gefunden';
  end if;
  update public.clubs set system_id = p_system where id = p_club;
  perform public._log('heimsystem', 'Heimsystem des Vereins geändert',
    jsonb_build_object('club_id', p_club, 'system_id', v_old), jsonb_build_object('club_id', p_club, 'system_id', p_system));
end $$;

-- ---------- Anträge: Übernahme (auch als zweiter Verein) oder neuer zweiter Verein ----------
alter table public.club_requests alter column club_id drop not null;
alter table public.club_requests add column if not exists kind text not null default 'uebernahme';
alter table public.club_requests add column if not exists new_name text;
alter table public.club_requests add column if not exists new_short text;
alter table public.club_requests add column if not exists new_colors text[];
alter table public.club_requests add column if not exists system_id uuid references public.league_systems(id);
alter table public.club_requests drop constraint if exists club_requests_kind_check;
alter table public.club_requests add constraint club_requests_kind_check check (
  (kind = 'uebernahme' and club_id is not null) or (kind = 'neu' and new_name is not null and new_short is not null and system_id is not null));

create or replace function public.request_club(p_club uuid)
returns void language plpgsql security definer set search_path = public as $$
declare c public.clubs%rowtype; v_name text; v_n int; v_own uuid;
begin
  if auth.uid() is null then raise exception 'Bitte melde dich an'; end if;
  select count(*), min(id::text)::uuid into v_n, v_own from public.clubs where manager_id = auth.uid();
  if v_n >= 2 then raise exception 'Du hast schon zwei Vereine'; end if;
  select * into c from public.clubs where id = p_club;
  if not found then raise exception 'Verein nicht gefunden'; end if;
  if c.is_ai then raise exception 'Der KI-Verein kann nicht übernommen werden'; end if;
  if c.manager_id is not null then raise exception 'Dieser Verein hat bereits einen Manager'; end if;
  if v_n = 1 and public._club_system(p_club) = public._club_system(v_own) then
    raise exception 'Pro Ligasystem nur ein Verein: dieser Verein spielt im selben System wie deiner';
  end if;
  if exists (select 1 from public.club_requests where user_id = auth.uid() and status = 'offen') then
    raise exception 'Du hast bereits einen offenen Antrag';
  end if;
  insert into public.club_requests (user_id, club_id) values (auth.uid(), p_club);
  select display_name into v_name from public.profiles where user_id = auth.uid();
  perform public._push_add(a.user_id, 'registrierung', 'v:' || auth.uid() || ':' || p_club,
                           case when v_n = 1 then 'Antrag auf zweiten Verein' else 'Antrag auf Vereinsübernahme' end,
                           format('%s möchte %s übernehmen.', v_name, c.name), './#admin')
     from public._admin_push_targets(auth.uid()) a;
end $$;

-- Zweiten Verein neu gründen (Antrag); nur wer schon genau einen Verein hat, und nur in einem anderen System
create or replace function public.request_second_club(p_name text, p_short text, p_colors text[], p_system uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_n int; v_own uuid; v_name text;
begin
  if auth.uid() is null then raise exception 'Bitte melde dich an'; end if;
  select count(*), min(id::text)::uuid into v_n, v_own from public.clubs where manager_id = auth.uid();
  if v_n = 0 then raise exception 'Gründe zuerst deinen ersten Verein'; end if;
  if v_n >= 2 then raise exception 'Du hast schon zwei Vereine'; end if;
  if not exists (select 1 from public.league_systems where id = p_system) then raise exception 'Ligasystem nicht gefunden'; end if;
  if p_system = public._club_system(v_own) then
    raise exception 'Pro Ligasystem nur ein Verein: wähle ein anderes Ligasystem';
  end if;
  perform public._check_club(p_name, p_short, p_colors);
  if exists (select 1 from public.club_requests where user_id = auth.uid() and status = 'offen') then
    raise exception 'Du hast bereits einen offenen Antrag';
  end if;
  insert into public.club_requests (user_id, kind, new_name, new_short, new_colors, system_id)
  values (auth.uid(), 'neu', btrim(p_name), p_short, p_colors, p_system);
  select display_name into v_name from public.profiles where user_id = auth.uid();
  perform public._push_add(a.user_id, 'registrierung', 'n:' || auth.uid() || ':' || p_short, 'Antrag auf zweiten Verein',
                           format('%s möchte %s gründen (%s).', v_name, btrim(p_name), (select name from public.league_systems where id = p_system)),
                           './#admin')
     from public._admin_push_targets(auth.uid()) a;
end $$;

create or replace function public.admin_decide_club_request(p_id bigint, p_accept boolean, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
declare r public.club_requests%rowtype; v_club uuid;
begin
  perform public._require_admin();
  select * into r from public.club_requests where id = p_id for update;
  if not found or r.status <> 'offen' then raise exception 'Antrag nicht gefunden oder schon entschieden'; end if;
  if not coalesce(p_accept, false) then
    update public.club_requests set status = 'abgelehnt', reason = nullif(btrim(p_reason), ''), decided_at = now() where id = p_id;
    perform public._log('vereinsantrag_abgelehnt', coalesce(nullif(btrim(p_reason), ''), 'Antrag abgelehnt'),
      null, jsonb_build_object('user_id', r.user_id, 'club_id', r.club_id, 'kind', r.kind, 'name', r.new_name));
    return;
  end if;
  if (select count(*) from public.clubs where manager_id = r.user_id) >= 2 then raise exception 'Das Mitglied hat schon zwei Vereine'; end if;
  if r.kind = 'neu' then
    perform public._check_club(r.new_name, r.new_short, r.new_colors);
    insert into public.clubs (short_name, name, manager_id, colors, system_id)
    values (r.new_short, r.new_name, r.user_id, r.new_colors, r.system_id) returning id into v_club;
    update public.club_requests set club_id = v_club where id = p_id;
  else
    v_club := r.club_id;
    if (select manager_id from public.clubs where id = v_club) is not null then raise exception 'Der Verein hat inzwischen einen Manager'; end if;
    update public.clubs set manager_id = r.user_id where id = v_club;
    update public.club_requests set status = 'abgelehnt', reason = 'Verein wurde vergeben', decided_at = now()
     where club_id = v_club and status = 'offen' and id <> p_id;
  end if;
  perform public._auto_register(v_club);
  update public.club_requests set status = 'angenommen', reason = nullif(btrim(p_reason), ''), decided_at = now() where id = p_id;
  perform public._log(case when r.kind = 'neu' then 'zweiter_verein' else 'verein_uebernommen' end,
    coalesce(nullif(btrim(p_reason), ''), 'Antrag angenommen'),
    jsonb_build_object('club_id', v_club, 'manager_id', null),
    jsonb_build_object('club_id', v_club, 'manager_id', r.user_id, 'kind', r.kind));
end $$;

drop function if exists public.admin_club_requests();
create or replace function public.admin_club_requests()
returns table (id bigint, user_id uuid, display_name text, email text, club_id uuid, club_name text, created_at timestamptz,
               kind text, system_name text, own_clubs text)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public._require_admin();
  return query
    select r.id, r.user_id, p.display_name, u.email::text, r.club_id, coalesce(c.name, r.new_name), r.created_at,
           r.kind, (select y.name from public.league_systems y where y.id = coalesce(r.system_id, public._club_system(r.club_id))),
           (select string_agg(o.name, ', ') from public.clubs o where o.manager_id = r.user_id)
      from public.club_requests r
      join public.profiles p on p.user_id = r.user_id
      join auth.users u on u.id = r.user_id
      left join public.clubs c on c.id = r.club_id
     where r.status = 'offen'
     order by r.created_at;
end $$;

drop function if exists public.my_club_request();
create or replace function public.my_club_request()
returns table (id bigint, club_id uuid, status text, reason text, created_at timestamptz, decided_at timestamptz, kind text, new_name text)
language sql stable security definer set search_path = public as $$
  select r.id, r.club_id, r.status, r.reason, r.created_at, r.decided_at, r.kind, r.new_name
    from public.club_requests r where r.user_id = auth.uid()
   order by r.created_at desc limit 1;
$$;

-- Vorbereitung der Spielzeit: neue Vereine starten in ihrem Heimsystem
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
         coalesce(ps.system_id, c.system_id, (select id from public.league_systems order by sort, created_at limit 1)),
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

-- ---------- Rechte ----------
revoke all on function public._club_system(uuid), public._trg_club_managers() from public, anon, authenticated;
revoke all on function public.admin_set_club_system(uuid, uuid), public.request_second_club(text, text, text[], uuid),
  public.admin_club_requests(), public.my_club_request() from public, anon;
grant execute on function public.admin_set_club_system(uuid, uuid), public.request_second_club(text, text, text[], uuid),
  public.admin_club_requests(), public.my_club_request() to authenticated;
