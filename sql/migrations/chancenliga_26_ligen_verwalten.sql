-- =====================================================================
-- Chancenliga 1.5, Teil 7: Ligasysteme und Ligen von Hand anlegen (Haupt-Admin)
-- Ein neues System beginnt mit seiner obersten Liga; weitere Ligen kommen darunter.
-- (Ligen entstehen außerdem automatisch bei mehr als 14 Vereinen, siehe Migration 22.) Mehrfach ausführbar.
-- =====================================================================

create or replace function public.admin_create_system(p_name text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_name text := btrim(coalesce(p_name, '')); v_sys uuid;
begin
  perform public._require_admin();
  if char_length(v_name) not between 2 and 40 then raise exception 'Der Name braucht 2 bis 40 Zeichen'; end if;
  if exists (select 1 from public.league_systems where lower(name) = lower(v_name))
     or exists (select 1 from public.leagues where lower(name) = lower(v_name)) then
    raise exception 'Diesen Namen gibt es schon';
  end if;
  insert into public.league_systems (name, sort) values (v_name, coalesce((select max(sort) from public.league_systems), 0) + 1)
  returning id into v_sys;
  insert into public.leagues (system_id, name, level) values (v_sys, v_name, 1);
  perform public._log('system_angelegt', format('Ligasystem „%s“ angelegt', v_name), null, jsonb_build_object('system_id', v_sys));
  return v_sys;
end $$;

create or replace function public.admin_create_league(p_system uuid, p_name text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_name text := btrim(coalesce(p_name, '')); v_id uuid; v_level int;
begin
  perform public._require_admin();
  if not exists (select 1 from public.league_systems where id = p_system) then raise exception 'Ligasystem nicht gefunden'; end if;
  if char_length(v_name) not between 2 and 40 then raise exception 'Der Name braucht 2 bis 40 Zeichen'; end if;
  if exists (select 1 from public.leagues where lower(name) = lower(v_name)) then raise exception 'Diesen Namen hat schon eine andere Liga'; end if;
  select coalesce(max(level), 0) + 1 into v_level from public.leagues where system_id = p_system;
  insert into public.leagues (system_id, name, level) values (p_system, v_name, v_level) returning id into v_id;
  perform public._log('liga_angelegt', format('Liga „%s“ angelegt (Ebene %s)', v_name, v_level), null,
    jsonb_build_object('league_id', v_id, 'system_id', p_system, 'level', v_level));
  return v_id;
end $$;

-- Für die Verwaltung: Systeme mit Ligen, Admins und Vereinen der offenen Spielzeit
create or replace function public.admin_leagues()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public._require_admin();
  return coalesce((select jsonb_agg(jsonb_build_object('id', y.id, 'name', y.name,
    'leagues', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'level', l.level,
        'admins', coalesce((select jsonb_agg(jsonb_build_object('user_id', p.user_id, 'name', p.display_name) order by p.display_name)
                              from public.league_admins a join public.profiles p on p.user_id = a.user_id where a.league_id = l.id), '[]'))
        order by l.level) from public.leagues l where l.system_id = y.id), '[]')) order by y.sort, y.created_at)
    from public.league_systems y), '[]');
end $$;

-- Spielzeit in Planung für die Verwaltung: Saisons je Liga mit Vereinen, Auf-/Abstieg, Spielplan-Stand
create or replace function public.admin_period_overview()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_period uuid := public._open_period();
begin
  perform public._require_admin();
  if v_period is null then return null; end if;
  return jsonb_build_object(
    'period', (select to_jsonb(p) from public.periods p where p.id = v_period),
    'seasons', coalesce((select jsonb_agg(jsonb_build_object(
        'id', s.id, 'status', s.status, 'league_id', l.id, 'league', l.name, 'level', l.level, 'system_id', l.system_id,
        'promote', s.promote, 'relegate', s.relegate,
        'matchdays', (select count(*) from public.matchdays d where d.season_id = s.id),
        'final', (select max(d.deadline) from public.matchdays d where d.season_id = s.id),
        'clubs', coalesce((select jsonb_agg(sc.club_id) from public.season_clubs sc where sc.season_id = s.id), '[]'))
        order by l.system_id, l.level)
      from public.seasons s join public.leagues l on l.id = s.league_id where s.period_id = v_period), '[]'));
end $$;

revoke all on function public.admin_create_system(text), public.admin_create_league(uuid, text), public.admin_leagues(),
  public.admin_period_overview() from public, anon;
grant execute on function public.admin_create_system(text), public.admin_create_league(uuid, text), public.admin_leagues(),
  public.admin_period_overview() to authenticated;

-- Meldungen mit Liga; „bis zur nächsten Auswertung“ meint bei Liga-Meldungen die Auswertung dieser Liga
create or replace view public.v_news as
select n.id, n.title, n.body, n.created_at, n.updated_at, n.until_kind, n.until_season, n.until_number,
       case n.until_kind
         when 'dauerhaft' then true
         when 'auswertung' then not exists (select 1 from public.matchdays d join public.seasons s on s.id = d.season_id
                                             where d.evaluated_at > n.created_at and (n.league_id is null or s.league_id = n.league_id))
         when 'spieltag' then not exists (select 1 from public.matchdays d where d.season_id = n.until_season
                                             and d.number = n.until_number and d.evaluated_at is not null)
         when 'saisonende' then coalesce((select s.status from public.seasons s where s.id = n.until_season) <> 'beendet', true)
       end as active,
       n.league_id
  from public.news n;

-- Fragenkatalog lesen: auch Liga-Admins
create or replace function public.admin_interview_catalog()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- lesen dürfen auch Liga-Admins (zum Ansetzen von Interviews); ändern nur der Haupt-Admin
  if not (public.is_admin() or exists (select 1 from public.league_admins where user_id = auth.uid())) then
    raise exception 'Nur für Administratoren';
  end if;
  return jsonb_build_object(
    'questions', coalesce((select jsonb_agg(to_jsonb(q) order by q.kind, q.sort, q.id) from public.interview_questions q where q.kind <> 'admin'), '[]'),
    'answers', coalesce((select jsonb_agg(to_jsonb(a) order by a.question_id, a.sort, a.id) from public.interview_answers a
                          join public.interview_questions q on q.id = a.question_id where q.kind <> 'admin'), '[]'),
    'texts', coalesce((select jsonb_agg(to_jsonb(t) order by t.grp, t.part desc, t.typ, t.outcome, t.id) from public.interview_texts t), '[]'));
end $function$;

-- Liga-Admins lesen die Teilnehmer ihrer Liga (Bonus, Versäumnisse, Status).
-- Abgaben und Buchungen bleiben wie bisher nur für Haupt-Admin und eigenen Verein lesbar.
drop policy if exists read_season_clubs on public.season_clubs;
create policy read_season_clubs on public.season_clubs for select using (
  public.is_admin()
  or club_id in (select public.my_club_ids())
  or public.is_league_admin((select s.league_id from public.seasons s where s.id = season_clubs.season_id))
);
