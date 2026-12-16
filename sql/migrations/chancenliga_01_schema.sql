-- =====================================================================
-- Chancenliga – Schritt 1: Schema, Zugriffsschutz (RLS), Sicherungen
-- Grundlage: Regelwerk Version 1.1 (01.12.2026)
-- Ausführen: Supabase > SQL Editor > komplett einfügen > Run
-- Alle Zeiten sind timestamptz (UTC gespeichert). Die Anzeige in
-- Europe/Berlin macht das Frontend bzw. die Funktionen in Schritt 2.
--
-- Abweichung zur Buchungsliste im Regelwerk (Abschnitt 3):
-- Reservierungen werden NICHT als Buchung gespeichert, sondern live aus
-- den Abgaben noch nicht ausgewerteter Spieltage berechnet. Das ist
-- gleichwertig, aber weniger fehleranfällig. Gebucht werden: Startbudget,
-- Bonus, Verbrauch, Strafe, Korrektur.
-- =====================================================================

-- ---------- 1. Tabellen ----------------------------------------------

create table public.profiles (
  user_id      uuid primary key references auth.users(id),
  display_name text not null,
  is_admin     boolean not null default false,
  created_at   timestamptz not null default now()
);

create table public.clubs (
  id         uuid primary key default gen_random_uuid(),
  short_name text not null unique check (short_name ~ '^[A-Z0-9]{2,5}$'),
  name       text not null,
  manager_id uuid unique references public.profiles(user_id),
  created_at timestamptz not null default now()
);

create table public.seasons (
  id         uuid primary key default gen_random_uuid(),
  name       text not null unique,
  status     text not null default 'planung'
             check (status in ('planung','laufend','beendet')),
  start_at   timestamptz,
  created_at timestamptz not null default now()
);

create table public.season_clubs (
  season_id        uuid not null references public.seasons(id),
  club_id          uuid not null references public.clubs(id),
  bonus_chances    int  not null default 0 check (bonus_chances >= 0),
  miss_streak      int  not null default 0 check (miss_streak >= 0),
  is_inactive      boolean not null default false,
  reentry_requested boolean not null default false,
  primary key (season_id, club_id)
);

create table public.matchdays (
  id           uuid primary key default gen_random_uuid(),
  season_id    uuid not null references public.seasons(id),
  number       int  not null check (number > 0),
  round        text not null check (round in ('hin','rueck')),
  deadline     timestamptz not null,
  evaluated_at timestamptz,
  unique (season_id, number)
);

create table public.matches (
  id            uuid primary key default gen_random_uuid(),
  matchday_id   uuid not null references public.matchdays(id),
  home_club_id  uuid not null references public.clubs(id),
  away_club_id  uuid not null references public.clubs(id),
  home_goals    int check (home_goals >= 0),
  away_goals    int check (away_goals >= 0),
  home_missed   boolean,
  away_missed   boolean,
  check (home_club_id <> away_club_id),
  check ((home_goals is null) = (away_goals is null)),
  unique (matchday_id, home_club_id),
  unique (matchday_id, away_club_id)
);

-- Geheime Abgaben (nur Manager des Vereins und Administrator lesbar)
create table public.submissions (
  id         uuid primary key default gen_random_uuid(),
  match_id   uuid not null references public.matches(id),
  club_id    uuid not null references public.clubs(id),
  chances    int  not null check (chances >= 0),
  source     text not null default 'manager'
             check (source in ('manager','auto','admin')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (match_id, club_id)
);

-- Buchungsliste (nur anhängen, nie ändern oder löschen)
create table public.budget_ledger (
  id         bigint generated always as identity primary key,
  season_id  uuid not null references public.seasons(id),
  club_id    uuid not null references public.clubs(id),
  match_id   uuid references public.matches(id),
  kind       text not null check (kind in ('start','bonus','verbrauch','strafe','korrektur')),
  amount     int  not null,   -- Vorzeichen: plus erhöht, minus verringert das Budget
  reason     text not null,
  created_at timestamptz not null default now(),
  created_by uuid references public.profiles(user_id),
  check (
    (kind in ('start','bonus') and amount > 0) or
    (kind in ('verbrauch','strafe') and amount <= 0) or
    (kind = 'korrektur' and amount <> 0)
  )
);

-- Änderungsprotokoll (nur anhängen)
create table public.change_log (
  id         bigint generated always as identity primary key,
  at         timestamptz not null default now(),
  user_id    uuid references public.profiles(user_id),
  action     text not null,
  reason     text not null,
  old_values jsonb,
  new_values jsonb
);

create index on public.matches (matchday_id);
create index on public.submissions (club_id);
create index on public.budget_ledger (season_id, club_id);

-- ---------- 2. Hilfsfunktionen ---------------------------------------

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select is_admin from public.profiles where user_id = auth.uid()), false);
$$;

create or replace function public.my_club_ids()
returns setof uuid language sql stable security definer set search_path = public as $$
  select id from public.clubs where manager_id = auth.uid();
$$;

-- Interne Budget-Berechnung: Summe der Buchungen minus Reservierungen
-- (Abgaben noch nicht ausgewerteter Spieltage). Nie direkt für Nutzer.
create or replace function public._budget_available(p_season uuid, p_club uuid)
returns int language sql stable security definer set search_path = public as $$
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
revoke all on function public._budget_available(uuid, uuid) from public, anon, authenticated;

-- Öffentliche Abfrage: nur das eigene Budget (oder Administrator)
create or replace function public.my_budget(p_season uuid, p_club uuid default null)
returns int language plpgsql stable security definer set search_path = public as $$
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
revoke all on function public.my_budget(uuid, uuid) from public, anon;
grant execute on function public.my_budget(uuid, uuid) to authenticated;

-- Neuer Benutzer bekommt automatisch ein Profil
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (user_id, display_name)
  values (new.id, coalesce(new.raw_user_meta_data->>'display_name', split_part(new.email, '@', 1)));
  return new;
end $$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------- 3. Sicherungen (Trigger) ---------------------------------
-- Funktionen aus Schritt 2 setzen für interne Buchungen:
--   set local app.system = 'on';
-- Nur dann dürfen Fristen und Sperren umgangen werden.

-- 3a) Historische Daten nie löschen
create or replace function public.forbid_delete()
returns trigger language plpgsql as $$
begin
  raise exception 'Historische Daten dürfen nicht gelöscht werden (%)', tg_table_name;
end $$;

create trigger no_delete before delete on public.clubs        for each row execute function public.forbid_delete();
create trigger no_delete before delete on public.seasons      for each row execute function public.forbid_delete();
create trigger no_delete before delete on public.matchdays    for each row execute function public.forbid_delete();
create trigger no_delete before delete on public.matches      for each row execute function public.forbid_delete();
create trigger no_delete before delete on public.budget_ledger for each row execute function public.forbid_delete();
create trigger no_delete before delete on public.change_log   for each row execute function public.forbid_delete();

-- 3b) Buchungsliste und Protokoll sind nur anhängbar
create or replace function public.forbid_update()
returns trigger language plpgsql as $$
begin
  raise exception 'Buchungen und Protokolleinträge sind unveränderlich (%)', tg_table_name;
end $$;

create trigger no_update before update on public.budget_ledger for each row execute function public.forbid_update();
create trigger no_update before update on public.change_log    for each row execute function public.forbid_update();

-- 3c) Teilnehmerliste einfrieren, sobald die Saison läuft
create or replace function public.freeze_season_clubs()
returns trigger language plpgsql security definer set search_path = public as $$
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

create trigger freeze_participants before insert or update or delete on public.season_clubs
  for each row execute function public.freeze_season_clubs();

-- 3d) Abgaben: Frist, Berechtigung und gültiger Verein
create or replace function public.guard_submissions()
returns trigger language plpgsql security definer set search_path = public as $$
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

create trigger guard before insert or update or delete on public.submissions
  for each row execute function public.guard_submissions();

-- 3e) Budget darf nie negativ werden (nach jeder Änderung einer Abgabe)
create or replace function public.check_budget_after()
returns trigger language plpgsql security definer set search_path = public as $$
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

create trigger budget_check after insert or update on public.submissions
  for each row execute function public.check_budget_after();

-- ---------- 4. Zugriffsschutz (RLS) ----------------------------------

alter table public.profiles      enable row level security;
alter table public.clubs         enable row level security;
alter table public.seasons       enable row level security;
alter table public.season_clubs  enable row level security;
alter table public.matchdays     enable row level security;
alter table public.matches       enable row level security;
alter table public.submissions   enable row level security;
alter table public.budget_ledger enable row level security;
alter table public.change_log    enable row level security;

-- Nutzer dürfen NUR lesen. Schreiben läuft später ausschließlich über
-- Funktionen (Schritt 2), nie direkt aus dem Browser.
create policy read_profiles on public.profiles for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

create policy read_clubs on public.clubs for select to authenticated using (true);
create policy read_seasons on public.seasons for select to authenticated using (true);
create policy read_matchdays on public.matchdays for select to authenticated using (true);
create policy read_matches on public.matches for select to authenticated using (true);

-- Geheim: Budget-Bestandteile, Abgaben, Buchungen, Protokoll
create policy read_season_clubs on public.season_clubs for select to authenticated
  using (public.is_admin() or club_id in (select public.my_club_ids()));

create policy read_submissions on public.submissions for select to authenticated
  using (public.is_admin() or club_id in (select public.my_club_ids()));

create policy read_ledger on public.budget_ledger for select to authenticated
  using (public.is_admin() or club_id in (select public.my_club_ids()));

create policy read_log on public.change_log for select to authenticated
  using (public.is_admin());

-- Öffentlich sichtbar: nur „Abgabe erfolgt / noch offen" und Inaktiv-Status
create view public.v_submission_status as
select m.id as match_id,
       c.club_id,
       exists (select 1 from public.submissions s
               where s.match_id = m.id and s.club_id = c.club_id) as submitted
from public.matches m
cross join lateral (values (m.home_club_id), (m.away_club_id)) as c(club_id);

create view public.v_club_status as
select season_id, club_id, is_inactive from public.season_clubs;

-- Rechte: alles sperren, dann gezielt Lesen erlauben
revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
grant select on public.profiles, public.clubs, public.seasons, public.season_clubs,
                public.matchdays, public.matches, public.submissions,
                public.budget_ledger, public.change_log to authenticated;
grant select on public.v_submission_status, public.v_club_status to authenticated;

-- ---------- 5. Startdaten Testversion --------------------------------

insert into public.clubs (short_name, name) values
  ('BMG', 'Borussia Mönchengladbach'),
  ('S04', 'FC Schalke 04'),
  ('BVB', 'Borussia Dortmund'),
  ('KOE', '1. FC Köln');

-- Nach der ersten Registrierung dich selbst zum Administrator machen
-- (E-Mail anpassen, einzeln ausführen):
-- update public.profiles set is_admin = true
--  where user_id = (select id from auth.users where email = 'deine@mail.de');
