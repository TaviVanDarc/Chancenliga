-- Chancenliga 0.5.5: Meisterprämie
-- Die Prämien für Platz 1 bis 5 werden beim Start einer Saison für DIESE Saison festgelegt
-- und beim Start der nächsten Saison ausgezahlt. Der Admin kann die Auszahlung beim Start
-- der nächsten Saison aussetzen (p_previous_season = null).
-- Kann mehrfach ausgeführt werden.

create or replace function public.admin_start_season(
  p_season uuid, p_previous_season uuid default null, p_bonus int[] default null)
returns void language plpgsql security definer set search_path = public as $$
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
    values (p_season, r.club_id, 'start', (v_n - 1) * 5,
            format('Startbudget: %s Gegner × 5 Chancen', v_n - 1), auth.uid());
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

revoke execute on function public.admin_start_season(uuid, uuid, int[]) from public, anon;
grant execute on function public.admin_start_season(uuid, uuid, int[]) to authenticated;
