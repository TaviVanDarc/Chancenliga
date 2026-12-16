--
-- PostgreSQL database dump
--

\restrict kBlUZXuQ1aaUamdfmFgZ3Of50CiWWaaMbb9zscIJzDiLS4YFnjF2wZZWopcnEvI

-- Dumped from database version 16.15 (Ubuntu 16.15-0ubuntu0.24.04.1)
-- Dumped by pg_dump version 16.15 (Ubuntu 16.15-0ubuntu0.24.04.1)

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: public; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA public;


--
-- Name: SCHEMA public; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA public IS 'standard public schema';


--
-- Name: _ai_submit(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._ai_submit(p_matchday uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: _apply_penalty(uuid, uuid, uuid, uuid, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._apply_penalty(p_season uuid, p_club uuid, p_match uuid, p_matchday uuid, p_number integer) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: _apply_registration(uuid, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._apply_registration(p_club uuid, p_on boolean) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: _auto_register(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._auto_register(p_club uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if public._registration_open() then perform public._apply_registration(p_club, true); end if;
end $$;


--
-- Name: _berlin_text(timestamp with time zone); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._berlin_text(p_ts timestamp with time zone) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$
  select (array['So', 'Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa'])[extract(dow from p_ts at time zone 'Europe/Berlin')::int + 1]
         || '., ' || to_char(p_ts at time zone 'Europe/Berlin', 'DD.MM.YYYY, HH24:MI') || ' Uhr';
$$;


--
-- Name: _budget_available(uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._budget_available(p_season uuid, p_club uuid) RETURNS integer
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select
    coalesce((select sum(amount) from public.budget_ledger
              where season_id = p_season and club_id = p_club), 0)
  - coalesce((select sum(s.chances)
              from public.submissions s
              join public.matches m   on m.id = s.match_id
              join public.matchdays d on d.id = m.matchday_id
              where d.season_id = p_season and d.evaluated_at is null
                and s.club_id = p_club), 0);
$$;


--
-- Name: _check_club(text, text, text[], uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._check_club(p_name text, p_short text, p_colors text[], p_except uuid DEFAULT NULL::uuid) RETURNS void
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
begin
  if p_name is null or length(btrim(p_name)) not between 2 and 40 then
    raise exception 'Der Vereinsname braucht 2 bis 40 Zeichen';
  end if;
  if p_short is null or p_short !~ '^[A-Z0-9ÄÖÜ]{2,5}$' then
    raise exception 'Das Kürzel braucht 2 bis 5 Großbuchstaben oder Ziffern (Ä, Ö, Ü erlaubt)';
  end if;
  if p_colors is null or cardinality(p_colors) not between 1 and 3
     or exists (select 1 from unnest(p_colors) c where c !~ '^#[0-9a-fA-F]{6}$') then
    raise exception 'Bitte 1 bis 3 Vereinsfarben wählen';
  end if;
  if exists (select 1 from public.clubs where lower(btrim(name)) = lower(btrim(p_name)) and id is distinct from p_except) then
    raise exception 'Diesen Vereinsnamen gibt es schon';
  end if;
  if exists (select 1 from public.clubs where short_name = p_short and id is distinct from p_except) then
    raise exception 'Dieses Kürzel gibt es schon';
  end if;
end $_$;


--
-- Name: _check_until(text, uuid, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._check_until(p_kind text, p_season uuid, p_number integer) RETURNS void
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if p_kind not in ('auswertung', 'spieltag', 'saisonende', 'dauerhaft') then raise exception 'Unbekannte Laufzeit'; end if;
  if p_kind in ('spieltag', 'saisonende') and p_season is null then raise exception 'Für diese Laufzeit wird eine Saison gebraucht'; end if;
  if p_kind = 'spieltag' and not exists (select 1 from public.matchdays where season_id = p_season and number = p_number) then
    raise exception 'Diesen Spieltag gibt es in der Saison nicht';
  end if;
end $$;


--
-- Name: _cleanup_news(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._cleanup_news(p_matchday uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  delete from public.news n
   where public._until_gone(n.until_kind, n.until_season, n.until_number, n.created_at, p_matchday);
  delete from public.polls p
   where public._until_gone(p.show_kind, p.show_season, p.show_number, p.created_at, p_matchday)
     and not public._until_active(p.vote_kind, p.vote_season, p.vote_number, p.created_at);
end $$;


--
-- Name: _club_vars(text, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._club_vars(p_role text, p_club uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
declare c public.clubs%rowtype; art text[];
begin
  select * into c from public.clubs where id = p_club;
  if c.nick is null then
    return jsonb_build_object(p_role, c.name, p_role || 'n', c.name, p_role || 'a', c.name,
      p_role || 'd', c.name, p_role || 'g', 'von ' || c.name, p_role || 'p', '0');
  end if;
  art := case c.nick_genus when 'm' then array['der', 'den', 'dem', 'des']
                           when 'f' then array['die', 'die', 'der', 'der']
                           when 'n' then array['das', 'das', 'dem', 'des']
                           else array['die', 'die', 'den', 'der'] end;
  return jsonb_build_object(p_role, c.name,
    p_role || 'n', art[1] || ' ' || c.nick, p_role || 'a', art[2] || ' ' || c.nick,
    -- Dativ Mehrzahl: „den Geißböcken“ (nicht bei -n oder -s); Genitiv männlich/sächlich: „des Teams“ (nicht bei Abkürzungen)
    p_role || 'd', art[3] || ' ' || c.nick || case when c.nick_genus = 'pl' and c.nick !~ '[nsNS]$' then 'n' else '' end,
    p_role || 'g', art[4] || ' ' || c.nick || case when c.nick_genus in ('m', 'n') and c.nick !~ '[sxzßSXZ]$' and c.nick <> upper(c.nick) then 's' else '' end,
    p_role || 'p', case when c.nick_genus = 'pl' then '1' else '0' end);
end $_$;


--
-- Name: _cron_evaluate(boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._cron_evaluate(p_force boolean DEFAULT false) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: _derby_level(uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._derby_level(p_a uuid, p_b uuid) RETURNS integer
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select min(rank) from public.club_derbies
   where (club_id = p_a and rival_id = p_b) or (club_id = p_b and rival_id = p_a);
$$;


--
-- Name: _extra_report(uuid, uuid, uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._extra_report(p_matchday uuid, p_match uuid, p_win uuid, p_los uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  v_season uuid; v_no int; v_n int; m public.matches%rowtype;
  v_cats text[] := '{}'; v_vars jsonb := '{}';
  b_h record; b_a record; a_h record; a_w record; a_l record; a_a record;
  v_any_before boolean; v_k int; v_lead uuid; v_lead_pts int; v_second_pts int; v_before_lead int;
  v_side int; v_club uuid; v_other uuid; v_bx record; v_ax record; v_best int; v_x uuid; v_xo uuid; v_xr int;
begin
  select season_id, number into v_season, v_no from public.matchdays where id = p_matchday;
  select * into m from public.matches where id = p_match;
  select count(*) into v_n from public.season_clubs where season_id = v_season;
  select bool_or(played > 0) into v_any_before from public._league_table_excl(v_season, p_matchday);
  v_any_before := coalesce(v_any_before, false);
  select * into b_h from public._league_table_excl(v_season, p_matchday) t where t.club_id = m.home_club_id;
  select * into b_a from public._league_table_excl(v_season, p_matchday) t where t.club_id = m.away_club_id;
  select * into a_h from public.league_table(v_season) t where t.club_id = m.home_club_id;
  select * into a_a from public.league_table(v_season) t where t.club_id = m.away_club_id;

  -- Offensiv-Spektakel
  if m.home_goals + m.away_goals >= 10 then
    v_cats := array_append(v_cats, 'offensiv');
    v_vars := v_vars || jsonb_build_object('T', m.home_goals + m.away_goals);
  end if;

  -- Aufholjagd (Sieger) / Absturz (Verlierer), ab dem 3. Spieltag, mindestens 2 Spiele vorher
  if v_no >= 3 and p_win is not null then
    v_best := 0; v_x := null;
    select * into v_bx from public._league_table_excl(v_season, p_matchday) t where t.club_id = p_win;
    select * into v_ax from public.league_table(v_season) t where t.club_id = p_win;
    if v_bx.played >= 2 and v_bx.rank - v_ax.rank >= 3 then
      v_best := v_bx.rank - v_ax.rank; v_x := p_win; v_xo := p_los; v_xr := v_ax.rank;
    end if;
    if v_x is not null then
      v_cats := array_append(v_cats, 'aufholjagd');
      v_vars := v_vars || public._club_vars('X', v_x) || public._club_vars('O', v_xo)
                       || jsonb_build_object('P', v_best, 'XR', v_xr);
    else
      select * into v_bx from public._league_table_excl(v_season, p_matchday) t where t.club_id = p_los;
      select * into v_ax from public.league_table(v_season) t where t.club_id = p_los;
      if v_bx.played >= 2 and v_ax.rank - v_bx.rank >= 3 then
        v_best := v_ax.rank - v_bx.rank; v_x := p_los; v_xo := p_win; v_xr := v_ax.rank;
      end if;
      if v_x is not null then
        v_cats := array_append(v_cats, 'abgestuerzt');
        v_vars := v_vars || public._club_vars('X', v_x) || public._club_vars('O', v_xo)
                         || jsonb_build_object('P', v_best, 'XR', v_xr);
      end if;
    end if;
  end if;

  -- Kellerduell: ab 6 Vereinen die letzten 2, ab 10 die letzten 3
  if v_any_before and v_n >= 6 and b_h.played > 0 and b_a.played > 0 then
    v_k := case when v_n >= 10 then 3 else 2 end;
    if b_h.rank > v_n - v_k and b_a.rank > v_n - v_k then
      v_cats := array_append(v_cats, case when p_win is null then 'keller_remis' else 'keller_sieg' end);
    end if;
  end if;

  if p_win is not null then
    select * into a_w from public.league_table(v_season) t where t.club_id = p_win;
    select * into a_l from public.league_table(v_season) t where t.club_id = p_los;
    select max(points) into v_lead_pts from public.league_table(v_season);

    -- Anschluss verloren: Zweiter (vorher) verliert, danach mindestens 4 Punkte Rückstand
    if v_no >= 3 and (select rank from public._league_table_excl(v_season, p_matchday) t where t.club_id = p_los) = 2
       and v_lead_pts - a_l.points >= 4 then
      v_cats := array_append(v_cats, 'anschluss');
      v_vars := v_vars || jsonb_build_object('D', v_lead_pts - a_l.points);
    end if;

    -- Raus aus dem Keller: vorher letzter Platz (ab 8 Vereinen auch vorletzter), danach nicht mehr
    if v_any_before then
      v_k := case when v_n >= 8 then 2 else 1 end;
      select * into v_bx from public._league_table_excl(v_season, p_matchday) t where t.club_id = p_win;
      if v_bx.played > 0 and v_bx.rank > v_n - v_k and a_w.rank <= v_n - v_k then
        v_cats := array_append(v_cats, 'raus_keller');
      end if;
    end if;

    -- Verfolger bleibt dran: Zweiter vorher und nachher, Tabellenführer gewinnt ebenfalls
    if v_any_before
       and (select rank from public._league_table_excl(v_season, p_matchday) t where t.club_id = p_win) = 2
       and a_w.rank = 2
       and exists (select 1 from public._league_table_excl(v_season, p_matchday) t
                     join public.matches x on x.matchday_id = p_matchday and t.club_id in (x.home_club_id, x.away_club_id)
                    where t.rank = 1 and t.played > 0 and x.id <> p_match
                      and ((x.home_club_id = t.club_id and x.home_goals > x.away_goals)
                        or (x.away_club_id = t.club_id and x.away_goals > x.home_goals))) then
      v_cats := array_append(v_cats, 'verfolger');
    end if;

    -- Bei … brennt der Baum: ab dem 3. Spieltag, Verlierer sieglos und Letzter;
    -- nicht, wenn es in den letzten 2 Spieltagen schon einen solchen Bericht zu diesem Verein gab
    if v_no >= 3 and a_l.won = 0 and a_l.rank = (select max(rank) from public.league_table(v_season))
       and not exists (select 1 from public.match_reports r join public.matches x on x.id = r.match_id
                        join public.matchdays d on d.id = r.matchday_id
                       where d.season_id = v_season and r.category = 'baum' and d.number > v_no - 3
                         and p_los in (x.home_club_id, x.away_club_id)) then
      v_cats := array_append(v_cats, 'baum');
      v_vars := v_vars || public._club_vars('X', p_los) || public._club_vars('O', p_win)
                       || jsonb_build_object('N', a_l.played);
    end if;
  end if;

  -- Die Konkurrenz schaut hinterher: ab dem 4. Spieltag, alleiniger Tabellenführer spielt mit,
  -- Vorsprung wächst erstmals auf mindestens 4 Punkte
  if v_no >= 4 then
    select club_id into v_lead from public.league_table(v_season) where rank = 1;
    if (select count(*) from public.league_table(v_season) where rank = 1) = 1
       and v_lead in (m.home_club_id, m.away_club_id) then
      select max(points) into v_second_pts from public.league_table(v_season) where club_id <> v_lead;
      select coalesce(max(t.points) filter (where t.club_id = v_lead), 0)
             - coalesce(max(t.points) filter (where t.club_id <> v_lead), 0)
        into v_before_lead from public._league_table_excl(v_season, p_matchday) t;
      if (select points from public.league_table(v_season) where club_id = v_lead) - v_second_pts >= 4
         and v_before_lead < 4 then
        v_cats := array_append(v_cats, 'konkurrenz');
        v_vars := v_vars || public._club_vars('F', v_lead)
                         || jsonb_build_object('D', (select points from public.league_table(v_season) where club_id = v_lead) - v_second_pts);
      end if;
    end if;
  end if;

  return jsonb_build_object('cats', to_jsonb(v_cats), 'vars', v_vars);
end $$;


--
-- Name: _fill(text, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._fill(p_tpl text, p_vars jsonb) RETURNS text
    LANGUAGE plpgsql IMMUTABLE
    AS $$
declare r text := p_tpl; m text[]; v text;
begin
  loop
    m := regexp_match(r, '\{([A-Z]+):([^|}]*)\|([^}]*)\}');
    exit when m is null;
    r := replace(r, '{' || m[1] || ':' || m[2] || '|' || m[3] || '}',
                 case when p_vars ->> (m[1] || 'p') = '1' then m[3] else m[2] end);
  end loop;
  loop
    m := regexp_match(r, '\{\^([A-Za-z]+)\}');
    exit when m is null;
    v := coalesce(p_vars ->> m[1], '');
    r := replace(r, '{^' || m[1] || '}', upper(left(v, 1)) || substr(v, 2));
  end loop;
  loop
    m := regexp_match(r, '\{([A-Za-z]+)\}');
    exit when m is null;
    r := replace(r, '{' || m[1] || '}', coalesce(p_vars ->> m[1], ''));
  end loop;
  return r;
end $$;


--
-- Name: _generate_reports(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._generate_reports(p_matchday uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  v_season uuid; v_txt jsonb := public._report_texts() || public._report_texts_extra();
  m record; bh record; ba record;
  v_cats text[]; v_cat text; v_w int; v_best int;
  v_win uuid; v_los uuid; v_d int; v_vars jsonb; v_h text; v_b text; v_seed int;
  v_lead_before uuid[]; v_lead_after uuid[]; v_rank int; v_streak int; v_aw record; v_any_before boolean;
  v_derby int; v_auto uuid; v_ppg numeric;
begin
  select season_id into v_season from public.matchdays where id = p_matchday;
  select coalesce(array_agg(club_id), '{}') into v_lead_before
    from public._league_table_excl(v_season, p_matchday) where rank = 1 and played > 0;
  select coalesce(array_agg(club_id), '{}') into v_lead_after
    from public.league_table(v_season) where rank = 1;
  select bool_or(played > 0) into v_any_before from public._league_table_excl(v_season, p_matchday);

  for m in select * from public.matches where matchday_id = p_matchday and home_goals is not null loop
    select * into bh from public._league_table_excl(v_season, p_matchday) t where t.club_id = m.home_club_id;
    select * into ba from public._league_table_excl(v_season, p_matchday) t where t.club_id = m.away_club_id;
    v_cats := '{}'; v_win := null; v_los := null;
    v_d := abs(m.home_goals - m.away_goals);
    v_derby := public._derby_level(m.home_club_id, m.away_club_id);
    select club_id into v_auto from public.submissions where match_id = m.id and source = 'auto'
     order by (club_id = m.home_club_id) desc limit 1;
    v_vars := public._club_vars('H', m.home_club_id) || public._club_vars('A', m.away_club_id)
              || jsonb_build_object('ER', format('%s:%s', m.home_goals, m.away_goals));

    if m.home_goals <> m.away_goals then
      if m.home_goals > m.away_goals then v_win := m.home_club_id; v_los := m.away_club_id;
      else v_win := m.away_club_id; v_los := m.home_club_id; end if;
      v_rank := (select rank from public.league_table(v_season) t where t.club_id = v_win);
      v_streak := public._win_streak(v_season, v_win);
      select * into v_aw from public.league_table(v_season) t where t.club_id = v_win;
      v_ppg := public._h2h_ppg(v_win, v_los, m.id);
      v_vars := v_vars || public._club_vars('W', v_win) || public._club_vars('L', v_los) || jsonb_build_object(
        'E', format('%s:%s', greatest(m.home_goals, m.away_goals), least(m.home_goals, m.away_goals)),
        'EL', format('%s:%s', least(m.home_goals, m.away_goals), greatest(m.home_goals, m.away_goals)),
        'R', v_rank, 'S', v_streak);
    end if;

    if coalesce(m.home_missed, false) and coalesce(m.away_missed, false) then
      v_cats := array_append(v_cats, 'doppelt_verschlafen');
    elsif coalesce(m.home_missed, false) or coalesce(m.away_missed, false) then
      v_cats := array_append(v_cats, 'verschlafen');
      v_vars := v_vars || public._club_vars('M', case when m.home_missed then m.home_club_id else m.away_club_id end)
                       || public._club_vars('O', case when m.home_missed then m.away_club_id else m.home_club_id end);
    end if;
    if v_auto is not null then
      v_cats := array_append(v_cats, 'interimstrainer');
      v_vars := v_vars || public._club_vars('I', v_auto);
    end if;

    if v_win is not null then
      if v_win = any(v_lead_after) and cardinality(v_lead_after) = 1 and not (v_win = any(v_lead_before)) and v_any_before then
        v_cats := array_append(v_cats, 'neuer_fuehrer');
      end if;
      if v_los = any(v_lead_before) then v_cats := array_append(v_cats, 'fuehrer_patzt'); end if;
      if v_derby = 1 then v_cats := array_append(v_cats, 'erzrivale_sieg');
      elsif v_derby = 2 then v_cats := array_append(v_cats, 'derby_sieg'); end if;
      if v_ppg is not null and v_ppg <= 0.9 then v_cats := array_append(v_cats, 'fluch_gebrochen'); end if;
      if v_any_before and coalesce(case when v_win = m.home_club_id then bh.rank - ba.rank else ba.rank - bh.rank end, 0) >= 2
         and least(bh.played, ba.played) > 0 then
        v_cats := array_append(v_cats, 'ueberraschung');
      end if;
      if v_d >= 5 then v_cats := array_append(v_cats, 'schuetzenfest');
      elsif v_d >= 3 then v_cats := array_append(v_cats, 'kantersieg'); end if;
      if v_aw.won = 1 and v_aw.played >= 3 then v_cats := array_append(v_cats, 'erster_sieg'); end if;
      if v_streak >= 3 then v_cats := array_append(v_cats, 'serie'); end if;
      if v_any_before and bh.played > 0 and ba.played > 0 and bh.rank <= 2 and ba.rank <= 2 then
        v_cats := array_append(v_cats, 'spitzenspiel');
      end if;
      if v_win = m.away_club_id and v_d = 1 then v_cats := array_append(v_cats, 'knapper_auswaertssieg'); end if;
      if v_win = m.away_club_id then v_cats := array_append(v_cats, 'auswaertssieg'); end if;
      if v_d = 1 then v_cats := array_append(v_cats, 'knapp'); end if;
      v_cats := array_append(v_cats, 'sieg');
    else
      if (m.home_club_id = any(v_lead_before)) <> (m.away_club_id = any(v_lead_before)) then
        v_cats := array_append(v_cats, 'fuehrer_remis');
        v_vars := v_vars
          || public._club_vars('F', case when m.home_club_id = any(v_lead_before) then m.home_club_id else m.away_club_id end)
          || public._club_vars('G', case when m.home_club_id = any(v_lead_before) then m.away_club_id else m.home_club_id end);
      end if;
      if v_derby = 1 then v_cats := array_append(v_cats, 'erzrivale_remis');
      elsif v_derby = 2 then v_cats := array_append(v_cats, 'derby_remis'); end if;
      if m.home_goals = 0 and not (coalesce(m.home_missed, false) or coalesce(m.away_missed, false)) then
        v_cats := array_append(v_cats, 'nullnummer');
      elsif m.home_goals >= 5 then v_cats := array_append(v_cats, 'torreiches_remis'); end if;
      v_cats := array_append(v_cats, 'remis');
    end if;

    v_cats := v_cats || coalesce(array(select jsonb_array_elements_text(public._extra_report(p_matchday, m.id, v_win, v_los) -> 'cats')), '{}');
    v_vars := v_vars || coalesce(public._extra_report(p_matchday, m.id, v_win, v_los) -> 'vars', '{}');
    v_best := -1;
    foreach v_cat in array v_cats loop
      v_w := (v_txt -> v_cat ->> 'w')::int;
      if v_w > v_best then v_best := v_w; v_h := v_cat; end if;
    end loop;
    v_cat := v_h;
    v_seed := abs(hashtext(m.id::text));
    v_h := public._fill(v_txt -> v_cat -> 'h' ->> (v_seed % jsonb_array_length(v_txt -> v_cat -> 'h')), v_vars);
    v_b := public._fill(v_txt -> v_cat -> 'b' ->> ((v_seed / 7) % jsonb_array_length(v_txt -> v_cat -> 'b')), v_vars);
    if v_win is not null and v_cat not in ('neuer_fuehrer', 'aufholjagd', 'raus_keller') then
      v_b := v_b || ' ' || public._fill('{^Wn} {W:steht|stehen} jetzt auf Platz {R}.', v_vars);
    end if;

    insert into public.match_reports (match_id, matchday_id, season_id, category, weight, headline, body)
    values (m.id, p_matchday, v_season, v_cat, v_best, v_h, v_b)
    on conflict (match_id) do nothing;
  end loop;
end $$;


--
-- Name: _generate_season_report(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._generate_season_report(p_season uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
declare
  v_start timestamptz; v_champs uuid[]; v_c uuid; v_vars jsonb; v_h text; v_b text; v_seed int;
  t record; v_second record; v_titles int; v_prev uuid; v_defended boolean; best record; i int;
  v_names text[] := '{}'; v_parts text[] := '{}';
begin
  select coalesce(start_at, created_at) into v_start from public.seasons where id = p_season;
  select coalesce(array_agg(club_id order by club_id), '{}') into v_champs
    from public.league_table(p_season) where rank = 1 and played > 0;
  if cardinality(v_champs) = 0 then return; end if;
  v_seed := abs(hashtext(p_season::text));

  -- Vorsaison: die zuletzt gestartete beendete Saison vor dieser
  select s.id into v_prev from public.seasons s
   where s.status = 'beendet' and s.id <> p_season and coalesce(s.start_at, s.created_at) < v_start
   order by coalesce(s.start_at, s.created_at) desc limit 1;

  if cardinality(v_champs) = 1 then
    v_c := v_champs[1];
    select * into t from public.league_table(p_season) x where x.club_id = v_c;
    select * into v_second from public.league_table(p_season) x where x.club_id <> v_c order by x.rank, x.points desc limit 1;
    select count(*) into v_titles from public.champions() ch where ch.club_id = v_c and ch.started_at <= v_start;
    v_defended := v_prev is not null and exists (select 1 from public.champions() ch where ch.season_id = v_prev and ch.club_id = v_c);
    v_vars := public._club_vars('C', v_c) || jsonb_build_object('T', public._ordinal(v_titles));
    if v_second.club_id is not null then v_vars := v_vars || public._club_vars('Z', v_second.club_id); end if;

    if v_titles = 1 then
      v_h := (array['{^Cn} {C:ist|sind} erstmals Meister!', 'Premiere: {C} holt den ersten Titel', 'Der erste Stern für {Ca}'])[1 + v_seed % 3];
    elsif v_defended then
      v_h := (array['Titel verteidigt: {C} bleibt Meister', '{^Cn} {C:verteidigt|verteidigen} die Meisterschaft', 'Wieder ganz oben: {C} ist erneut Meister'])[1 + v_seed % 3];
    else
      v_h := (array['{^Cn} {C:ist|sind} zum {T} Mal Meister!', '{T} Titel für {Ca}', '{C} holt die Meisterschaft zum {T} Mal'])[1 + v_seed % 3];
    end if;
    -- „{T} Titel für …“ braucht den Nominativ: „Zweiter Titel“
    v_h := replace(v_h, '{T} Titel für', initcap(regexp_replace(public._ordinal(v_titles), 'en$', 'er')) || ' Titel für');

    if t.lost = 0 then
      v_parts := array_append(v_parts, format('Ungeschlagen durch die Saison: %s %s und %s %s aus %s Spielen.',
        t.won, case when t.won = 1 then 'Sieg' else 'Siege' end, t.drawn, case when t.drawn = 1 then 'Unentschieden' else 'Unentschieden' end, t.played));
    else
      v_parts := array_append(v_parts, format('Mit %s %s aus %s Spielen holt {C} den Titel.', t.won, case when t.won = 1 then 'Sieg' else 'Siegen' end, t.played));
    end if;

    select case when m.home_club_id = v_c then m.home_goals else m.away_goals end as own,
           case when m.home_club_id = v_c then m.away_goals else m.home_goals end as other,
           case when m.home_club_id = v_c then m.away_club_id else m.home_club_id end as opp
      into best
      from public.matches m join public.matchdays d on d.id = m.matchday_id
     where d.season_id = p_season and d.evaluated_at is not null and v_c in (m.home_club_id, m.away_club_id)
       and (case when m.home_club_id = v_c then m.home_goals - m.away_goals else m.away_goals - m.home_goals end) > 0
     order by abs(m.home_goals - m.away_goals) desc, greatest(m.home_goals, m.away_goals) desc, d.number
     limit 1;
    if best.opp is not null then
      v_vars := v_vars || public._club_vars('B', best.opp);
      v_parts := array_append(v_parts, format((array['Höhepunkt war das %s gegen {B}.', 'In Erinnerung bleibt vor allem das %s gegen {B}.'])[1 + (v_seed / 3) % 2],
                                   best.own || ':' || best.other));
    end if;

    if v_second.club_id is not null then
      if t.points > v_second.points then
        v_parts := array_append(v_parts, format('Am Ende stehen %s %s Vorsprung vor {Zd}.', t.points - v_second.points,
                                     case when t.points - v_second.points = 1 then 'Punkt' else 'Punkte' end));
      else
        v_parts := array_append(v_parts, 'Bei Punktgleichheit mit {Zd} entscheidet erst die weitere Tabellenwertung.');
      end if;
    end if;
    v_b := array_to_string(v_parts, ' ');
  else
    -- Geteilte Meisterschaft: alle Meister werden genannt, keiner als alleiniger Meister
    v_vars := '{}';
    for i in 1 .. cardinality(v_champs) loop
      v_vars := v_vars || public._club_vars('K' || chr(64 + i), v_champs[i]);
      v_names := array_append(v_names, ('{K' || chr(64 + i) || '}'));
      select count(*) into v_titles from public.champions() ch where ch.club_id = v_champs[i] and ch.started_at <= v_start;
      v_parts := array_append(v_parts, format('Für {K%s} ist es der %s Titel.', chr(64 + i), regexp_replace(public._ordinal(v_titles), 'en$', 'e')));
    end loop;
    select * into t from public.league_table(p_season) x where x.club_id = v_champs[1];
    v_h := 'Geteilte Meisterschaft: ' || array_to_string(v_names[1:cardinality(v_names) - 1], ', ') || ' und ' || v_names[cardinality(v_names)];
    v_b := format('%s beenden die Saison mit je %s Punkten und auch in allen weiteren Wertungen gleichauf. Den Titel teilen sie sich. ',
                  array_to_string(v_names[1:cardinality(v_names) - 1], ', ') || ' und ' || v_names[cardinality(v_names)], t.points)
           || array_to_string(v_parts, ' ');
  end if;

  insert into public.season_reports (season_id, headline, body)
  values (p_season, public._fill(v_h, v_vars), public._fill(v_b, v_vars))
  on conflict (season_id) do nothing;
end $_$;


--
-- Name: _h2h_ppg(uuid, uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._h2h_ppg(p_club uuid, p_opp uuid, p_except uuid DEFAULT NULL::uuid) RETURNS numeric
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  with g as (
    select case when m.home_club_id = p_club then m.home_goals - m.away_goals else m.away_goals - m.home_goals end as diff
      from public.matches m join public.matchdays d on d.id = m.matchday_id
     where d.evaluated_at is not null and m.id is distinct from p_except
       and ((m.home_club_id = p_club and m.away_club_id = p_opp) or (m.home_club_id = p_opp and m.away_club_id = p_club))
     order by d.evaluated_at desc, d.number desc
     limit 10
  )
  select case when count(*) >= 4 then
           round(sum(case when diff > 0 then 3 when diff = 0 then 1 else 0 end)::numeric / count(*), 2) end
    from g;
$$;


--
-- Name: _league_table_excl(uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._league_table_excl(p_season uuid, p_exclude uuid) RETURNS TABLE(rank integer, club_id uuid, played integer, won integer, points integer)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  with sc as (select club_id from public.season_clubs where season_id = p_season),
  games as (
    select m.home_club_id as club, m.away_club_id as opp, m.home_goals as gf, m.away_goals as ga
      from public.matches m join public.matchdays d on d.id = m.matchday_id
     where d.season_id = p_season and d.evaluated_at is not null and d.id <> p_exclude
    union all
    select m.away_club_id, m.home_club_id, m.away_goals, m.home_goals
      from public.matches m join public.matchdays d on d.id = m.matchday_id
     where d.season_id = p_season and d.evaluated_at is not null and d.id <> p_exclude
  ),
  base as (
    select sc.club_id,
           count(g.club)::int as played,
           (count(g.club) filter (where g.gf > g.ga))::int as won,
           coalesce(sum(g.gf), 0)::int as gf, coalesce(sum(g.ga), 0)::int as ga,
           coalesce(sum(case when g.gf > g.ga then 3 when g.gf = g.ga then 1 else 0 end), 0)::int as pts,
           coalesce(max(g.gf - g.ga) filter (where g.gf > g.ga), 0) as max_win,
           coalesce(max(g.ga - g.gf) filter (where g.ga > g.gf), 0) as max_loss
      from sc left join games g on g.club = sc.club_id group by sc.club_id
  ),
  h2h as (
    select b.club_id,
           coalesce(sum(case when g.gf > g.ga then 3 when g.gf = g.ga then 1 else 0 end), 0) as h_pts,
           coalesce(sum(g.gf - g.ga), 0) as h_gd
      from base b left join games g on g.club = b.club_id
       and exists (select 1 from base o where o.club_id = g.opp and o.pts = b.pts
                      and o.gf - o.ga = b.gf - b.ga and o.won = b.won)
     group by b.club_id
  )
  select (rank() over (order by b.pts desc, b.gf - b.ga desc, b.won desc,
                               h.h_pts desc, h.h_gd desc, b.max_win desc, b.max_loss asc))::int,
         b.club_id, b.played, b.won, b.pts
    from base b join h2h h on h.club_id = b.club_id;
$$;


--
-- Name: _log(text, text, jsonb, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._log(p_action text, p_reason text, p_old jsonb, p_new jsonb) RETURNS void
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  insert into public.change_log (user_id, action, reason, old_values, new_values)
  values (auth.uid(), p_action, p_reason, p_old, p_new);
$$;


--
-- Name: _ordinal(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._ordinal(n integer) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$
  select case when n between 1 and 10
    then (array['ersten', 'zweiten', 'dritten', 'vierten', 'fünften', 'sechsten', 'siebten', 'achten', 'neunten', 'zehnten'])[n]
    else n || '.' end;
$$;


--
-- Name: _planning_season(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._planning_season() RETURNS uuid
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select s.id from public.seasons s
   where s.status = 'planung' and not exists (select 1 from public.matchdays d where d.season_id = s.id)
   order by s.created_at desc limit 1;
$$;


--
-- Name: _registration_open(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._registration_open() RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select not exists (select 1 from public.seasons where status = 'laufend');
$$;


--
-- Name: _report_texts(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._report_texts() RETURNS jsonb
    LANGUAGE sql IMMUTABLE
    AS $_$ select $j$
{
 "neuer_fuehrer": {"w":100,
  "h":["{W} übernimmt die Tabellenspitze","{W} ist neuer Spitzenreiter","Machtwechsel: {W} jetzt ganz oben","{W} erobert Platz 1","Neue Nummer eins: {W}"],
  "b":["Mit dem {E} gegen {L} klettert {W} an die Spitze der Tabelle.","Das {E} gegen {L} reicht, um die Tabellenführung zu übernehmen.","Nach dem {E} gegen {L} {W:grüßt|grüßen} {Wn} von ganz oben.","{W} besiegt {L} mit {E} und übernimmt Platz 1."]},
 "fuehrer_patzt": {"w":95,
  "h":["Spitzenreiter {L} stolpert","Rückschlag für Tabellenführer {L}","{W} stürzt den Spitzenreiter","{L} strauchelt gegen {W}"],
  "b":["{W} gewinnt {E} und bringt den Tabellenführer {L} ins Wanken.","Der Spitzenreiter muss sich {W} mit {EL} geschlagen geben.","{L} kassiert gegen {W} ein {EL} und verliert an Boden."]},
 "erzrivale_sieg": {"w":93,
  "h":["Erzrivale bezwungen: {W} schlägt {L}","{W} gewinnt das große Derby","Derby-Triumph für {W}","{^Wn} {W:feiert|feiern} gegen den Erzrivalen"],
  "b":["Das Duell der Erzrivalen geht mit {E} an {W}.","{^Wn} {W:gewinnt|gewinnen} das Prestigeduell gegen {La} mit {E}.","Der Sieg gegen den ungeliebten Rivalen ist doppelt süß: {W} gewinnt {E} gegen {L}."]},
 "doppelt_verschlafen": {"w":52,
  "h":["Grippewelle: {H} und {A} ohne Trainer","Leere Trainerbänke bei {H} gegen {A}","Krankheitsfälle auf beiden Seiten"],
  "b":["Beide Trainer fallen krankheitsbedingt aus, eine Aufstellung gibt es nicht. {H} gegen {A} endet 0:0.","Weder bei {Hd} noch bei {Ad} steht ein Trainer an der Linie. Am Ende steht ein 0:0."]},
 "fluch_gebrochen": {"w":89,
  "h":["Fluch gebrochen: {W} schlägt {L}","{W} besiegt den Angstgegner","Endlich: {W} gewinnt gegen {L}"],
  "b":["Lange war {L} ein Angstgegner, jetzt gewinnt {W} mit {E}.","{^Wn} {W:hat|haben} den Fluch besiegt: {E} gegen {L}.","Gegen {La} lief zuletzt fast nichts zusammen. Diesmal gewinnt {W} mit {E}."]},
 "ueberraschung": {"w":88,
  "h":["Überraschung: {W} schlägt {L}","Außenseiter {W} trumpft gegen {L} auf","{W} ärgert den Favoriten {L}","Coup gegen {L}: {W} siegt {E}"],
  "b":["Damit hatte kaum jemand gerechnet: {W} gewinnt {E} gegen den Tabellenhöheren {L}.","Trotz schlechterer Tabellenposition setzt sich {W} mit {E} gegen {L} durch.","{W} beweist mit dem {E} gegen {L}, dass die Tabelle nicht alles sagt."]},
 "derby_sieg": {"w":86,
  "h":["Derbysieg für {W}","{W} gewinnt das Derby gegen {L}","Derby an {W}"],
  "b":["{W} entscheidet das Derby gegen {L} mit {E} für sich.","Im Derby {W:behält|behalten} {Wn} mit {E} die Oberhand."]},
 "schuetzenfest": {"w":97,
  "h":["Schützenfest: {W} überrollt {L}","{W} zerlegt {L} mit {E}","Torfestival für {W}","Debakel für {L}"],
  "b":["Mit {E} fegt {W} über {L} hinweg.","{L} hat beim {EL} gegen {W} nichts zu bestellen.","Ein Ergebnis zum Einrahmen: {W} gewinnt {E} gegen {L}."]},
 "verschlafen": {"w":58,
  "h":["Trainer krank: {M} ohne Aufstellung","Krankheitsfall bei {Md}","{M}: Trainer fällt aus","Trainer krank, Kabine leer bei {Md}"],
  "b":["Der Trainer {Mg} liegt krank im Bett, eine Aufstellung gibt es nicht. {H} gegen {A} endet {ER}.","Ohne Trainer keine Tore: {H} gegen {A} endet {ER}.","{^Mn} {M:muss|müssen} ohne Trainer antreten und {M:bleibt|bleiben} torlos. {H} gegen {A} endet {ER}."]},
 "interimstrainer": {"w":55,
  "h":["Interimstrainer übernimmt bei {Id}","Notlösung an der Seitenlinie bei {Id}","{^In} {I:spielt|spielen} mit Interimstrainer"],
  "b":["Weil der Cheftrainer fehlt, stellt bei {Id} der Interimstrainer auf. {H} gegen {A} endet {ER}.","Der Interimstrainer {Ig} schickt eine vorsichtige Mannschaft aufs Feld. {H} gegen {A} endet {ER}."]},
 "kantersieg": {"w":90,
  "h":["Kantersieg für {W}","{W} deklassiert {L}","Klare Sache: {W} schlägt {L} {E}","{^Wn} {W:lässt|lassen} {Ld} keine Chance"],
  "b":["{W} gewinnt deutlich mit {E} gegen {L}.","Gegen {W} kommt {L} mit {EL} unter die Räder.","Ein klares {E}: {W} dominiert {L}."]},
 "erzrivale_remis": {"w":73,
  "h":["Kein Sieger im großen Derby","Derby-Remis zwischen {H} und {A}","Erzrivalen trennen sich unentschieden"],
  "b":["Im Duell der Erzrivalen trennen sich {H} und {A} {ER}. Keiner hat die Oberhand.","Das große Derby endet {ER}. Beide Lager werden sich noch lange darüber streiten."]},
 "erster_sieg": {"w":72,
  "h":["Endlich: erster Saisonsieg für {W}","{^Wn} {W:feiert|feiern} den ersten Dreier","Der Bann ist gebrochen: {W} gewinnt"],
  "b":["Mit dem {E} gegen {L} holt {W} den ersten Sieg der Saison.","Lange musste {W} warten, jetzt klappt es: {E} gegen {L}.","Das {E} gegen {L} ist der erste Saisonsieg für {W}."]},
 "serie": {"w":70,
  "h":["{^Wn} {W:ist|sind} nicht zu stoppen","{S}. Sieg in Folge für {W}","{W} bleibt in der Spur","Siegesserie: {W} legt nach"],
  "b":["Das {E} gegen {L} ist bereits der {S}. Sieg in Serie.","{W} gewinnt {E} gegen {L} und baut die Serie auf {S} Siege aus.","Auch {L} kann {W} nicht bremsen: {E}, der {S}. Sieg nacheinander."]},
 "fuehrer_remis": {"w":68,
  "h":["Spitzenreiter {F} lässt Punkte liegen","Nur ein Remis für {F}","{G} trotzt dem Tabellenführer"],
  "b":["{H} und {A} trennen sich {ER}. Für den Tabellenführer ist das zu wenig.","{G} holt beim {ER} einen Punkt gegen den Spitzenreiter {F}."]},
 "spitzenspiel": {"w":65,
  "h":["{W} gewinnt das Spitzenspiel","Topspiel an {W}","{W} entscheidet das Gipfeltreffen"],
  "b":["Im Duell der Spitzenteams setzt sich {W} mit {E} gegen {L} durch.","Das Gipfeltreffen geht mit {E} an {W}."]},
 "derby_remis": {"w":62,
  "h":["Derby ohne Sieger","Punkteteilung im Derby","Remis im Derby zwischen {H} und {A}"],
  "b":["{H} und {A} trennen sich im Derby {ER}.","Im Derby gibt es keinen Sieger: {ER}."]},
 "torreiches_remis": {"w":60,
  "h":["Spektakel ohne Sieger","Wilde Partie zwischen {H} und {A}","Torreiches Remis bei {H} gegen {A}"],
  "b":["Viele Tore, kein Sieger: {H} und {A} trennen sich {ER}.","Am Ende steht ein spektakuläres {ER}. Jeder nimmt einen Punkt mit."]},
 "nullnummer": {"w":50,
  "h":["Nullnummer zwischen {H} und {A}","Torlos: {H} und {A} trennen sich 0:0","Kein Tor, ein Punkt für jeden"],
  "b":["Weder {H} noch {A} trifft. Am Ende steht ein 0:0.","{H} und {A} bleiben beide ohne Tor und teilen sich die Punkte."]},
 "knapper_auswaertssieg": {"w":47,
  "h":["{W} zittert sich in der Fremde zum Sieg","Knapper Auswärtssieg für {W}","Auswärts ganz knapp: {W} gewinnt bei {L}"],
  "b":["Mit {E} entführt {W} drei Punkte bei {Ld}.","Ein Tor Unterschied reicht {Wd} zum Auswärtssieg bei {Ld}."]},
 "auswaertssieg": {"w":45,
  "h":["Auswärtssieg für {W}","{W} entführt drei Punkte","{W} gewinnt bei {L}"],
  "b":["{W} gewinnt {E} bei {L} und nimmt die Punkte mit nach Hause.","Auswärts stark: {W} siegt {E} bei {L}."]},
 "knapp": {"w":42,
  "h":["Knapper Sieg für {W}","{^Wn} {W:zittert|zittern} sich zum Sieg","Hauchdünn: {W} schlägt {L}"],
  "b":["Ein Tor macht den Unterschied: {W} gewinnt {E} gegen {L}.","Mit {E} behält {W} gegen {L} knapp die Oberhand."]},
 "remis": {"w":40,
  "h":["Punkteteilung zwischen {H} und {A}","Remis zwischen {H} und {A}","{H} und {A} trennen sich unentschieden"],
  "b":["Das Spiel endet {ER}, beide Vereine holen einen Punkt.","Keiner kann sich durchsetzen: {ER}."]},
 "sieg": {"w":30,
  "h":["{W} schlägt {L}","Drei Punkte für {W}","{^Wn} {W:setzt|setzen} sich gegen {La} durch"],
  "b":["{W} gewinnt {E} gegen {L}.","Mit {E} gegen {L} sichert sich {W} drei Punkte."]}
}
$j$::jsonb $_$;


--
-- Name: _report_texts_extra(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._report_texts_extra() RETURNS jsonb
    LANGUAGE sql IMMUTABLE
    AS $_$ select $j$
{
 "offensiv": {"w":96,
  "h":["Offensiv-Spektakel zwischen {H} und {A}","{T} Tore! {H} und {A} liefern ein Spektakel","Tore satt: {H} gegen {A} endet {ER}","Abwehrreihen im Urlaub bei {H} gegen {A}"],
  "b":["{T} Tore in einem Spiel: {H} und {A} trennen sich {ER}. Die Zuschauer kommen voll auf ihre Kosten.","Wer Tore sehen wollte, war hier richtig. {H} gegen {A} endet {ER}.","Beide Teams setzen alles auf Angriff, am Ende steht ein {ER} mit {T} Treffern."]},
 "anschluss": {"w":85,
  "h":["{L} verliert den Anschluss an die Spitze","Rückschlag im Titelrennen für {La}","{^Ln} {L:muss|müssen} die Spitze ziehen lassen","Der Weg zur Meisterschaft wird für {La} länger"],
  "b":["Das {EL} gegen {W} tut weh: {L} liegt jetzt schon {D} Punkte hinter dem Tabellenführer.","Mit der Niederlage gegen {W} reißt der Kontakt zur Spitze ab. {D} Punkte fehlen {Ld} auf Platz 1.","{L} verliert {EL} gegen {W} und muss den Spitzenreiter erst einmal ziehen lassen."]},
 "aufholjagd": {"w":84,
  "h":["{X} startet eine Aufholjagd","{^Xn} {X:macht|machen} ordentlich Boden gut","Auf dem Vormarsch: {X} klettert auf Platz {XR}","{P} Plätze gutgemacht: {X} im Aufwind"],
  "b":["Nach dem {E} gegen {Oa} springt {X} gleich um {P} Plätze nach oben, auf Rang {XR}.","{^Xn} {X:ist|sind} auf dem Vormarsch: {P} Plätze geht es nach oben, jetzt Platz {XR}.","Mit dem Ergebnis von {E} mischt {X} die Tabelle auf und steht nun auf Platz {XR}."]},
 "abgestuerzt": {"w":82,
  "h":["Bitterer Absturz für {Xa}","Tabellensturz: {X} rutscht auf Platz {XR}","Für {Xa} geht es steil bergab","{^Xn} {X:erlebt|erleben} einen Spieltag zum Vergessen"],
  "b":["{P} Plätze verliert {X} an diesem Spieltag und findet sich auf Rang {XR} wieder.","Das {EL} gegen {Oa} hat Folgen: {X} stürzt um {P} Plätze auf Platz {XR}.","Ein gebrauchter Tag für {Xa}. Nach dem {EL} geht es {P} Plätze nach unten."]},
 "raus_keller": {"w":78,
  "h":["Endlich raus aus dem Tabellenkeller: {W}","Befreiungsschlag für {Wa}","Aufatmen bei {Wd}","{^Wn} {W:verlässt|verlassen} das Tabellenende"],
  "b":["Mit dem {E} gegen {L} klettert {W} aus dem Tabellenkeller, jetzt Platz {R}.","Der Sieg gegen {La} tut gut: {W} lässt die letzten Plätze hinter sich und steht auf Platz {R}.","{E} gegen {L}, und plötzlich sieht die Tabelle für {Wa} freundlicher aus: Platz {R}."]},
 "konkurrenz": {"w":76,
  "h":["Die Konkurrenz schaut nur noch hinterher","{F} setzt sich an der Spitze ab","{^Fn} {F:baut|bauen} ein komfortables Polster auf","{D} Punkte Vorsprung: {F} zieht davon"],
  "b":["Nach dem {ER} hat {F} schon {D} Punkte Vorsprung auf Platz 2. Die Verfolger müssen sich etwas einfallen lassen.","{F} enteilt der Konkurrenz: {D} Punkte Polster an der Tabellenspitze.","Der Tabellenführer zieht seine Kreise. Mit {D} Punkten Vorsprung geht {F} in die nächsten Spiele."]},
 "baum": {"w":74,
  "h":["Bei {Xd} brennt der Baum","Fehlstart perfekt: {X} steckt in der Krise","{^Xn} {X:wartet|warten} weiter auf den ersten Dreier","Alarmstufe Rot bei {Xd}"],
  "b":["Auch im {N}. Spiel bleibt {X} ohne Sieg. Nach dem {EL} gegen {Oa} ist der letzte Platz zementiert.","{N} Spiele, kein Sieg: Bei {Xd} wird die Lage langsam ungemütlich.","Wieder nichts für {Xa}. Das {EL} gegen {Oa} lässt den Verein am Tabellenende zurück."]},
 "keller_sieg": {"w":66,
  "h":["{W} gewinnt das Kellerduell","Wichtiger Sieg im Tabellenkeller: {W} schlägt {L}","{^Wn} {W:verschafft|verschaffen} sich Luft im Kellerduell"],
  "b":["Im Duell der Kellerkinder setzt sich {W} mit {E} gegen {L} durch.","Wichtige Punkte im Tabellenkeller: {W} gewinnt {E} gegen {L}."]},
 "keller_remis": {"w":66,
  "h":["Kein Sieger im Kellerduell","Kellerduell zwischen {H} und {A} ohne Gewinner"],
  "b":["Im Tabellenkeller trennen sich {H} und {A} {ER}. Geholfen ist damit keinem so richtig.","{H} und {A} teilen sich im Kellerduell die Punkte: {ER}."]},
 "verfolger": {"w":64,
  "h":["{W} lässt den Spitzenreiter nicht davonziehen","{^Wn} {W:bleibt|bleiben} dem Tabellenführer auf den Fersen","{W} hält den Druck auf die Spitze hoch","Das Titelrennen bleibt spannend"],
  "b":["Mit dem {E} gegen {L} bleibt {W} in Schlagdistanz zur Spitze.","Der Tabellenführer gewinnt, aber {W} zieht mit: {E} gegen {L}.","{W} antwortet mit einem {E} gegen {L}. Das Titelrennen bleibt offen."]}
}
$j$::jsonb $_$;


--
-- Name: _require_admin(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._require_admin() RETURNS void
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if coalesce(current_setting('app.cron', true), '') = 'on' then return; end if;
  if not public.is_admin() then
    raise exception 'Nur für Administratoren';
  end if;
end $$;


--
-- Name: _resolve_club(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._resolve_club(p_club uuid) RETURNS uuid
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: _set_inactive(uuid, uuid, uuid, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._set_inactive(p_season uuid, p_club uuid, p_matchday uuid, p_number integer) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: _system_on(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._system_on() RETURNS void
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select set_config('app.system', 'on', true);
$$;


--
-- Name: _trg_reports(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._trg_reports() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  perform public._generate_reports(new.id);
  perform public._cleanup_news(new.id);
  return null;
end $$;


--
-- Name: _trg_season_report(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._trg_season_report() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  perform public._generate_season_report(new.id);
  return null;
end $$;


--
-- Name: _until_active(text, uuid, integer, timestamp with time zone); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._until_active(p_kind text, p_season uuid, p_number integer, p_created timestamp with time zone) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select case p_kind
    when 'dauerhaft' then true
    when 'auswertung' then not exists (select 1 from public.matchdays d where d.evaluated_at > p_created)
    when 'spieltag' then not exists (select 1 from public.matchdays d where d.season_id = p_season
                                       and d.number = p_number and d.evaluated_at is not null)
    when 'saisonende' then coalesce((select s.status from public.seasons s where s.id = p_season) <> 'beendet', true)
  end;
$$;


--
-- Name: _until_gone(text, uuid, integer, timestamp with time zone, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._until_gone(p_kind text, p_season uuid, p_number integer, p_created timestamp with time zone, p_matchday uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: _win_streak(uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._win_streak(p_season uuid, p_club uuid) RETURNS integer
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare r record; n int := 0;
begin
  for r in select case when m.home_club_id = p_club then m.home_goals - m.away_goals
                       else m.away_goals - m.home_goals end as diff
             from public.matches m join public.matchdays d on d.id = m.matchday_id
            where d.season_id = p_season and d.evaluated_at is not null
              and p_club in (m.home_club_id, m.away_club_id)
            order by d.evaluated_at desc, d.number desc loop
    exit when r.diff <= 0;
    n := n + 1;
  end loop;
  return n;
end $$;


--
-- Name: admin_add_club_to_season(uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_add_club_to_season(p_season uuid, p_club uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  perform public._require_admin();
  insert into public.season_clubs (season_id, club_id) values (p_season, p_club);
  perform public._log('teilnehmer_hinzugefuegt', 'Verein zur Saison hinzugefügt', null,
    jsonb_build_object('season_id', p_season, 'club_id', p_club));
end $$;


--
-- Name: admin_assign_manager(uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_assign_manager(p_club uuid, p_user uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_old uuid;
begin
  perform public._require_admin();
  select manager_id into v_old from public.clubs where id = p_club;
  if not found then raise exception 'Verein nicht gefunden'; end if;
  if p_user is not null and (select is_ai from public.clubs where id = p_club) then raise exception 'Ein KI-Verein hat keinen Manager'; end if;
  update public.clubs set manager_id = p_user where id = p_club;
  perform public._log('manager_zugeordnet', 'Manager zugeordnet',
    jsonb_build_object('club_id', p_club, 'manager_id', v_old),
    jsonb_build_object('club_id', p_club, 'manager_id', p_user));
end $$;


--
-- Name: admin_confirm_reentry(uuid, uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_confirm_reentry(p_season uuid, p_club uuid, p_reason text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: admin_correct_result(uuid, integer, integer, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_correct_result(p_match uuid, p_home_chances integer, p_away_chances integer, p_reason text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: admin_create_club(text, text, text[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_create_club(p_name text, p_short text, p_colors text[]) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_id uuid;
begin
  perform public._require_admin();
  perform public._check_club(p_name, p_short, p_colors);
  insert into public.clubs (short_name, name, colors) values (p_short, btrim(p_name), p_colors) returning id into v_id;
  perform public._log('verein_angelegt', 'Verein durch Administrator angelegt', null,
    jsonb_build_object('club_id', v_id, 'name', btrim(p_name), 'short_name', p_short));
  return v_id;
end $$;


--
-- Name: admin_create_season(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_create_season(p_name text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: admin_delete_news(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_delete_news(p_id bigint) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_title text;
begin
  perform public._require_admin();
  delete from public.news where id = p_id returning title into v_title;
  if v_title is null then raise exception 'Meldung nicht gefunden'; end if;
  perform public._log('meldung_geloescht', v_title, jsonb_build_object('id', p_id), null);
end $$;


--
-- Name: admin_delete_poll(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_delete_poll(p_id bigint) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_q text;
begin
  perform public._require_admin();
  delete from public.polls where id = p_id returning question into v_q;
  if v_q is null then raise exception 'Umfrage nicht gefunden'; end if;
  perform public._log('umfrage_geloescht', v_q, jsonb_build_object('id', p_id), null);
end $$;


--
-- Name: admin_evaluate_matchday(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_evaluate_matchday(p_matchday uuid) RETURNS text
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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
end $$;


--
-- Name: admin_finish_season(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_finish_season(p_season uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: admin_generate_schedule(uuid, date, integer[], time without time zone, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_generate_schedule(p_season uuid, p_start date, p_weekdays integer[], p_time time without time zone DEFAULT '20:00:00'::time without time zone, p_double boolean DEFAULT false) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: admin_move_matchday(uuid, timestamp with time zone, text, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_move_matchday(p_matchday uuid, p_new_deadline timestamp with time zone, p_reason text, p_publish boolean DEFAULT true) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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
    jsonb_build_object('matchday_id', p_matchday, 'deadline', p_new_deadline, 'gemeldet', coalesce(p_publish, true)));
  if coalesce(p_publish, true) then
    insert into public.news (title, body, created_by, until_kind, until_season, until_number)
    values (format('Spieltag %s verschoben', v_d.number),
            format(E'Neuer Abgabeschluss: %s\nGrund: %s', public._berlin_text(p_new_deadline), btrim(p_reason)),
            auth.uid(), 'spieltag', v_d.season_id, v_d.number);
  end if;
end $$;


--
-- Name: admin_remove_club_from_season(uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_remove_club_from_season(p_season uuid, p_club uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  perform public._require_admin();
  delete from public.season_clubs where season_id = p_season and club_id = p_club;
  if not found then raise exception 'Verein nimmt an dieser Saison nicht teil'; end if;
  perform public._log('teilnehmer_entfernt', 'Verein aus der Saison entfernt',
    jsonb_build_object('season_id', p_season, 'club_id', p_club), null);
end $$;


--
-- Name: admin_save_news(bigint, text, text, text, uuid, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_save_news(p_id bigint, p_title text, p_body text, p_until text DEFAULT 'dauerhaft'::text, p_season uuid DEFAULT NULL::uuid, p_number integer DEFAULT NULL::integer) RETURNS bigint
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_id bigint; v_until text := coalesce(p_until, 'dauerhaft');
begin
  perform public._require_admin();
  if coalesce(btrim(p_title), '') = '' then raise exception 'Bitte eine Überschrift eingeben'; end if;
  if char_length(btrim(p_title)) > 120 then raise exception 'Die Überschrift ist zu lang (höchstens 120 Zeichen)'; end if;
  if char_length(coalesce(p_body, '')) > 4000 then raise exception 'Der Text ist zu lang (höchstens 4000 Zeichen)'; end if;
  if v_until not in ('auswertung', 'spieltag', 'saisonende', 'dauerhaft') then raise exception 'Unbekannte Laufzeit'; end if;
  if v_until in ('spieltag', 'saisonende') and p_season is null then raise exception 'Für diese Laufzeit wird eine Saison gebraucht'; end if;
  if v_until = 'spieltag' and not exists (select 1 from public.matchdays where season_id = p_season and number = p_number) then
    raise exception 'Diesen Spieltag gibt es in der Saison nicht';
  end if;
  if p_id is null then
    insert into public.news (title, body, created_by, until_kind, until_season, until_number)
    values (btrim(p_title), coalesce(p_body, ''), auth.uid(), v_until,
            case when v_until in ('spieltag', 'saisonende') then p_season end,
            case when v_until = 'spieltag' then p_number end)
    returning id into v_id;
    perform public._log('meldung_veroeffentlicht', btrim(p_title), null, jsonb_build_object('id', v_id, 'bis', v_until));
  else
    update public.news set title = btrim(p_title), body = coalesce(p_body, ''), updated_at = now(),
           until_kind = v_until,
           until_season = case when v_until in ('spieltag', 'saisonende') then p_season end,
           until_number = case when v_until = 'spieltag' then p_number end
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'Meldung nicht gefunden'; end if;
    perform public._log('meldung_bearbeitet', btrim(p_title), null, jsonb_build_object('id', v_id, 'bis', v_until));
  end if;
  return v_id;
end $$;


--
-- Name: admin_save_poll(text, text[], boolean, text, integer, text, integer, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_save_poll(p_question text, p_options text[], p_multi boolean, p_vote_until text, p_vote_number integer, p_show_until text, p_show_number integer, p_season uuid) RETURNS bigint
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: admin_set_club_ai(uuid, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_set_club_ai(p_club uuid, p_ai boolean) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: admin_set_derbies(uuid, uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_set_derbies(p_club uuid, p_erz uuid, p_derby uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_old jsonb;
begin
  perform public._require_admin();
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
end $$;


--
-- Name: admin_set_max_per_week(uuid, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_set_max_per_week(p_season uuid, p_max integer) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: admin_start_season(uuid, uuid, integer[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_start_season(p_season uuid, p_previous_season uuid DEFAULT NULL::uuid, p_bonus integer[] DEFAULT NULL::integer[]) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_status text; v_n int; v_prev_status text; v_prev_name text;
        v_bonus int[]; v_payout int[]; r record; i int;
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

  -- Prämien dieser Saison (Standard: Werte der letzten Saison, sonst 3,1,0,0,0)
  v_bonus := coalesce(p_bonus,
    (select bonus_scheme from public.seasons
      where id <> p_season and cardinality(bonus_scheme) = 5
      order by created_at desc limit 1),
    '{3,1,0,0,0}');
  if cardinality(v_bonus) <> 5 or exists (select 1 from unnest(v_bonus) b where b is null or b not between 0 and 10) then
    raise exception 'Bitte für Platz 1 bis 5 je 0 bis 10 Prämienchancen angeben';
  end if;
  for i in 2 .. 5 loop
    if v_bonus[i] > v_bonus[i - 1] then
      raise exception 'Platz % darf keine höhere Prämie bekommen als Platz %', i, i - 1;
    end if;
  end loop;

  -- Auszahlung der Prämien der Vorsaison (nach den damals festgelegten Werten)
  update public.season_clubs set bonus_chances = 0 where season_id = p_season;
  if p_previous_season is not null then
    select status, name, bonus_scheme into v_prev_status, v_prev_name, v_payout
      from public.seasons where id = p_previous_season;
    if v_prev_status is distinct from 'beendet' then
      raise exception 'Die Vorsaison ist noch nicht beendet';
    end if;
    if cardinality(v_payout) = 5 then
      update public.season_clubs sc
         set bonus_chances = v_payout[t.rank]
        from public.league_table(p_previous_season) t
       where sc.season_id = p_season and sc.club_id = t.club_id and t.rank between 1 and 5;
    end if;
  end if;

  for r in select sc.club_id, sc.bonus_chances,
                  (select t.rank from public.league_table(p_previous_season) t where t.club_id = sc.club_id) as prev_rank
             from public.season_clubs sc where sc.season_id = p_season loop
    insert into public.budget_ledger (season_id, club_id, kind, amount, reason, created_by)
    values (p_season, r.club_id, 'start', (v_n - 1) * (case when (select double_round from public.seasons where id = p_season) then 10 else 5 end),
            format('Startbudget: %s Gegner × %s Chancen', v_n - 1, case when (select double_round from public.seasons where id = p_season) then 10 else 5 end), auth.uid());
    if r.bonus_chances > 0 then
      insert into public.budget_ledger (season_id, club_id, kind, amount, reason, created_by)
      values (p_season, r.club_id, 'bonus', r.bonus_chances,
              format('Prämie für Platz %s in %s', r.prev_rank, v_prev_name), auth.uid());
    end if;
  end loop;

  update public.seasons set status = 'laufend', start_at = now(), bonus_scheme = v_bonus where id = p_season;
  perform public._log('saison_gestartet', 'Saison freigegeben',
    jsonb_build_object('season_id', p_season, 'status', 'planung'),
    jsonb_build_object('season_id', p_season, 'status', 'laufend', 'vereine', v_n,
                       'praemien_dieser_saison', v_bonus,
                       'ausgezahlt_aus', p_previous_season, 'ausgezahlte_praemien', v_payout));
end $$;


--
-- Name: admin_update_club(uuid, text, text, text[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.admin_update_club(p_club uuid, p_name text, p_short text, p_colors text[]) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_old public.clubs%rowtype;
begin
  perform public._require_admin();
  select * into v_old from public.clubs where id = p_club for update;
  if not found then raise exception 'Verein nicht gefunden'; end if;
  perform public._check_club(p_name, p_short, p_colors, p_club);
  update public.clubs set name = btrim(p_name), short_name = p_short, colors = p_colors where id = p_club;
  perform public._log('verein_bearbeitet', 'Verein durch Administrator bearbeitet',
    jsonb_build_object('club_id', p_club, 'name', v_old.name, 'short_name', v_old.short_name, 'colors', v_old.colors),
    jsonb_build_object('club_id', p_club, 'name', btrim(p_name), 'short_name', p_short, 'colors', p_colors));
end $$;


--
-- Name: champions(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.champions() RETURNS TABLE(season_id uuid, season_name text, started_at timestamp with time zone, club_id uuid, points integer, goal_diff integer, participants integer)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select s.id, s.name, coalesce(s.start_at, s.created_at), t.club_id, t.points, t.goal_diff,
         (select count(*)::int from public.season_clubs sc where sc.season_id = s.id)
    from public.seasons s
    cross join lateral public.league_table(s.id) t
   where s.status = 'beendet' and t.rank = 1 and t.played > 0
   order by coalesce(s.start_at, s.created_at) desc, t.club_id;
$$;


--
-- Name: check_budget_after(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.check_budget_after() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_season uuid;
begin
  if coalesce(current_setting('app.system', true), '') = 'on' then
    return null;
  end if;
  select d.season_id into v_season
    from public.matches m join public.matchdays d on d.id = m.matchday_id
   where m.id = new.match_id;
  if public._budget_available(v_season, new.club_id) < 0 then
    raise exception 'Nicht genug Chancen verfügbar';
  end if;
  return null;
end $$;


--
-- Name: create_my_club(text, text, text[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.create_my_club(p_name text, p_short text, p_colors text[]) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'Bitte zuerst anmelden'; end if;
  if exists (select 1 from public.clubs where manager_id = auth.uid()) then
    raise exception 'Du hast bereits einen Verein';
  end if;
  perform public._check_club(p_name, p_short, p_colors);
  insert into public.clubs (short_name, name, manager_id, colors)
  values (p_short, btrim(p_name), auth.uid(), p_colors)
  returning id into v_id;
  perform public._auto_register(v_id);
  perform public._log('verein_gegruendet', 'Manager gründet seinen Verein', null,
    jsonb_build_object('club_id', v_id, 'name', btrim(p_name), 'short_name', p_short, 'colors', p_colors));
  return v_id;
end $$;


--
-- Name: delete_submission(uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.delete_submission(p_match uuid, p_club uuid DEFAULT NULL::uuid) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: eternal_table(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eternal_table() RETURNS TABLE(rank integer, club_id uuid, seasons integer, played integer, won integer, drawn integer, lost integer, goals_for integer, goals_against integer, goal_diff integer, points integer, titles integer)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  with all_rows as (
    select t.* , (t.rank = 1 and t.played > 0) as champ
      from public.seasons s cross join lateral public.league_table(s.id) t
     where s.status = 'beendet'
  ),
  agg as (
    select club_id, count(*)::int as seasons, sum(played)::int as played, sum(won)::int as won,
           sum(drawn)::int as drawn, sum(lost)::int as lost, sum(goals_for)::int as gf,
           sum(goals_against)::int as ga, sum(points)::int as pts, (count(*) filter (where champ))::int as titles
      from all_rows group by club_id
  )
  select (rank() over (order by pts desc, gf - ga desc, won desc, titles desc))::int,
         club_id, seasons, played, won, drawn, lost, gf, ga, gf - ga, pts, titles
    from agg order by 1;
$$;


--
-- Name: forbid_delete(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.forbid_delete() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
  raise exception 'Historische Daten dürfen nicht gelöscht werden (%)', tg_table_name;
end $$;


--
-- Name: forbid_update(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.forbid_update() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
  raise exception 'Buchungen und Protokolleinträge sind unveränderlich (%)', tg_table_name;
end $$;


--
-- Name: freeze_season_clubs(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.freeze_season_clubs() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_status text;
begin
  select status into v_status from public.seasons
   where id = coalesce(new.season_id, old.season_id);
  if tg_op in ('INSERT','DELETE') and v_status <> 'planung' then
    raise exception 'Die Teilnehmerliste ist eingefroren';
  end if;
  if tg_op = 'UPDATE' and (new.season_id <> old.season_id or new.club_id <> old.club_id) then
    raise exception 'Verein und Saison eines Teilnehmers sind nicht änderbar';
  end if;
  return coalesce(new, old);
end $$;


--
-- Name: guard_one_match_per_matchday(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.guard_one_match_per_matchday() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  -- Sperre auf den Spieltag: gleichzeitige Einträge werden nacheinander geprüft
  perform 1 from public.matchdays where id = new.matchday_id for update;
  if exists (
    select 1 from public.matches m
     where m.matchday_id = new.matchday_id
       and m.id <> new.id
       and (m.home_club_id in (new.home_club_id, new.away_club_id)
         or m.away_club_id in (new.home_club_id, new.away_club_id))
  ) then
    raise exception 'Ein Verein ist an diesem Spieltag bereits angesetzt';
  end if;
  return new;
end $$;


--
-- Name: guard_submissions(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.guard_submissions() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_match public.matches%rowtype; v_md public.matchdays%rowtype; v_club uuid;
begin
  if coalesce(current_setting('app.system', true), '') = 'on' then
    return coalesce(new, old);
  end if;
  if tg_op = 'UPDATE' and (new.match_id <> old.match_id or new.club_id <> old.club_id) then
    raise exception 'Spiel und Verein einer Abgabe sind nicht änderbar';
  end if;
  select * into v_match from public.matches where id = coalesce(new.match_id, old.match_id);
  select * into v_md    from public.matchdays where id = v_match.matchday_id;
  if v_md.evaluated_at is not null or now() >= v_md.deadline then
    raise exception 'Abgabeschluss überschritten oder Spieltag bereits ausgewertet';
  end if;
  v_club := coalesce(new.club_id, old.club_id);
  if v_club not in (v_match.home_club_id, v_match.away_club_id) then
    raise exception 'Dieser Verein spielt nicht in diesem Spiel';
  end if;
  if not (public.is_admin() or v_club in (select public.my_club_ids())) then
    raise exception 'Keine Berechtigung';
  end if;
  if tg_op = 'UPDATE' then new.updated_at := now(); end if;
  return coalesce(new, old);
end $$;


--
-- Name: handle_new_user(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.handle_new_user() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  insert into public.profiles (user_id, display_name)
  values (new.id, coalesce(new.raw_user_meta_data->>'display_name', split_part(new.email, '@', 1)));
  return new;
end $$;


--
-- Name: is_admin(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.is_admin() RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select coalesce((select is_admin from public.profiles where user_id = auth.uid()), false);
$$;


--
-- Name: league_table(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.league_table(p_season uuid) RETURNS TABLE(rank integer, club_id uuid, short_name text, name text, played integer, won integer, drawn integer, lost integer, goals_for integer, goals_against integer, goal_diff integer, points integer, is_inactive boolean)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: my_budget(uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.my_budget(p_season uuid, p_club uuid DEFAULT NULL::uuid) RETURNS integer
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_club uuid := p_club;
begin
  if v_club is null then
    select id into v_club from public.clubs where manager_id = auth.uid();
  end if;
  if v_club is null then
    raise exception 'Kein Verein gefunden';
  end if;
  if not (public.is_admin()
          or exists (select 1 from public.clubs where id = v_club and manager_id = auth.uid())) then
    raise exception 'Keine Berechtigung';
  end if;
  return public._budget_available(p_season, v_club);
end $$;


--
-- Name: my_club_ids(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.my_club_ids() RETURNS SETOF uuid
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select id from public.clubs where manager_id = auth.uid();
$$;


--
-- Name: polls_feed(boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.polls_feed(p_all boolean DEFAULT false) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: register_club(uuid, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.register_club(p_club uuid, p_on boolean) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: request_reentry(uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.request_reentry(p_season uuid, p_club uuid DEFAULT NULL::uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: set_club_logo(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.set_club_logo(p_club uuid, p_path text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
begin
  if auth.uid() is null then raise exception 'Bitte zuerst anmelden'; end if;
  if not (public.is_admin() or exists (select 1 from public.clubs where id = p_club and manager_id = auth.uid())) then
    raise exception 'Keine Berechtigung für diesen Verein';
  end if;
  if p_path is not null and p_path !~ ('^' || p_club::text || '/[A-Za-z0-9._-]+\.(png|jpg|jpeg)$') then
    raise exception 'Ungültiger Dateipfad für das Logo';
  end if;
  update public.clubs set logo_path = p_path where id = p_club;
  if not found then raise exception 'Verein nicht gefunden'; end if;
end $_$;


--
-- Name: set_club_nick(uuid, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.set_club_nick(p_club uuid, p_nick text, p_genus text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_c public.clubs%rowtype; v_nick text := nullif(btrim(coalesce(p_nick, '')), '');
begin
  if auth.uid() is null then raise exception 'Bitte zuerst anmelden'; end if;
  select * into v_c from public.clubs where id = p_club for update;
  if not found then raise exception 'Verein nicht gefunden'; end if;
  if not public.is_admin() then
    if v_c.manager_id is distinct from auth.uid() then raise exception 'Keine Berechtigung für diesen Verein'; end if;
    if v_c.nick is not null then raise exception 'Den Spitznamen kann nur der Administrator ändern'; end if;
    if v_nick is null then return; end if;
  end if;
  if v_nick is not null then
    if char_length(v_nick) not between 2 and 30 then raise exception 'Der Spitzname braucht 2 bis 30 Zeichen'; end if;
    if p_genus is null or p_genus not in ('m', 'f', 'n', 'pl') then raise exception 'Bitte den Artikel wählen'; end if;
    if v_nick ~* '^(der|die|das)\s' then raise exception 'Bitte den Spitznamen ohne Artikel eingeben, den Artikel wählst du daneben'; end if;
  end if;
  update public.clubs set nick = v_nick, nick_genus = case when v_nick is null then null else p_genus end where id = p_club;
  perform public._log('spitzname_gesetzt', coalesce(v_nick, 'Spitzname entfernt'),
    jsonb_build_object('club_id', p_club, 'nick', v_c.nick, 'genus', v_c.nick_genus),
    jsonb_build_object('club_id', p_club, 'nick', v_nick, 'genus', p_genus));
end $$;


--
-- Name: submit_chances(uuid, integer, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.submit_chances(p_match uuid, p_chances integer, p_club uuid DEFAULT NULL::uuid) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: vote_poll(bigint, bigint[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.vote_poll(p_poll bigint, p_options bigint[]) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: ai_plans; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ai_plans (
    season_id uuid NOT NULL,
    club_id uuid NOT NULL,
    plan text NOT NULL,
    CONSTRAINT ai_plans_plan_check CHECK ((plan = ANY (ARRAY['gleichmaessig'::text, 'heimstark'::text, 'spaetzuender'::text, 'launisch'::text])))
);


--
-- Name: budget_ledger; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.budget_ledger (
    id bigint NOT NULL,
    season_id uuid NOT NULL,
    club_id uuid NOT NULL,
    match_id uuid,
    kind text NOT NULL,
    amount integer NOT NULL,
    reason text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    created_by uuid,
    CONSTRAINT budget_ledger_check CHECK ((((kind = ANY (ARRAY['start'::text, 'bonus'::text])) AND (amount > 0)) OR ((kind = ANY (ARRAY['verbrauch'::text, 'strafe'::text])) AND (amount <= 0)) OR ((kind = 'korrektur'::text) AND (amount <> 0)))),
    CONSTRAINT budget_ledger_kind_check CHECK ((kind = ANY (ARRAY['start'::text, 'bonus'::text, 'verbrauch'::text, 'strafe'::text, 'korrektur'::text])))
);


--
-- Name: budget_ledger_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.budget_ledger ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.budget_ledger_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: change_log; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.change_log (
    id bigint NOT NULL,
    at timestamp with time zone DEFAULT now() NOT NULL,
    user_id uuid,
    action text NOT NULL,
    reason text NOT NULL,
    old_values jsonb,
    new_values jsonb
);


--
-- Name: change_log_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.change_log ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.change_log_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: club_derbies; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.club_derbies (
    club_id uuid NOT NULL,
    rival_id uuid NOT NULL,
    rank integer NOT NULL,
    CONSTRAINT club_derbies_check CHECK ((club_id <> rival_id)),
    CONSTRAINT club_derbies_rank_check CHECK ((rank = ANY (ARRAY[1, 2])))
);


--
-- Name: clubs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.clubs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    short_name text NOT NULL,
    name text NOT NULL,
    manager_id uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    colors text[],
    logo_path text,
    nick text,
    nick_genus text,
    registered boolean DEFAULT false NOT NULL,
    is_ai boolean DEFAULT false NOT NULL,
    CONSTRAINT clubs_nick_check CHECK ((((nick IS NULL) AND (nick_genus IS NULL)) OR (((char_length(btrim(nick)) >= 2) AND (char_length(btrim(nick)) <= 30)) AND (nick_genus = ANY (ARRAY['m'::text, 'f'::text, 'n'::text, 'pl'::text]))))),
    CONSTRAINT clubs_short_name_check CHECK ((short_name ~ '^[A-Z0-9ÄÖÜ]{2,5}$'::text))
);


--
-- Name: match_reports; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.match_reports (
    match_id uuid NOT NULL,
    matchday_id uuid NOT NULL,
    season_id uuid NOT NULL,
    category text NOT NULL,
    weight integer NOT NULL,
    headline text NOT NULL,
    body text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: matchdays; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.matchdays (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    season_id uuid NOT NULL,
    number integer NOT NULL,
    round text NOT NULL,
    deadline timestamp with time zone NOT NULL,
    evaluated_at timestamp with time zone,
    CONSTRAINT matchdays_number_check CHECK ((number > 0)),
    CONSTRAINT matchdays_round_check CHECK ((round = ANY (ARRAY['hin'::text, 'rueck'::text])))
);


--
-- Name: matches; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.matches (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    matchday_id uuid NOT NULL,
    home_club_id uuid NOT NULL,
    away_club_id uuid NOT NULL,
    home_goals integer,
    away_goals integer,
    home_missed boolean,
    away_missed boolean,
    CONSTRAINT matches_away_goals_check CHECK ((away_goals >= 0)),
    CONSTRAINT matches_check CHECK ((home_club_id <> away_club_id)),
    CONSTRAINT matches_check1 CHECK (((home_goals IS NULL) = (away_goals IS NULL))),
    CONSTRAINT matches_home_goals_check CHECK ((home_goals >= 0))
);


--
-- Name: news; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.news (
    id bigint NOT NULL,
    title text NOT NULL,
    body text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone,
    created_by uuid,
    until_kind text DEFAULT 'dauerhaft'::text NOT NULL,
    until_season uuid,
    until_number integer,
    CONSTRAINT news_body_check CHECK ((char_length(body) <= 4000)),
    CONSTRAINT news_title_check CHECK (((char_length(btrim(title)) >= 1) AND (char_length(btrim(title)) <= 120))),
    CONSTRAINT news_until_check CHECK (((until_kind = ANY (ARRAY['auswertung'::text, 'spieltag'::text, 'saisonende'::text, 'dauerhaft'::text])) AND ((until_kind <> 'spieltag'::text) OR ((until_season IS NOT NULL) AND (until_number IS NOT NULL))) AND ((until_kind <> 'saisonende'::text) OR (until_season IS NOT NULL))))
);


--
-- Name: news_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.news ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.news_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: poll_options; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.poll_options (
    id bigint NOT NULL,
    poll_id bigint NOT NULL,
    pos integer NOT NULL,
    label text NOT NULL
);


--
-- Name: poll_options_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.poll_options ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.poll_options_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: poll_votes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.poll_votes (
    poll_id bigint NOT NULL,
    option_id bigint NOT NULL,
    user_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: polls; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.polls (
    id bigint NOT NULL,
    question text NOT NULL,
    multi boolean DEFAULT false NOT NULL,
    vote_kind text NOT NULL,
    vote_season uuid,
    vote_number integer,
    show_kind text NOT NULL,
    show_season uuid,
    show_number integer,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    created_by uuid,
    CONSTRAINT polls_show_kind_check CHECK ((show_kind = ANY (ARRAY['auswertung'::text, 'spieltag'::text, 'saisonende'::text, 'dauerhaft'::text]))),
    CONSTRAINT polls_vote_kind_check CHECK ((vote_kind = ANY (ARRAY['auswertung'::text, 'spieltag'::text, 'saisonende'::text, 'dauerhaft'::text])))
);


--
-- Name: polls_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.polls ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.polls_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: profiles; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.profiles (
    user_id uuid NOT NULL,
    display_name text NOT NULL,
    is_admin boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: season_clubs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.season_clubs (
    season_id uuid NOT NULL,
    club_id uuid NOT NULL,
    bonus_chances integer DEFAULT 0 NOT NULL,
    miss_streak integer DEFAULT 0 NOT NULL,
    is_inactive boolean DEFAULT false NOT NULL,
    reentry_requested boolean DEFAULT false NOT NULL,
    CONSTRAINT season_clubs_bonus_chances_check CHECK ((bonus_chances >= 0)),
    CONSTRAINT season_clubs_miss_streak_check CHECK ((miss_streak >= 0))
);


--
-- Name: season_reports; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.season_reports (
    season_id uuid NOT NULL,
    headline text NOT NULL,
    body text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: seasons; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.seasons (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    status text DEFAULT 'planung'::text NOT NULL,
    start_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    max_per_week integer DEFAULT 2 NOT NULL,
    bonus_scheme integer[],
    double_round boolean DEFAULT false NOT NULL,
    CONSTRAINT seasons_max_per_week_check CHECK (((max_per_week >= 1) AND (max_per_week <= 7))),
    CONSTRAINT seasons_status_check CHECK ((status = ANY (ARRAY['planung'::text, 'laufend'::text, 'beendet'::text])))
);


--
-- Name: submissions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.submissions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    match_id uuid NOT NULL,
    club_id uuid NOT NULL,
    chances integer NOT NULL,
    source text DEFAULT 'manager'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT submissions_chances_check CHECK ((chances >= 0)),
    CONSTRAINT submissions_source_check CHECK ((source = ANY (ARRAY['manager'::text, 'auto'::text, 'admin'::text, 'ki'::text])))
);


--
-- Name: v_club_managers; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_club_managers AS
 SELECT c.id AS club_id,
    p.display_name
   FROM (public.clubs c
     JOIN public.profiles p ON ((p.user_id = c.manager_id)));


--
-- Name: v_club_status; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_club_status AS
 SELECT season_id,
    club_id,
    is_inactive
   FROM public.season_clubs;


--
-- Name: v_news; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_news AS
 SELECT id,
    title,
    body,
    created_at,
    updated_at,
    until_kind,
    until_season,
    until_number,
        CASE until_kind
            WHEN 'dauerhaft'::text THEN true
            WHEN 'auswertung'::text THEN (NOT (EXISTS ( SELECT 1
               FROM public.matchdays d
              WHERE (d.evaluated_at > n.created_at))))
            WHEN 'spieltag'::text THEN (NOT (EXISTS ( SELECT 1
               FROM public.matchdays d
              WHERE ((d.season_id = n.until_season) AND (d.number = n.until_number) AND (d.evaluated_at IS NOT NULL)))))
            WHEN 'saisonende'::text THEN COALESCE((( SELECT s.status
               FROM public.seasons s
              WHERE (s.id = n.until_season)) <> 'beendet'::text), true)
            ELSE NULL::boolean
        END AS active
   FROM public.news n;


--
-- Name: v_submission_status; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_submission_status AS
 SELECT m.id AS match_id,
    c.club_id,
    (EXISTS ( SELECT 1
           FROM public.submissions s
          WHERE ((s.match_id = m.id) AND (s.club_id = c.club_id)))) AS submitted
   FROM (public.matches m
     CROSS JOIN LATERAL ( VALUES (m.home_club_id), (m.away_club_id)) c(club_id));


--
-- Name: ai_plans ai_plans_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_plans
    ADD CONSTRAINT ai_plans_pkey PRIMARY KEY (season_id, club_id);


--
-- Name: budget_ledger budget_ledger_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.budget_ledger
    ADD CONSTRAINT budget_ledger_pkey PRIMARY KEY (id);


--
-- Name: change_log change_log_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.change_log
    ADD CONSTRAINT change_log_pkey PRIMARY KEY (id);


--
-- Name: club_derbies club_derbies_club_id_rival_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.club_derbies
    ADD CONSTRAINT club_derbies_club_id_rival_id_key UNIQUE (club_id, rival_id);


--
-- Name: club_derbies club_derbies_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.club_derbies
    ADD CONSTRAINT club_derbies_pkey PRIMARY KEY (club_id, rank);


--
-- Name: clubs clubs_manager_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.clubs
    ADD CONSTRAINT clubs_manager_id_key UNIQUE (manager_id);


--
-- Name: clubs clubs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.clubs
    ADD CONSTRAINT clubs_pkey PRIMARY KEY (id);


--
-- Name: clubs clubs_short_name_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.clubs
    ADD CONSTRAINT clubs_short_name_key UNIQUE (short_name);


--
-- Name: match_reports match_reports_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.match_reports
    ADD CONSTRAINT match_reports_pkey PRIMARY KEY (match_id);


--
-- Name: matchdays matchdays_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.matchdays
    ADD CONSTRAINT matchdays_pkey PRIMARY KEY (id);


--
-- Name: matchdays matchdays_season_id_number_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.matchdays
    ADD CONSTRAINT matchdays_season_id_number_key UNIQUE (season_id, number);


--
-- Name: matches matches_matchday_id_away_club_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.matches
    ADD CONSTRAINT matches_matchday_id_away_club_id_key UNIQUE (matchday_id, away_club_id);


--
-- Name: matches matches_matchday_id_home_club_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.matches
    ADD CONSTRAINT matches_matchday_id_home_club_id_key UNIQUE (matchday_id, home_club_id);


--
-- Name: matches matches_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.matches
    ADD CONSTRAINT matches_pkey PRIMARY KEY (id);


--
-- Name: news news_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.news
    ADD CONSTRAINT news_pkey PRIMARY KEY (id);


--
-- Name: poll_options poll_options_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.poll_options
    ADD CONSTRAINT poll_options_pkey PRIMARY KEY (id);


--
-- Name: poll_votes poll_votes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.poll_votes
    ADD CONSTRAINT poll_votes_pkey PRIMARY KEY (poll_id, user_id, option_id);


--
-- Name: polls polls_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.polls
    ADD CONSTRAINT polls_pkey PRIMARY KEY (id);


--
-- Name: profiles profiles_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_pkey PRIMARY KEY (user_id);


--
-- Name: season_clubs season_clubs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.season_clubs
    ADD CONSTRAINT season_clubs_pkey PRIMARY KEY (season_id, club_id);


--
-- Name: season_reports season_reports_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.season_reports
    ADD CONSTRAINT season_reports_pkey PRIMARY KEY (season_id);


--
-- Name: seasons seasons_name_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.seasons
    ADD CONSTRAINT seasons_name_key UNIQUE (name);


--
-- Name: seasons seasons_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.seasons
    ADD CONSTRAINT seasons_pkey PRIMARY KEY (id);


--
-- Name: submissions submissions_match_id_club_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.submissions
    ADD CONSTRAINT submissions_match_id_club_id_key UNIQUE (match_id, club_id);


--
-- Name: submissions submissions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.submissions
    ADD CONSTRAINT submissions_pkey PRIMARY KEY (id);


--
-- Name: budget_ledger_season_id_club_id_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX budget_ledger_season_id_club_id_idx ON public.budget_ledger USING btree (season_id, club_id);


--
-- Name: clubs_name_unique; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX clubs_name_unique ON public.clubs USING btree (lower(btrim(name)));


--
-- Name: match_reports_md; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX match_reports_md ON public.match_reports USING btree (matchday_id);


--
-- Name: matches_matchday_id_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX matches_matchday_id_idx ON public.matches USING btree (matchday_id);


--
-- Name: submissions_club_id_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX submissions_club_id_idx ON public.submissions USING btree (club_id);


--
-- Name: submissions budget_check; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER budget_check AFTER INSERT OR UPDATE ON public.submissions FOR EACH ROW EXECUTE FUNCTION public.check_budget_after();


--
-- Name: season_clubs freeze_participants; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER freeze_participants BEFORE INSERT OR DELETE OR UPDATE ON public.season_clubs FOR EACH ROW EXECUTE FUNCTION public.freeze_season_clubs();


--
-- Name: submissions guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER guard BEFORE INSERT OR DELETE OR UPDATE ON public.submissions FOR EACH ROW EXECUTE FUNCTION public.guard_submissions();


--
-- Name: matchdays matchday_reports; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER matchday_reports AFTER UPDATE OF evaluated_at ON public.matchdays FOR EACH ROW WHEN (((old.evaluated_at IS NULL) AND (new.evaluated_at IS NOT NULL))) EXECUTE FUNCTION public._trg_reports();


--
-- Name: budget_ledger no_delete; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER no_delete BEFORE DELETE ON public.budget_ledger FOR EACH ROW EXECUTE FUNCTION public.forbid_delete();


--
-- Name: change_log no_delete; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER no_delete BEFORE DELETE ON public.change_log FOR EACH ROW EXECUTE FUNCTION public.forbid_delete();


--
-- Name: clubs no_delete; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER no_delete BEFORE DELETE ON public.clubs FOR EACH ROW EXECUTE FUNCTION public.forbid_delete();


--
-- Name: matchdays no_delete; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER no_delete BEFORE DELETE ON public.matchdays FOR EACH ROW EXECUTE FUNCTION public.forbid_delete();


--
-- Name: matches no_delete; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER no_delete BEFORE DELETE ON public.matches FOR EACH ROW EXECUTE FUNCTION public.forbid_delete();


--
-- Name: seasons no_delete; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER no_delete BEFORE DELETE ON public.seasons FOR EACH ROW EXECUTE FUNCTION public.forbid_delete();


--
-- Name: budget_ledger no_update; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER no_update BEFORE UPDATE ON public.budget_ledger FOR EACH ROW EXECUTE FUNCTION public.forbid_update();


--
-- Name: change_log no_update; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER no_update BEFORE UPDATE ON public.change_log FOR EACH ROW EXECUTE FUNCTION public.forbid_update();


--
-- Name: matches one_match_per_matchday; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER one_match_per_matchday BEFORE INSERT OR UPDATE OF matchday_id, home_club_id, away_club_id ON public.matches FOR EACH ROW EXECUTE FUNCTION public.guard_one_match_per_matchday();


--
-- Name: seasons season_report; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER season_report AFTER UPDATE OF status ON public.seasons FOR EACH ROW WHEN (((old.status IS DISTINCT FROM 'beendet'::text) AND (new.status = 'beendet'::text))) EXECUTE FUNCTION public._trg_season_report();


--
-- Name: ai_plans ai_plans_club_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_plans
    ADD CONSTRAINT ai_plans_club_id_fkey FOREIGN KEY (club_id) REFERENCES public.clubs(id);


--
-- Name: ai_plans ai_plans_season_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_plans
    ADD CONSTRAINT ai_plans_season_id_fkey FOREIGN KEY (season_id) REFERENCES public.seasons(id);


--
-- Name: budget_ledger budget_ledger_club_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.budget_ledger
    ADD CONSTRAINT budget_ledger_club_id_fkey FOREIGN KEY (club_id) REFERENCES public.clubs(id);


--
-- Name: budget_ledger budget_ledger_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.budget_ledger
    ADD CONSTRAINT budget_ledger_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(user_id);


--
-- Name: budget_ledger budget_ledger_match_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.budget_ledger
    ADD CONSTRAINT budget_ledger_match_id_fkey FOREIGN KEY (match_id) REFERENCES public.matches(id);


--
-- Name: budget_ledger budget_ledger_season_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.budget_ledger
    ADD CONSTRAINT budget_ledger_season_id_fkey FOREIGN KEY (season_id) REFERENCES public.seasons(id);


--
-- Name: change_log change_log_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.change_log
    ADD CONSTRAINT change_log_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(user_id);


--
-- Name: club_derbies club_derbies_club_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.club_derbies
    ADD CONSTRAINT club_derbies_club_id_fkey FOREIGN KEY (club_id) REFERENCES public.clubs(id);


--
-- Name: club_derbies club_derbies_rival_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.club_derbies
    ADD CONSTRAINT club_derbies_rival_id_fkey FOREIGN KEY (rival_id) REFERENCES public.clubs(id);


--
-- Name: clubs clubs_manager_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.clubs
    ADD CONSTRAINT clubs_manager_id_fkey FOREIGN KEY (manager_id) REFERENCES public.profiles(user_id);


--
-- Name: match_reports match_reports_match_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.match_reports
    ADD CONSTRAINT match_reports_match_id_fkey FOREIGN KEY (match_id) REFERENCES public.matches(id);


--
-- Name: match_reports match_reports_matchday_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.match_reports
    ADD CONSTRAINT match_reports_matchday_id_fkey FOREIGN KEY (matchday_id) REFERENCES public.matchdays(id);


--
-- Name: match_reports match_reports_season_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.match_reports
    ADD CONSTRAINT match_reports_season_id_fkey FOREIGN KEY (season_id) REFERENCES public.seasons(id);


--
-- Name: matchdays matchdays_season_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.matchdays
    ADD CONSTRAINT matchdays_season_id_fkey FOREIGN KEY (season_id) REFERENCES public.seasons(id);


--
-- Name: matches matches_away_club_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.matches
    ADD CONSTRAINT matches_away_club_id_fkey FOREIGN KEY (away_club_id) REFERENCES public.clubs(id);


--
-- Name: matches matches_home_club_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.matches
    ADD CONSTRAINT matches_home_club_id_fkey FOREIGN KEY (home_club_id) REFERENCES public.clubs(id);


--
-- Name: matches matches_matchday_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.matches
    ADD CONSTRAINT matches_matchday_id_fkey FOREIGN KEY (matchday_id) REFERENCES public.matchdays(id);


--
-- Name: news news_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.news
    ADD CONSTRAINT news_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(user_id);


--
-- Name: news news_until_season_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.news
    ADD CONSTRAINT news_until_season_fkey FOREIGN KEY (until_season) REFERENCES public.seasons(id);


--
-- Name: poll_options poll_options_poll_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.poll_options
    ADD CONSTRAINT poll_options_poll_id_fkey FOREIGN KEY (poll_id) REFERENCES public.polls(id) ON DELETE CASCADE;


--
-- Name: poll_votes poll_votes_option_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.poll_votes
    ADD CONSTRAINT poll_votes_option_id_fkey FOREIGN KEY (option_id) REFERENCES public.poll_options(id) ON DELETE CASCADE;


--
-- Name: poll_votes poll_votes_poll_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.poll_votes
    ADD CONSTRAINT poll_votes_poll_id_fkey FOREIGN KEY (poll_id) REFERENCES public.polls(id) ON DELETE CASCADE;


--
-- Name: polls polls_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.polls
    ADD CONSTRAINT polls_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(user_id);


--
-- Name: polls polls_show_season_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.polls
    ADD CONSTRAINT polls_show_season_fkey FOREIGN KEY (show_season) REFERENCES public.seasons(id);


--
-- Name: polls polls_vote_season_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.polls
    ADD CONSTRAINT polls_vote_season_fkey FOREIGN KEY (vote_season) REFERENCES public.seasons(id);


--
-- Name: profiles profiles_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id);


--
-- Name: season_clubs season_clubs_club_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.season_clubs
    ADD CONSTRAINT season_clubs_club_id_fkey FOREIGN KEY (club_id) REFERENCES public.clubs(id);


--
-- Name: season_clubs season_clubs_season_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.season_clubs
    ADD CONSTRAINT season_clubs_season_id_fkey FOREIGN KEY (season_id) REFERENCES public.seasons(id);


--
-- Name: season_reports season_reports_season_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.season_reports
    ADD CONSTRAINT season_reports_season_id_fkey FOREIGN KEY (season_id) REFERENCES public.seasons(id);


--
-- Name: submissions submissions_club_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.submissions
    ADD CONSTRAINT submissions_club_id_fkey FOREIGN KEY (club_id) REFERENCES public.clubs(id);


--
-- Name: submissions submissions_match_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.submissions
    ADD CONSTRAINT submissions_match_id_fkey FOREIGN KEY (match_id) REFERENCES public.matches(id);


--
-- Name: ai_plans; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ai_plans ENABLE ROW LEVEL SECURITY;

--
-- Name: budget_ledger; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.budget_ledger ENABLE ROW LEVEL SECURITY;

--
-- Name: change_log; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.change_log ENABLE ROW LEVEL SECURITY;

--
-- Name: club_derbies; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.club_derbies ENABLE ROW LEVEL SECURITY;

--
-- Name: clubs; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.clubs ENABLE ROW LEVEL SECURITY;

--
-- Name: match_reports; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.match_reports ENABLE ROW LEVEL SECURITY;

--
-- Name: matchdays; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.matchdays ENABLE ROW LEVEL SECURITY;

--
-- Name: matches; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.matches ENABLE ROW LEVEL SECURITY;

--
-- Name: news; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.news ENABLE ROW LEVEL SECURITY;

--
-- Name: poll_options; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.poll_options ENABLE ROW LEVEL SECURITY;

--
-- Name: poll_votes; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.poll_votes ENABLE ROW LEVEL SECURITY;

--
-- Name: polls; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.polls ENABLE ROW LEVEL SECURITY;

--
-- Name: profiles; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

--
-- Name: clubs read_clubs; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY read_clubs ON public.clubs FOR SELECT TO authenticated USING (true);


--
-- Name: club_derbies read_derbies; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY read_derbies ON public.club_derbies FOR SELECT TO authenticated USING (true);


--
-- Name: budget_ledger read_ledger; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY read_ledger ON public.budget_ledger FOR SELECT TO authenticated USING ((public.is_admin() OR (club_id IN ( SELECT public.my_club_ids() AS my_club_ids))));


--
-- Name: change_log read_log; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY read_log ON public.change_log FOR SELECT TO authenticated USING (public.is_admin());


--
-- Name: matchdays read_matchdays; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY read_matchdays ON public.matchdays FOR SELECT TO authenticated USING (true);


--
-- Name: matches read_matches; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY read_matches ON public.matches FOR SELECT TO authenticated USING (true);


--
-- Name: news read_news; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY read_news ON public.news FOR SELECT TO authenticated USING (true);


--
-- Name: profiles read_profiles; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY read_profiles ON public.profiles FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR public.is_admin()));


--
-- Name: match_reports read_reports; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY read_reports ON public.match_reports FOR SELECT TO authenticated USING (true);


--
-- Name: season_clubs read_season_clubs; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY read_season_clubs ON public.season_clubs FOR SELECT TO authenticated USING ((public.is_admin() OR (club_id IN ( SELECT public.my_club_ids() AS my_club_ids))));


--
-- Name: season_reports read_season_reports; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY read_season_reports ON public.season_reports FOR SELECT TO authenticated USING (true);


--
-- Name: seasons read_seasons; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY read_seasons ON public.seasons FOR SELECT TO authenticated USING (true);


--
-- Name: submissions read_submissions; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY read_submissions ON public.submissions FOR SELECT TO authenticated USING ((public.is_admin() OR (club_id IN ( SELECT public.my_club_ids() AS my_club_ids))));


--
-- Name: season_clubs; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.season_clubs ENABLE ROW LEVEL SECURITY;

--
-- Name: season_reports; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.season_reports ENABLE ROW LEVEL SECURITY;

--
-- Name: seasons; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.seasons ENABLE ROW LEVEL SECURITY;

--
-- Name: submissions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.submissions ENABLE ROW LEVEL SECURITY;

--
-- PostgreSQL database dump complete
--

\unrestrict kBlUZXuQ1aaUamdfmFgZ3Of50CiWWaaMbb9zscIJzDiLS4YFnjF2wZZWopcnEvI

