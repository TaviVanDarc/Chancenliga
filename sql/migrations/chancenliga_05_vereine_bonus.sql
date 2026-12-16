-- =====================================================================
-- Chancenliga – Schritt 3: eigene Vereine und einstellbarer Bonus
-- Freigegeben vom Projektinhaber am 07.12.2026:
--  * Jeder Manager gründet einmalig seinen Verein (Name, Kürzel,
--    1 bis 3 Farben, Logo). Danach darf er nur noch das Logo ändern,
--    alles andere ändert der Administrator.
--  * Name und Kürzel sind eindeutig. Kürzel: 2 bis 5 Zeichen A–Z, 0–9, Ä, Ö, Ü.
--  * Der Administrator kann Vereine ohne Manager anlegen und jeden Verein bearbeiten.
--  * Bonus für Platz 1 bis 5 je 0 bis 10 Chancen, beim Saisonstart
--    eingestellt; ein hinterer Platz bekommt nie mehr als ein vorderer.
--    Geteilte Plätze: jeder erhält den Bonus seines Platzes.
-- Voraussetzung: Schritte 1 bis 2c. Kann mehrfach ausgeführt werden.
-- =====================================================================

-- ---------- Spalten und Regeln ----------
alter table public.clubs add column if not exists colors text[];
alter table public.clubs add column if not exists logo_path text;
alter table public.seasons add column if not exists bonus_scheme int[];

alter table public.clubs drop constraint if exists clubs_short_name_check;
alter table public.clubs add constraint clubs_short_name_check check (short_name ~ '^[A-Z0-9ÄÖÜ]{2,5}$');
create unique index if not exists clubs_name_unique on public.clubs (lower(btrim(name)));

-- Farben für die vier Testvereine (nur falls noch keine gesetzt)
update public.clubs set colors = '{#000000,#ffffff,#1e8c3a}' where short_name = 'BMG' and colors is null;
update public.clubs set colors = '{#004d9d,#ffffff}'         where short_name = 'S04' and colors is null;
update public.clubs set colors = '{#fde100,#000000}'         where short_name = 'BVB' and colors is null;
update public.clubs set colors = '{#ffffff,#ed1c24}'         where short_name = 'KOE' and colors is null;

-- ---------- Prüfhilfe ----------
create or replace function public._check_club(p_name text, p_short text, p_colors text[], p_except uuid default null)
returns void language plpgsql stable security definer set search_path = public as $$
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
end $$;

-- ---------- Verein gründen (Manager, einmalig) ----------
create or replace function public.create_my_club(p_name text, p_short text, p_colors text[])
returns uuid language plpgsql security definer set search_path = public as $$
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
  perform public._log('verein_gegruendet', 'Manager gründet seinen Verein', null,
    jsonb_build_object('club_id', v_id, 'name', btrim(p_name), 'short_name', p_short, 'colors', p_colors));
  return v_id;
end $$;

-- ---------- Logo setzen (Manager des Vereins oder Administrator) ----------
create or replace function public.set_club_logo(p_club uuid, p_path text)
returns void language plpgsql security definer set search_path = public as $$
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
end $$;

-- ---------- Administrator: Verein anlegen und bearbeiten ----------
create or replace function public.admin_create_club(p_name text, p_short text, p_colors text[])
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  perform public._require_admin();
  perform public._check_club(p_name, p_short, p_colors);
  insert into public.clubs (short_name, name, colors) values (p_short, btrim(p_name), p_colors) returning id into v_id;
  perform public._log('verein_angelegt', 'Verein durch Administrator angelegt', null,
    jsonb_build_object('club_id', v_id, 'name', btrim(p_name), 'short_name', p_short));
  return v_id;
end $$;

create or replace function public.admin_update_club(p_club uuid, p_name text, p_short text, p_colors text[])
returns void language plpgsql security definer set search_path = public as $$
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

-- ---------- Saisonstart mit einstellbarem Bonus ----------
drop function if exists public.admin_start_season(uuid, uuid);

create or replace function public.admin_start_season(
  p_season uuid, p_previous_season uuid default null, p_bonus int[] default null)
returns void language plpgsql security definer set search_path = public as $$
declare v_status text; v_n int; v_prev_status text; v_bonus int[]; r record; i int;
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

  if p_previous_season is not null then
    select status into v_prev_status from public.seasons where id = p_previous_season;
    if v_prev_status is distinct from 'beendet' then
      raise exception 'Die Vorsaison ist noch nicht beendet';
    end if;
    v_bonus := coalesce(p_bonus, '{3,1,0,0,0}');
    if cardinality(v_bonus) <> 5 or exists (select 1 from unnest(v_bonus) b where b is null or b not between 0 and 10) then
      raise exception 'Bitte für Platz 1 bis 5 je 0 bis 10 Bonuschancen angeben';
    end if;
    for i in 2 .. 5 loop
      if v_bonus[i] > v_bonus[i - 1] then
        raise exception 'Platz % darf nicht mehr Bonuschancen bekommen als Platz %', i, i - 1;
      end if;
    end loop;
    update public.season_clubs sc
       set bonus_chances = case when t.rank between 1 and 5 then v_bonus[t.rank] else 0 end
      from public.league_table(p_previous_season) t
     where sc.season_id = p_season and sc.club_id = t.club_id;
    update public.seasons set bonus_scheme = v_bonus where id = p_season;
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
    jsonb_build_object('season_id', p_season, 'status', 'laufend', 'vereine', v_n,
                       'vorsaison', p_previous_season, 'bonus', v_bonus));
end $$;

-- ---------- Rechte ----------
revoke execute on function public._check_club(text, text, text[], uuid) from public, anon, authenticated;
revoke execute on function public.create_my_club(text, text, text[]) from public, anon;
revoke execute on function public.set_club_logo(uuid, text) from public, anon;
revoke execute on function public.admin_create_club(text, text, text[]) from public, anon;
revoke execute on function public.admin_update_club(uuid, text, text, text[]) from public, anon;
revoke execute on function public.admin_start_season(uuid, uuid, int[]) from public, anon;
grant execute on function
  public.create_my_club(text, text, text[]),
  public.set_club_logo(uuid, text),
  public.admin_create_club(text, text, text[]),
  public.admin_update_club(uuid, text, text, text[]),
  public.admin_start_season(uuid, uuid, int[])
to authenticated;
