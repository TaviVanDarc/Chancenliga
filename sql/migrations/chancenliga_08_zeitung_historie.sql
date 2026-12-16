-- Chancenliga 0.7: Zeitung, Spielberichte, ewige Tabelle, Meisterliste, öffentliche Managernamen
-- Kann mehrfach ausgeführt werden.

-- ---------- Meldungen des Administrators ----------
create table if not exists public.news (
  id         bigint generated always as identity primary key,
  title      text not null check (char_length(btrim(title)) between 1 and 120),
  body       text not null check (char_length(body) <= 4000),
  created_at timestamptz not null default now(),
  updated_at timestamptz,
  created_by uuid references public.profiles(user_id)
);
alter table public.news enable row level security;
drop policy if exists read_news on public.news;
create policy read_news on public.news for select to authenticated using (true);

create or replace function public.admin_save_news(p_id bigint, p_title text, p_body text)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  perform public._require_admin();
  if coalesce(btrim(p_title), '') = '' then raise exception 'Bitte eine Überschrift eingeben'; end if;
  if char_length(btrim(p_title)) > 120 then raise exception 'Die Überschrift ist zu lang (höchstens 120 Zeichen)'; end if;
  if char_length(coalesce(p_body, '')) > 4000 then raise exception 'Der Text ist zu lang (höchstens 4000 Zeichen)'; end if;
  if p_id is null then
    insert into public.news (title, body, created_by) values (btrim(p_title), coalesce(p_body, ''), auth.uid())
    returning id into v_id;
    perform public._log('meldung_veroeffentlicht', btrim(p_title), null, jsonb_build_object('id', v_id));
  else
    update public.news set title = btrim(p_title), body = coalesce(p_body, ''), updated_at = now()
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'Meldung nicht gefunden'; end if;
    perform public._log('meldung_bearbeitet', btrim(p_title), null, jsonb_build_object('id', v_id));
  end if;
  return v_id;
end $$;

create or replace function public.admin_delete_news(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
declare v_title text;
begin
  perform public._require_admin();
  delete from public.news where id = p_id returning title into v_title;
  if v_title is null then raise exception 'Meldung nicht gefunden'; end if;
  perform public._log('meldung_geloescht', v_title, jsonb_build_object('id', p_id), null);
end $$;

-- ---------- Managernamen öffentlich (nur der Anzeigename) ----------
create or replace view public.v_club_managers as
select c.id as club_id, p.display_name
  from public.clubs c join public.profiles p on p.user_id = c.manager_id;

-- ---------- Tabelle ohne einen bestimmten Spieltag (für „vorher“) ----------
create or replace function public._league_table_excl(p_season uuid, p_exclude uuid)
returns table (rank int, club_id uuid, played int, won int, points int)
language sql stable security definer set search_path = public as $$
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

-- ---------- Spielberichte ----------
create table if not exists public.match_reports (
  match_id    uuid primary key references public.matches(id),
  matchday_id uuid not null references public.matchdays(id),
  season_id   uuid not null references public.seasons(id),
  category    text not null,
  weight      int not null,
  headline    text not null,
  body        text not null,
  created_at  timestamptz not null default now()
);
create index if not exists match_reports_md on public.match_reports (matchday_id);
alter table public.match_reports enable row level security;
drop policy if exists read_reports on public.match_reports;
create policy read_reports on public.match_reports for select to authenticated using (true);

-- Textbausteine: je Fall mehrere Überschriften (h) und Texte (b).
-- Platzhalter: {W} Sieger, {L} Verlierer, {H} Heim, {A} Gast, {E} Ergebnis aus Siegersicht,
-- {EL} aus Verlierersicht, {ER} Heim:Gast, {R} neuer Platz des Siegers, {S} Siegesserie,
-- {M} Verein ohne Abgabe, {O} sein Gegner, {F} Tabellenführer, {G} dessen Gegner
create or replace function public._report_texts()
returns jsonb language sql immutable as $$ select $j$
{
 "neuer_fuehrer": {"w":100,
  "h":["{W} übernimmt die Tabellenspitze","{W} ist neuer Spitzenreiter","Machtwechsel: {W} jetzt ganz oben","{W} erobert Platz 1","Neue Nummer eins: {W}"],
  "b":["Mit dem {E} gegen {L} klettert {W} an die Spitze der Tabelle.","Das {E} gegen {L} reicht, um die Tabellenführung zu übernehmen.","Nach dem {E} gegen {L} grüßt {W} von ganz oben.","{W} besiegt {L} mit {E} und übernimmt Platz 1."]},
 "fuehrer_patzt": {"w":95,
  "h":["Spitzenreiter {L} stolpert","Rückschlag für Tabellenführer {L}","{W} stürzt den Spitzenreiter","{L} strauchelt gegen {W}"],
  "b":["{W} gewinnt {E} und bringt den Tabellenführer {L} ins Wanken.","Der Spitzenreiter muss sich {W} mit {EL} geschlagen geben.","{L} kassiert gegen {W} ein {EL} und verliert an Boden."]},
 "doppelt_verschlafen": {"w":90,
  "h":["Leere Kabinen bei {H} gegen {A}","Niemand da: {H} gegen {A} endet 0:0","Doppelter Aussetzer bei {H} und {A}"],
  "b":["Weder {H} noch {A} hat Chancen eingetragen. Es bleibt beim 0:0, beide verlieren zusätzlich 2 Chancen.","Beide Vereine verpassen die Abgabe. Ein Punkt für jeden, aber auch je 2 Chancen Abzug."]},
 "ueberraschung": {"w":88,
  "h":["Überraschung: {W} schlägt {L}","Außenseiter {W} trumpft gegen {L} auf","{W} ärgert den Favoriten {L}","Coup gegen {L}: {W} siegt {E}"],
  "b":["Damit hatte kaum jemand gerechnet: {W} gewinnt {E} gegen den Tabellenhöheren {L}.","Trotz schlechterer Tabellenposition setzt sich {W} mit {E} gegen {L} durch.","{W} beweist mit dem {E} gegen {L}, dass die Tabelle nicht alles sagt."]},
 "schuetzenfest": {"w":85,
  "h":["Schützenfest: {W} überrollt {L}","{W} zerlegt {L} mit {E}","Torfestival für {W}","Debakel für {L}"],
  "b":["Mit {E} fegt {W} über {L} hinweg.","{L} hat beim {EL} gegen {W} nichts zu bestellen.","Ein Ergebnis zum Einrahmen: {W} gewinnt {E} gegen {L}."]},
 "verschlafen": {"w":80,
  "h":["{M} verschläft die Abgabe","Leere Kabine bei {M}","{M} vergisst das Eintragen","Ohne Abgabe chancenlos: {M}"],
  "b":["{M} hat keine Chancen eingetragen und bleibt torlos. Endstand {H} gegen {A} {ER}, dazu verliert {M} 2 Chancen.","Ohne Abgabe gibt es keine Tore: {H} gegen {A} endet {ER}.","{M} taucht nicht auf. {H} gegen {A} endet {ER}, und das Budget schrumpft um 2 Chancen."]},
 "kantersieg": {"w":75,
  "h":["Kantersieg für {W}","{W} deklassiert {L}","Klare Sache: {W} schlägt {L} {E}","{W} lässt {L} keine Chance"],
  "b":["{W} gewinnt deutlich mit {E} gegen {L}.","Gegen {W} kommt {L} mit {EL} unter die Räder.","Ein klares {E}: {W} dominiert {L}."]},
 "erster_sieg": {"w":72,
  "h":["Endlich: erster Saisonsieg für {W}","{W} feiert den ersten Dreier","Der Bann ist gebrochen: {W} gewinnt"],
  "b":["Mit dem {E} gegen {L} holt {W} den ersten Sieg der Saison.","Lange musste {W} warten, jetzt klappt es: {E} gegen {L}.","Das {E} gegen {L} ist der erste Saisonsieg für {W}."]},
 "serie": {"w":70,
  "h":["{W} ist nicht zu stoppen","{S}. Sieg in Folge für {W}","{W} bleibt in der Spur","Siegesserie: {W} legt nach"],
  "b":["Das {E} gegen {L} ist bereits der {S}. Sieg in Serie.","{W} gewinnt {E} gegen {L} und baut die Serie auf {S} Siege aus.","Auch {L} kann {W} nicht bremsen: {E}, der {S}. Sieg nacheinander."]},
 "fuehrer_remis": {"w":68,
  "h":["Spitzenreiter {F} lässt Punkte liegen","Nur ein Remis für {F}","{G} trotzt dem Tabellenführer"],
  "b":["{H} und {A} trennen sich {ER}. Für den Tabellenführer ist das zu wenig.","{G} holt beim {ER} einen Punkt gegen den Spitzenreiter {F}."]},
 "spitzenspiel": {"w":65,
  "h":["{W} gewinnt das Spitzenspiel","Topspiel an {W}","{W} entscheidet das Gipfeltreffen"],
  "b":["Im Duell der Spitzenteams setzt sich {W} mit {E} gegen {L} durch.","Das Gipfeltreffen geht mit {E} an {W}."]},
 "torreiches_remis": {"w":60,
  "h":["Spektakel ohne Sieger","Wilde Partie zwischen {H} und {A}","Torreiches Remis bei {H} gegen {A}"],
  "b":["Viele Tore, kein Sieger: {H} und {A} trennen sich {ER}.","Am Ende steht ein spektakuläres {ER}. Jeder nimmt einen Punkt mit."]},
 "nullnummer": {"w":50,
  "h":["Nullnummer zwischen {H} und {A}","Torlos: {H} und {A} trennen sich 0:0","Kein Tor, ein Punkt für jeden"],
  "b":["Weder {H} noch {A} treffen. Am Ende steht ein 0:0.","{H} und {A} bleiben beide ohne Tor und teilen sich die Punkte."]},
 "auswaertssieg": {"w":45,
  "h":["Auswärtssieg für {W}","{W} entführt drei Punkte","{W} gewinnt bei {L}"],
  "b":["{W} gewinnt {E} bei {L} und nimmt die Punkte mit nach Hause.","Auswärts stark: {W} siegt {E} bei {L}."]},
 "knapp": {"w":42,
  "h":["Knapper Sieg für {W}","{W} zittert sich zum Sieg","Hauchdünn: {W} schlägt {L}"],
  "b":["Ein Tor macht den Unterschied: {W} gewinnt {E} gegen {L}.","Mit {E} behält {W} gegen {L} knapp die Oberhand."]},
 "remis": {"w":40,
  "h":["Punkteteilung zwischen {H} und {A}","Remis zwischen {H} und {A}","{H} und {A} trennen sich unentschieden"],
  "b":["Das Spiel endet {ER}, beide Vereine holen einen Punkt.","Keiner kann sich durchsetzen: {ER}."]},
 "sieg": {"w":30,
  "h":["{W} schlägt {L}","Drei Punkte für {W}","{W} setzt sich gegen {L} durch"],
  "b":["{W} gewinnt {E} gegen {L}.","Mit {E} gegen {L} sichert sich {W} drei Punkte."]}
}
$j$::jsonb $$;

create or replace function public._fill(p_tpl text, p_vars jsonb)
returns text language plpgsql immutable as $$
declare k text; v text; r text := p_tpl;
begin
  for k, v in select key, value from jsonb_each_text(p_vars) loop
    r := replace(r, '{' || k || '}', coalesce(v, ''));
  end loop;
  return r;
end $$;

create or replace function public._win_streak(p_season uuid, p_club uuid)
returns int language plpgsql stable security definer set search_path = public as $$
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

create or replace function public._generate_reports(p_matchday uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_season uuid; v_txt jsonb := public._report_texts();
  m record; hn text; an text; bh record; ba record; ah record; aa record;
  v_cats text[]; v_cat text; v_w int; v_best int;
  v_win uuid; v_los uuid; v_d int; v_vars jsonb; v_h text; v_b text; v_seed int;
  v_lead_before uuid[]; v_lead_after uuid[]; v_rank int; v_streak int; v_aw record; v_any_before boolean;
begin
  select season_id into v_season from public.matchdays where id = p_matchday;
  select coalesce(array_agg(club_id), '{}') into v_lead_before
    from public._league_table_excl(v_season, p_matchday) where rank = 1 and played > 0;
  select coalesce(array_agg(club_id), '{}') into v_lead_after
    from public.league_table(v_season) where rank = 1;
  select bool_or(played > 0) into v_any_before from public._league_table_excl(v_season, p_matchday);

  for m in select * from public.matches where matchday_id = p_matchday and home_goals is not null loop
    select name into hn from public.clubs where id = m.home_club_id;
    select name into an from public.clubs where id = m.away_club_id;
    select * into bh from public._league_table_excl(v_season, p_matchday) t where t.club_id = m.home_club_id;
    select * into ba from public._league_table_excl(v_season, p_matchday) t where t.club_id = m.away_club_id;
    select * into ah from public.league_table(v_season) t where t.club_id = m.home_club_id;
    select * into aa from public.league_table(v_season) t where t.club_id = m.away_club_id;
    v_cats := '{}'; v_win := null; v_los := null;
    v_d := abs(m.home_goals - m.away_goals);
    v_vars := jsonb_build_object('H', hn, 'A', an, 'ER', format('%s:%s', m.home_goals, m.away_goals));

    if m.home_goals <> m.away_goals then
      if m.home_goals > m.away_goals then v_win := m.home_club_id; v_los := m.away_club_id;
      else v_win := m.away_club_id; v_los := m.home_club_id; end if;
      v_rank := (select rank from public.league_table(v_season) t where t.club_id = v_win);
      v_streak := public._win_streak(v_season, v_win);
      select * into v_aw from public.league_table(v_season) t where t.club_id = v_win;
      v_vars := v_vars || jsonb_build_object(
        'W', case when v_win = m.home_club_id then hn else an end,
        'L', case when v_los = m.home_club_id then hn else an end,
        'E', format('%s:%s', greatest(m.home_goals, m.away_goals), least(m.home_goals, m.away_goals)),
        'EL', format('%s:%s', least(m.home_goals, m.away_goals), greatest(m.home_goals, m.away_goals)),
        'R', v_rank, 'S', v_streak);
    end if;

    -- passende Fälle sammeln
    if m.home_missed and m.away_missed then
      v_cats := array_append(v_cats, 'doppelt_verschlafen');
    elsif m.home_missed or m.away_missed then
      v_cats := array_append(v_cats, 'verschlafen');
      v_vars := v_vars || jsonb_build_object(
        'M', case when m.home_missed then hn else an end,
        'O', case when m.home_missed then an else hn end);
    end if;
    if v_win is not null then
      if v_win = any(v_lead_after) and cardinality(v_lead_after) = 1 and not (v_win = any(v_lead_before)) and v_any_before then
        v_cats := array_append(v_cats, 'neuer_fuehrer');
      end if;
      if v_los = any(v_lead_before) then v_cats := array_append(v_cats, 'fuehrer_patzt'); end if;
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
      if v_win = m.away_club_id then v_cats := array_append(v_cats, 'auswaertssieg'); end if;
      if v_d = 1 then v_cats := array_append(v_cats, 'knapp'); end if;
      v_cats := array_append(v_cats, 'sieg');
    else
      if (m.home_club_id = any(v_lead_before)) <> (m.away_club_id = any(v_lead_before)) then
        v_cats := array_append(v_cats, 'fuehrer_remis');
        v_vars := v_vars || jsonb_build_object(
          'F', case when m.home_club_id = any(v_lead_before) then hn else an end,
          'G', case when m.home_club_id = any(v_lead_before) then an else hn end);
      end if;
      if m.home_goals = 0 and not (coalesce(m.home_missed, false) or coalesce(m.away_missed, false)) then
        v_cats := array_append(v_cats, 'nullnummer');
      elsif m.home_goals >= 5 then v_cats := array_append(v_cats, 'torreiches_remis'); end if;
      v_cats := array_append(v_cats, 'remis');
    end if;

    -- wichtigsten Fall wählen
    v_best := -1;
    foreach v_cat in array v_cats loop
      v_w := (v_txt -> v_cat ->> 'w')::int;
      if v_w > v_best then v_best := v_w; v_h := v_cat; end if;
    end loop;
    v_cat := v_h;
    v_seed := abs(hashtext(m.id::text));
    v_h := public._fill(v_txt -> v_cat -> 'h' ->> (v_seed % jsonb_array_length(v_txt -> v_cat -> 'h')), v_vars);
    v_b := public._fill(v_txt -> v_cat -> 'b' ->> ((v_seed / 7) % jsonb_array_length(v_txt -> v_cat -> 'b')), v_vars);
    if v_win is not null and v_cat not in ('neuer_fuehrer') then
      v_b := v_b || ' ' || public._fill(case when v_rank = 1 then '{W} steht jetzt auf Platz 1.' else '{W} steht jetzt auf Platz {R}.' end, v_vars);
    end if;

    insert into public.match_reports (match_id, matchday_id, season_id, category, weight, headline, body)
    values (m.id, p_matchday, v_season, v_cat, v_best, v_h, v_b)
    on conflict (match_id) do nothing;
  end loop;
end $$;

-- Berichte entstehen genau einmal, wenn ein Spieltag ausgewertet wird.
-- Spätere Korrekturen ändern sie nicht.
create or replace function public._trg_reports()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public._generate_reports(new.id);
  return null;
end $$;
drop trigger if exists matchday_reports on public.matchdays;
create trigger matchday_reports after update of evaluated_at on public.matchdays
  for each row when (old.evaluated_at is null and new.evaluated_at is not null)
  execute function public._trg_reports();

-- ---------- Meisterliste und ewige Tabelle (nur beendete Saisons) ----------
create or replace function public.champions()
returns table (season_id uuid, season_name text, started_at timestamptz, club_id uuid, points int, goal_diff int)
language sql stable security definer set search_path = public as $$
  select s.id, s.name, coalesce(s.start_at, s.created_at), t.club_id, t.points, t.goal_diff
    from public.seasons s
    cross join lateral public.league_table(s.id) t
   where s.status = 'beendet' and t.rank = 1 and t.played > 0
   order by coalesce(s.start_at, s.created_at) desc, t.club_id;
$$;

create or replace function public.eternal_table()
returns table (rank int, club_id uuid, seasons int, played int, won int, drawn int, lost int,
               goals_for int, goals_against int, goal_diff int, points int, titles int)
language sql stable security definer set search_path = public as $$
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

-- ---------- Rechte ----------
revoke execute on function public.admin_save_news(bigint, text, text) from public, anon;
revoke execute on function public.admin_delete_news(bigint) from public, anon;
revoke execute on function public._league_table_excl(uuid, uuid) from public, anon, authenticated;
revoke execute on function public._generate_reports(uuid) from public, anon, authenticated;
revoke execute on function public._win_streak(uuid, uuid) from public, anon, authenticated;
revoke execute on function public.champions() from public, anon;
revoke execute on function public.eternal_table() from public, anon;
grant execute on function public.admin_save_news(bigint, text, text), public.admin_delete_news(bigint),
  public.champions(), public.eternal_table() to authenticated;
revoke all on public.v_club_managers from public, anon;
grant select on public.v_club_managers to authenticated;
grant select on public.news, public.match_reports to authenticated;
