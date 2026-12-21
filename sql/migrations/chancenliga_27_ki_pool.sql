-- =====================================================================
-- Chancenliga 2.0, Teil 1: Internationaler KI-Pool
-- Internationale KI-Vereine gehören zu keinem Ligasystem und spielen nur Champions League.
-- Freie CL-Plätze werden pro Saison zufällig aus den aktiven Pool-Vereinen gezogen.
-- Startbestand: 9 Vereine (beschlossen am 21.12.2026). Mehrfach ausführbar.
-- =====================================================================

alter table public.clubs add column if not exists international boolean not null default false;
alter table public.clubs add column if not exists pool_active boolean not null default true;
alter table public.clubs drop constraint if exists clubs_international_ki;
alter table public.clubs add constraint clubs_international_ki
  check (not international or (is_ai and manager_id is null and system_id is null and not registered));

-- Startbestand (nur einfügen, was es noch nicht gibt)
insert into public.clubs (short_name, name, colors, nick, nick_genus, is_ai, international)
select v.short_name, v.name, v.colors, v.nick, v.genus, true, true
  from (values
    ('IKL', 'Inter K.I. Land',     array['#0a3d91', '#000000'], 'die Nerazzurri', 'pl'),
    ('FKL', 'FC K.I. Lona',        array['#a50044', '#004d98'], 'die Katalanen',  'pl'),
    ('RKD', 'Real K.I. Drid',      array['#ffffff', '#d4af37'], 'die Königlichen', 'pl'),
    ('PSK', 'Paris Saint-K.I.',    array['#0b1f4b', '#d0021b'], 'die Pariser',    'pl'),
    ('MKT', 'Manchester K.I. Ty',  array['#6cabdd', '#ffffff'], 'die Citizens',   'pl'),
    ('JKR', 'Juventus K.I. Rin',   array['#000000', '#ffffff'], 'die Alte Dame',  'f'),
    ('BKS', 'Benfica K.I. Ssabon', array['#e2001a', '#ffffff'], 'die Adler',      'pl'),
    ('CKS', 'Celtic K.I. Sgow',    array['#018749', '#ffffff'], 'die Bhoys',      'pl'),
    ('AKN', 'Arsenal K.I. Ndon',   array['#ef0107', '#ffffff'], 'die Gunners',    'pl')
  ) as v(short_name, name, colors, nick, genus)
 where not exists (select 1 from public.clubs c where c.short_name = v.short_name or lower(c.name) = lower(v.name));

-- Zieht p_n verschiedene aktive Pool-Vereine, ohne die ausgeschlossenen
create or replace function public._ki_pool_draw(p_n int, p_exclude uuid[] default '{}')
returns uuid[] language plpgsql volatile security definer set search_path = public as $$
declare v uuid[];
begin
  if coalesce(p_n, 0) <= 0 then return '{}'; end if;
  select array_agg(id) into v from (
    select id from public.clubs
     where international and pool_active and not (id = any(coalesce(p_exclude, '{}')))
     order by random() limit p_n) z;
  if coalesce(cardinality(v), 0) < p_n then
    raise exception 'Im internationalen KI-Pool sind nur % aktive Vereine frei, gebraucht werden %', coalesce(cardinality(v), 0), p_n;
  end if;
  return v;
end $$;

-- Verwaltung (nur Haupt-Admin)
create or replace function public.admin_ki_pool()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'short_name', c.short_name, 'colors', c.colors,
           'nick', c.nick, 'nick_genus', c.nick_genus, 'logo_path', c.logo_path, 'active', c.pool_active) order by c.name), '[]')
    from public.clubs c where c.international and public.is_admin();
$$;

-- Anlegen (p_club null) oder ändern. Name, Kürzel und Farben wie bei allen Vereinen geprüft.
create or replace function public.admin_ki_pool_save(p_club uuid, p_name text, p_short text, p_colors text[],
                                                     p_nick text default null, p_genus text default null, p_active boolean default true)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := p_club; v_short text := upper(btrim(coalesce(p_short, ''))); v_nick text := nullif(btrim(coalesce(p_nick, '')), '');
begin
  perform public._require_admin();
  if v_id is not null and not exists (select 1 from public.clubs where id = v_id and international) then
    raise exception 'Kein Verein aus dem internationalen KI-Pool';
  end if;
  perform public._check_club(btrim(p_name), v_short, p_colors, v_id);
  if v_nick is not null and (char_length(v_nick) not between 2 and 30 or p_genus not in ('m', 'f', 'n', 'pl')) then
    raise exception 'Der Spitzname braucht 2 bis 30 Zeichen und ein Geschlecht';
  end if;
  if v_id is null then
    insert into public.clubs (short_name, name, colors, nick, nick_genus, is_ai, international, pool_active)
    values (v_short, btrim(p_name), p_colors, v_nick, case when v_nick is null then null else p_genus end, true, true, coalesce(p_active, true))
    returning id into v_id;
    perform public._log('ki_pool_neu', format('Internationaler KI-Verein „%s“ angelegt', btrim(p_name)), null, jsonb_build_object('club_id', v_id));
  else
    perform public._log('ki_pool_geaendert', format('Internationaler KI-Verein „%s“ geändert', btrim(p_name)),
      (select jsonb_build_object('name', name, 'short_name', short_name, 'colors', colors, 'nick', nick, 'active', pool_active) from public.clubs where id = v_id),
      jsonb_build_object('name', btrim(p_name), 'short_name', v_short, 'colors', p_colors, 'nick', v_nick, 'active', coalesce(p_active, true)));
    update public.clubs set name = btrim(p_name), short_name = v_short, colors = p_colors, nick = v_nick,
           nick_genus = case when v_nick is null then null else p_genus end, pool_active = coalesce(p_active, true)
     where id = v_id;
  end if;
  return v_id;
end $$;

-- Ein-Klick-Spielplan: Der Liga-KI-Verein für ungerade Vereinszahlen kommt nie aus dem internationalen Pool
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
       where c.is_ai and not c.international
         and not exists (select 1 from public.season_clubs sc join public.seasons z on z.id = sc.season_id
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

-- Internationale Vereine kommen nie in eine Liga-Saison
create or replace function public._no_international_in_season()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.clubs where id = new.club_id and international) then
    raise exception 'Internationale KI-Vereine spielen nur in der Champions League';
  end if;
  return new;
end $$;
drop trigger if exists season_clubs_no_international on public.season_clubs;
create trigger season_clubs_no_international before insert on public.season_clubs
  for each row execute function public._no_international_in_season();

-- ---------- Rechte ----------
revoke all on function public._ki_pool_draw(int, uuid[]), public._no_international_in_season() from public, anon, authenticated;
revoke all on function public.admin_ki_pool(), public.admin_ki_pool_save(uuid, text, text, text[], text, text, boolean) from public, anon;
grant execute on function public.admin_ki_pool(), public.admin_ki_pool_save(uuid, text, text, text[], text, text, boolean) to authenticated;
