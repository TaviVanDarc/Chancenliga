-- Testhilfen (nur lokal)
create schema t;
create table t.results (id serial, name text, ok boolean, detail text);

insert into auth.users (email) values
  ('admin@x.de'), ('bmg@x.de'), ('s04@x.de'), ('bvb@x.de'), ('koe@x.de'),
  ('t1@x.de'), ('t2@x.de'), ('t3@x.de');
update public.profiles set is_admin = true
 where user_id = (select id from auth.users where email = 'admin@x.de');
insert into public.clubs (short_name, name) values ('T1','Test 1'), ('T2','Test 2'), ('T3','Test 3');

create function t.u(p text) returns uuid language sql as $$ select id from auth.users where email = p || '@x.de' $$;
create function t.c(p text) returns uuid language sql as $$ select id from public.clubs where short_name = p $$;

create function t.as_(p_user text, p_sql text) returns text language plpgsql as $$
declare v text;
begin
  begin
    perform set_config('request.jwt.claim.sub', coalesce(t.u(p_user)::text, ''), true);
    perform set_config('role', 'authenticated', true);
    execute p_sql into v;
    perform set_config('role', 'postgres', true);
    return coalesce(nullif(v, ''), 'OK');
  exception when others then
    return 'ERR: ' || sqlerrm;
  end;
end $$;

create function t.check(p_name text, p_ok boolean, p_detail text default '') returns void language plpgsql as $$
begin
  insert into t.results (name, ok, detail) values (p_name, coalesce(p_ok, false), p_detail);
  if not coalesce(p_ok, false) then raise notice 'FAIL % %', p_name, p_detail; end if;
end $$;

create function t.md(p_season uuid, k int) returns uuid language sql as $$
  select id from public.matchdays where season_id = p_season and number = k $$;
create function t.m(p_season uuid, k int, p_club text) returns uuid language sql as $$
  select m.id from public.matches m join public.matchdays d on d.id = m.matchday_id
   where d.season_id = p_season and d.number = k and t.c(p_club) in (m.home_club_id, m.away_club_id) $$;
create function t.opp(p_season uuid, k int, p_club text) returns text language sql as $$
  select c.short_name from public.matches m join public.matchdays d on d.id = m.matchday_id
    join public.clubs c on c.id = case when m.home_club_id = t.c(p_club) then m.away_club_id else m.home_club_id end
   where d.season_id = p_season and d.number = k and t.c(p_club) in (m.home_club_id, m.away_club_id) $$;
create function t.goals(p_season uuid, k int, p_club text) returns int language sql as $$
  select case when m.home_club_id = t.c(p_club) then m.home_goals else m.away_goals end
    from public.matches m join public.matchdays d on d.id = m.matchday_id
   where d.season_id = p_season and d.number = k and t.c(p_club) in (m.home_club_id, m.away_club_id) $$;
create function t.budget(p_season uuid, p_club text) returns int language sql as $$
  select public._budget_available(p_season, t.c(p_club)) $$;
create function t.total(p_season uuid, p_club text) returns int language sql as $$
  select coalesce(sum(amount),0)::int from public.budget_ledger where season_id = p_season and club_id = t.c(p_club) $$;
create function t.sub(p_season uuid, k int, p_club text) returns int language sql as $$
  select chances from public.submissions where match_id = t.m(p_season, k, p_club) and club_id = t.c(p_club) $$;
create function t.sc(p_season uuid, p_club text) returns public.season_clubs language sql as $$
  select * from public.season_clubs where season_id = p_season and club_id = t.c(p_club) $$;
create function t.pts(p_season uuid, p_club text) returns int language sql as $$
  select points from public.league_table(p_season) where short_name = p_club $$;
create function t.rank(p_season uuid, p_club text) returns int language sql as $$
  select rank from public.league_table(p_season) where short_name = p_club $$;

-- Abgabe als Manager des Vereins (Kürzel klein = Benutzername)
create function t.submit(p_season uuid, k int, p_club text, n int) returns text language sql as $$
  select t.as_(lower(p_club), format('select public.submit_chances(%L, %s)::text', t.m(p_season, k, p_club), n)) $$;
create function t.del(p_season uuid, k int, p_club text) returns text language sql as $$
  select t.as_(lower(p_club), format('select public.delete_submission(%L)::text', t.m(p_season, k, p_club))) $$;

-- Spieltag auswerten: Deadline in die Vergangenheit legen, dann als Admin auswerten
create function t.eval(p_season uuid, k int) returns text language plpgsql as $$
begin
  update public.matchdays set deadline = now() - interval '1 minute' where id = t.md(p_season, k);
  return t.as_('admin', format('select public.admin_evaluate_matchday(%L)', t.md(p_season, k)));
end $$;

-- Neue Saison mit den angegebenen Vereinen; Deadline Spieltag k = jetzt + k Tage
create function t.new_season(p_name text, p_clubs text[]) returns uuid language plpgsql as $$
declare v uuid; c text; r text;
begin
  r := t.as_('admin', format('select public.admin_create_season(%L)::text', p_name));
  v := r::uuid;
  foreach c in array p_clubs loop
    r := t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', v, t.c(c)));
    if r like 'ERR%' then raise exception '%', r; end if;
  end loop;
  r := t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L, %L)::text', v, current_date + 1, '{2,5}', '20:00'));
  if r like 'ERR%' then raise exception '%', r; end if;
  r := t.as_('admin', format('select public.admin_start_season(%L)', v));
  if r like 'ERR%' then raise exception '%', r; end if;
  update public.matchdays set deadline = now() + number * interval '1 day' where season_id = v;
  return v;
end $$;

-- Alle anderen Vereine eines Spieltags geben 0 ab (bleiben aktiv)
create function t.fill_zero(p_season uuid, k int, p_except text) returns void language plpgsql as $$
declare x text;
begin
  for x in select c.short_name from public.season_clubs sc join public.clubs c on c.id = sc.club_id
            where sc.season_id = p_season and c.short_name <> p_except and t.m(p_season, k, c.short_name) is not null loop
    perform t.as_('admin', format('select public.submit_chances(%L, 0, %L)', t.m(p_season, k, x), t.c(x)));
  end loop;
end $$;
