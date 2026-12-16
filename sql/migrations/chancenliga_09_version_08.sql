-- Chancenliga 0.8: Spitznamen, Derbys, Meldungslaufzeit, Verschiebungsmeldung,
-- Meisterbericht, neue Berichtsfälle, Teilnehmerzahl in der Meisterliste.
-- Voraussetzung: 01 bis 08. Kann mehrfach ausgeführt werden.

-- =====================================================================
-- 1. Spitzname mit Artikel
-- =====================================================================
alter table public.clubs add column if not exists nick text;
alter table public.clubs add column if not exists nick_genus text;
alter table public.clubs drop constraint if exists clubs_nick_check;
alter table public.clubs add constraint clubs_nick_check check (
  (nick is null and nick_genus is null)
  or (char_length(btrim(nick)) between 2 and 30 and nick_genus in ('m', 'f', 'n', 'pl')));

-- Manager: nur einmal (solange noch kein Spitzname gesetzt ist). Administrator: jederzeit, auch löschen.
create or replace function public.set_club_nick(p_club uuid, p_nick text, p_genus text)
returns void language plpgsql security definer set search_path = public as $$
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

-- Bezeichnung eines Vereins im gewünschten Fall (n, a, d, g). Ohne Spitzname: voller Name.
create or replace function public._club_vars(p_role text, p_club uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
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
end $$;

-- Platzhalter füllen: {X}, {Xn}/{Xa}/{Xd}/{Xg}, {^Xn} großgeschrieben, {X:Einzahl|Mehrzahl}
create or replace function public._fill(p_tpl text, p_vars jsonb)
returns text language plpgsql immutable as $$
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

-- =====================================================================
-- 2. Derbys (je Verein höchstens 2, Rang 1 = Erzrivale, Rang 2 = Derby)
-- =====================================================================
create table if not exists public.club_derbies (
  club_id  uuid not null references public.clubs(id),
  rival_id uuid not null references public.clubs(id),
  rank     int  not null check (rank in (1, 2)),
  primary key (club_id, rank),
  unique (club_id, rival_id),
  check (club_id <> rival_id)
);
alter table public.club_derbies enable row level security;
drop policy if exists read_derbies on public.club_derbies;
create policy read_derbies on public.club_derbies for select to authenticated using (true);
grant select on public.club_derbies to authenticated;

create or replace function public.admin_set_derbies(p_club uuid, p_erz uuid, p_derby uuid)
returns void language plpgsql security definer set search_path = public as $$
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

-- Stärkste Derby-Stufe eines Spiels aus beiden Sichten: 1 = Erzrivalen, 2 = Derby, null = kein Derby
create or replace function public._derby_level(p_a uuid, p_b uuid)
returns int language sql stable security definer set search_path = public as $$
  select min(rank) from public.club_derbies
   where (club_id = p_a and rival_id = p_b) or (club_id = p_b and rival_id = p_a);
$$;

-- Punkte pro Spiel von p_club gegen p_opp in den letzten bis zu 10 Duellen (ohne p_except), nur ab 4 Duellen
create or replace function public._h2h_ppg(p_club uuid, p_opp uuid, p_except uuid default null)
returns numeric language sql stable security definer set search_path = public as $$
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

-- =====================================================================
-- 3. Meldungen mit Laufzeit
-- =====================================================================
alter table public.news add column if not exists until_kind text;
alter table public.news add column if not exists until_season uuid references public.seasons(id);
alter table public.news add column if not exists until_number int;
update public.news set until_kind = 'dauerhaft' where until_kind is null;
alter table public.news alter column until_kind set default 'dauerhaft';
alter table public.news alter column until_kind set not null;
alter table public.news drop constraint if exists news_until_check;
alter table public.news add constraint news_until_check check (
  until_kind in ('auswertung', 'spieltag', 'saisonende', 'dauerhaft')
  and (until_kind <> 'spieltag' or (until_season is not null and until_number is not null))
  and (until_kind <> 'saisonende' or until_season is not null));

create or replace view public.v_news as
select n.id, n.title, n.body, n.created_at, n.updated_at, n.until_kind, n.until_season, n.until_number,
       case n.until_kind
         when 'dauerhaft' then true
         when 'auswertung' then not exists (select 1 from public.matchdays d where d.evaluated_at > n.created_at)
         when 'spieltag' then not exists (select 1 from public.matchdays d where d.season_id = n.until_season
                                             and d.number = n.until_number and d.evaluated_at is not null)
         when 'saisonende' then coalesce((select s.status from public.seasons s where s.id = n.until_season) <> 'beendet', true)
       end as active
  from public.news n;
revoke all on public.v_news from public, anon;
grant select on public.v_news to authenticated;

drop function if exists public.admin_save_news(bigint, text, text);
create or replace function public.admin_save_news(p_id bigint, p_title text, p_body text,
  p_until text default 'dauerhaft', p_season uuid default null, p_number int default null)
returns bigint language plpgsql security definer set search_path = public as $$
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

-- =====================================================================
-- 4. Spieltag verschieben, auf Wunsch mit Meldung in der Zeitung
-- =====================================================================
create or replace function public._berlin_text(p_ts timestamptz)
returns text language sql immutable as $$
  select (array['So', 'Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa'])[extract(dow from p_ts at time zone 'Europe/Berlin')::int + 1]
         || '., ' || to_char(p_ts at time zone 'Europe/Berlin', 'DD.MM.YYYY, HH24:MI') || ' Uhr';
$$;

drop function if exists public.admin_move_matchday(uuid, timestamptz, text);
create or replace function public.admin_move_matchday(p_matchday uuid, p_new_deadline timestamptz, p_reason text,
  p_publish boolean default true)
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
    jsonb_build_object('matchday_id', p_matchday, 'deadline', p_new_deadline, 'gemeldet', coalesce(p_publish, true)));
  if coalesce(p_publish, true) then
    insert into public.news (title, body, created_by, until_kind, until_season, until_number)
    values (format('Spieltag %s verschoben', v_d.number),
            format(E'Neuer Abgabeschluss: %s\nGrund: %s', public._berlin_text(p_new_deadline), btrim(p_reason)),
            auth.uid(), 'spieltag', v_d.season_id, v_d.number);
  end if;
end $$;

-- =====================================================================
-- 5. Textbausteine (Spielberichte)
-- =====================================================================
-- Platzhalter: {W} Sieger, {L} Verlierer, {H} Heim, {A} Gast, {M} ohne Abgabe, {O} dessen Gegner,
-- {F}/{G} Tabellenführer und Gegner beim Remis, {I} Verein mit Interimstrainer.
-- Zu jedem Verein: {Xn} {Xa} {Xd} {Xg} = Spitzname mit Artikel im Fall, {^Xn} großgeschrieben,
-- {X:steht|stehen} = Verbform für Einzahl oder Mehrzahl. Ohne Spitzname steht der volle Name.
-- {E} Ergebnis aus Siegersicht, {EL} aus Verlierersicht, {ER} Heim:Gast, {R} Platz, {S} Serie.
create or replace function public._report_texts()
returns jsonb language sql immutable as $$ select $j$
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
 "doppelt_verschlafen": {"w":90,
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
 "schuetzenfest": {"w":85,
  "h":["Schützenfest: {W} überrollt {L}","{W} zerlegt {L} mit {E}","Torfestival für {W}","Debakel für {L}"],
  "b":["Mit {E} fegt {W} über {L} hinweg.","{L} hat beim {EL} gegen {W} nichts zu bestellen.","Ein Ergebnis zum Einrahmen: {W} gewinnt {E} gegen {L}."]},
 "verschlafen": {"w":80,
  "h":["Trainer krank: {M} ohne Aufstellung","Krankheitsfall bei {Md}","{M}: Trainer fällt aus","Trainer krank, Kabine leer bei {Md}"],
  "b":["Der Trainer {Mg} liegt krank im Bett, eine Aufstellung gibt es nicht. {H} gegen {A} endet {ER}.","Ohne Trainer keine Tore: {H} gegen {A} endet {ER}.","{^Mn} {M:muss|müssen} ohne Trainer antreten und {M:bleibt|bleiben} torlos. {H} gegen {A} endet {ER}."]},
 "interimstrainer": {"w":78,
  "h":["Interimstrainer übernimmt bei {Id}","Notlösung an der Seitenlinie bei {Id}","{^In} {I:spielt|spielen} mit Interimstrainer"],
  "b":["Weil der Cheftrainer fehlt, stellt bei {Id} der Interimstrainer auf. {H} gegen {A} endet {ER}.","Der Interimstrainer {Ig} schickt eine vorsichtige Mannschaft aufs Feld. {H} gegen {A} endet {ER}."]},
 "kantersieg": {"w":75,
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
$j$::jsonb $$;

-- =====================================================================
-- 6. Spielberichte erzeugen (neu: Derbys, Fluch, Interimstrainer, Spitznamen)
-- =====================================================================
create or replace function public._generate_reports(p_matchday uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_season uuid; v_txt jsonb := public._report_texts();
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

    v_best := -1;
    foreach v_cat in array v_cats loop
      v_w := (v_txt -> v_cat ->> 'w')::int;
      if v_w > v_best then v_best := v_w; v_h := v_cat; end if;
    end loop;
    v_cat := v_h;
    v_seed := abs(hashtext(m.id::text));
    v_h := public._fill(v_txt -> v_cat -> 'h' ->> (v_seed % jsonb_array_length(v_txt -> v_cat -> 'h')), v_vars);
    v_b := public._fill(v_txt -> v_cat -> 'b' ->> ((v_seed / 7) % jsonb_array_length(v_txt -> v_cat -> 'b')), v_vars);
    if v_win is not null and v_cat <> 'neuer_fuehrer' then
      v_b := v_b || ' ' || public._fill('{^Wn} {W:steht|stehen} jetzt auf Platz {R}.', v_vars);
    end if;

    insert into public.match_reports (match_id, matchday_id, season_id, category, weight, headline, body)
    values (m.id, p_matchday, v_season, v_cat, v_best, v_h, v_b)
    on conflict (match_id) do nothing;
  end loop;
end $$;

-- =====================================================================
-- 7. Meisterliste mit Teilnehmerzahl
-- =====================================================================
drop function if exists public.champions();
create or replace function public.champions()
returns table (season_id uuid, season_name text, started_at timestamptz, club_id uuid, points int, goal_diff int, participants int)
language sql stable security definer set search_path = public as $$
  select s.id, s.name, coalesce(s.start_at, s.created_at), t.club_id, t.points, t.goal_diff,
         (select count(*)::int from public.season_clubs sc where sc.season_id = s.id)
    from public.seasons s
    cross join lateral public.league_table(s.id) t
   where s.status = 'beendet' and t.rank = 1 and t.played > 0
   order by coalesce(s.start_at, s.created_at) desc, t.club_id;
$$;

-- =====================================================================
-- 8. Meisterbericht beim Saisonende
-- =====================================================================
create table if not exists public.season_reports (
  season_id  uuid primary key references public.seasons(id),
  headline   text not null,
  body       text not null,
  created_at timestamptz not null default now()
);
alter table public.season_reports enable row level security;
drop policy if exists read_season_reports on public.season_reports;
create policy read_season_reports on public.season_reports for select to authenticated using (true);
grant select on public.season_reports to authenticated;

create or replace function public._ordinal(n int)
returns text language sql immutable as $$
  select case when n between 1 and 10
    then (array['ersten', 'zweiten', 'dritten', 'vierten', 'fünften', 'sechsten', 'siebten', 'achten', 'neunten', 'zehnten'])[n]
    else n || '.' end;
$$;

create or replace function public._generate_season_report(p_season uuid)
returns void language plpgsql security definer set search_path = public as $$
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
end $$;

create or replace function public._trg_season_report()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public._generate_season_report(new.id);
  return null;
end $$;
drop trigger if exists season_report on public.seasons;
create trigger season_report after update of status on public.seasons
  for each row when (old.status is distinct from 'beendet' and new.status = 'beendet')
  execute function public._trg_season_report();

-- =====================================================================
-- Rechte
-- =====================================================================
revoke execute on function public.set_club_nick(uuid, text, text) from public, anon;
revoke execute on function public.admin_set_derbies(uuid, uuid, uuid) from public, anon;
revoke execute on function public.admin_save_news(bigint, text, text, text, uuid, int) from public, anon;
revoke execute on function public.admin_move_matchday(uuid, timestamptz, text, boolean) from public, anon;
revoke execute on function public.champions() from public, anon;
revoke execute on function public._club_vars(text, uuid) from public, anon, authenticated;
revoke execute on function public._derby_level(uuid, uuid) from public, anon, authenticated;
revoke execute on function public._h2h_ppg(uuid, uuid, uuid) from public, anon, authenticated;
revoke execute on function public._generate_season_report(uuid) from public, anon, authenticated;
grant execute on function public.set_club_nick(uuid, text, text), public.admin_set_derbies(uuid, uuid, uuid),
  public.admin_save_news(bigint, text, text, text, uuid, int), public.admin_move_matchday(uuid, timestamptz, text, boolean),
  public.champions() to authenticated;
