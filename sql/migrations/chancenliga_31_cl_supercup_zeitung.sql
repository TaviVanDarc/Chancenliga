-- =====================================================================
-- Chancenliga 2.0, Teil 5: Zeitung und Push für Champions League und Supercup
--  * Berichte nach jedem CL-Spiel (Hinspiel, Rückspiel mit Gesamtergebnis, Finale) und nach jedem Supercup.
--  * Supercup-Berichte erzählen nur die Tore nach (welche Angriffe trafen, Joker als Elfmeter).
--  * Push: Ergebnis an beide Manager; Erinnerung um 14 Uhr am Abgabetag; Erinnerung an die CL-Wahl.
-- Beispielartikel bekommt Andi vor dem Live-Gang zum Absegnen. Mehrfach ausführbar.
-- =====================================================================

create table if not exists public.cl_reports (
  match_id    uuid primary key references public.cl_matches(id),
  category    text not null,
  weight      int not null,
  headline    text not null,
  body        text not null,
  created_at  timestamptz not null default now()
);
create table if not exists public.supercup_reports (
  supercup_id uuid primary key references public.supercups(id),
  category    text not null,
  weight      int not null,
  headline    text not null,
  body        text not null,
  created_at  timestamptz not null default now()
);
alter table public.cl_reports enable row level security;
alter table public.supercup_reports enable row level security;
revoke all on public.cl_reports, public.supercup_reports from anon, authenticated;
grant select on public.cl_reports, public.supercup_reports to authenticated;
drop policy if exists read_cl_reports on public.cl_reports;
create policy read_cl_reports on public.cl_reports for select to authenticated using (true);
drop policy if exists read_supercup_reports on public.supercup_reports;
create policy read_supercup_reports on public.supercup_reports for select to authenticated using (true);

-- ---------- Texte Champions League ----------
-- Variablen: W/L Sieger/Verlierer (Spiel bzw. Paarung), H/A Heim/Gast, E Ergebnis aus Sicht von W, ER Ergebnis Heim:Gast,
-- S Gesamtergebnis aus Sicht von W, P Elfmeter aus Sicht von W, R Runde, Z/GW/GL Schätzfrage, X entscheidendes Kriterium
create or replace function public._cl_texts()
returns jsonb language sql immutable as $$
select '{
  "hinspiel_sieg": {"w": 70,
    "h": ["{R}: {W} legt vor", "{W} gewinnt das Hinspiel gegen {L}", "Vorteil {W}"],
    "b": ["Im Hinspiel der Champions League gewinnt {W} mit {E} gegen {L}. Entschieden ist aber noch nichts, das Rückspiel folgt.",
          "{W} verschafft sich mit einem {E} gegen {L} eine gute Ausgangslage für das Rückspiel.",
          "{L} muss im Rückspiel aufholen: Das Hinspiel geht mit {E} an {W}."]},
  "hinspiel_klar": {"w": 74,
    "h": ["{R}: {W} macht es deutlich", "Machtdemonstration von {W}", "{W} überrollt {L}"],
    "b": ["Ein Hinspiel wie ein Ausrufezeichen: {W} schlägt {L} mit {E}. Für das Rückspiel braucht {L} jetzt ein kleines Wunder.",
          "{W} lässt {L} im Hinspiel keine Chance und gewinnt {E}. Das Rückspiel dürfte eine Formsache werden, oder?"]},
  "hinspiel_remis": {"w": 68,
    "h": ["{R}: Alles offen zwischen {H} und {A}", "Unentschieden im Hinspiel", "Remis zwischen {H} und {A}"],
    "b": ["{H} und {A} trennen sich im Hinspiel {ER}. Die Entscheidung fällt im Rückspiel.",
          "Keiner kann sich absetzen: Das Hinspiel zwischen {H} und {A} endet {ER}."]},
  "weiter": {"w": 78,
    "h": ["{W} steht in der nächsten Runde", "{W} setzt sich gegen {L} durch", "{R}: {W} weiter"],
    "b": ["Das Rückspiel zwischen {H} und {A} endet {ER}, in der Summe steht es {S} für {W}. Für {L} ist die Champions League vorbei.",
          "Mit {S} aus Hin- und Rückspiel zieht {W} in die nächste Runde ein. {L} muss sich verabschieden."]},
  "weiter_knapp": {"w": 80,
    "h": ["Zittern bis zum Schluss: {W} weiter", "Ein Tor entscheidet: {W} schlägt {L}", "{W} rettet sich in die nächste Runde"],
    "b": ["Nach Hin- und Rückspiel steht es {S}: Ein einziges Tor bringt {W} weiter. Bitter für {L}.",
          "Knapper geht es nicht. {W} setzt sich mit {S} in der Summe gegen {L} durch."]},
  "weiter_wende": {"w": 86,
    "h": ["Die große Wende: {W} dreht das Duell", "Aufholjagd geglückt: {W} weiter", "{W} schafft das Unmögliche"],
    "b": ["Nach dem Hinspiel sprach alles für {L}. Doch {W} dreht im Rückspiel auf und gewinnt in der Summe mit {S}.",
          "Was für eine Wende: {W} lag nach dem Hinspiel hinten und steht nach dem {ER} im Rückspiel doch in der nächsten Runde. Gesamtergebnis {S}."]},
  "elfmeter": {"w": 84,
    "h": ["Elfmeterkrimi in der Champions League: {W} weiter", "Nervenstärke vom Punkt: {W} schlägt {L}", "{W} gewinnt das Elfmeterschießen"],
    "b": ["Nach Hin- und Rückspiel steht es {S}, also muss das Elfmeterschießen entscheiden. Mit {P} behält {W} die Nerven.",
          "Gleichstand in der Summe, dann geht es vom Punkt weiter: {W} gewinnt das Elfmeterschießen gegen {L} mit {P}."]},
  "schaetzfrage": {"w": 88,
    "h": ["Die Schätzfrage entscheidet: {W} weiter", "Ein Krimi bis zur letzten Zahl: {W} schlägt {L}"],
    "b": ["Gleichstand nach Hin- und Rückspiel, kein Sieger im Elfmeterschießen. Gesucht war die {Z}, {W} lag mit {GW} näher dran als {L} mit {GL}."]},
  "restchancen": {"w": 88,
    "h": ["Die Restchancen entscheiden für {W}", "Am grünen Tisch: {W} weiter"],
    "b": ["Gleichstand in der Summe, vom Punkt und bei der Schätzfrage. Am Ende hat {W} mehr Chancen im CL-Topf übrig und ist weiter."]},
  "abgabezeit": {"w": 88,
    "h": ["Der frühe Vogel: {W} weiter", "Die Uhr entscheidet für {W}"],
    "b": ["Gleichstand in der Summe, kein Sieger vom Punkt, gleich nah an der Schätzzahl, gleich viele Chancen übrig. Dann zählt die Uhr: {W} hat früher abgegeben als {L}."]},
  "aktivitaet": {"w": 88,
    "h": ["Fleißkärtchen für {W}", "Die Zuverlässigkeit entscheidet: {W} weiter"],
    "b": ["Auf dem Platz, vom Punkt, bei der Schätzfrage, bei den übrigen Chancen und bei der Abgabezeit: alles gleich. {W} hat in dieser Saison weniger Abgaben verpasst als {L} und ist deshalb weiter."]},
  "los": {"w": 90,
    "h": ["Grippewelle: Losfee Hilde Hirsch entscheidet", "Hilde Hirsch zieht {W} aus dem Lostopf"],
    "b": ["Grippewelle: Keine der beiden Mannschaften bekam eine komplette Elf auf den Platz. Entschieden hat Losfee Hilde Hirsch. Sie zog {W}, für {L} ist die Champions League vorbei."]},
  "finale": {"w": 100,
    "h": ["{W} gewinnt die Champions League!", "Der Henkelpott geht an {W}", "Krönung in Europa: {W} holt die Champions League"],
    "b": ["Das Finale ist entschieden: {W} schlägt {L} mit {E} und gewinnt die Champions League.{LOHN}",
          "Der größte Abend der Saison gehört {W}: Mit {E} gegen {L} {W:holt|holen} {Wn} die Champions League. Die Fans feiern bis in den Morgen."]},
  "finale_elfmeter": {"w": 100,
    "h": ["Elfmeterdrama im Finale: {W} gewinnt die Champions League!", "Vom Punkt zum Henkelpott: {W} triumphiert"],
    "b": ["Was für ein Finale! Nach dem {ER} fiel die Entscheidung vom Punkt. {W} gewinnt das Elfmeterschießen mit {P} gegen {L} und holt die Champions League."]},
  "finale_glueck": {"w": 100,
    "h": ["Champions-League-Sieger am grünen Tisch: {W}", "Das kurioseste Finale: {W} holt die Champions League"],
    "b": ["Ein Finale, über das man noch lange sprechen wird: {ER} nach regulärer Spielzeit, kein Sieger im Elfmeterschießen. Erst {X} bringt die Entscheidung, und {W} darf den Henkelpott in die Höhe stemmen."]}
}'::jsonb;
$$;

-- ---------- Texte Supercup ----------
-- Zusätzliche Variablen: TW/TL = wie die Tore von W bzw. L fielen, SY = Ligasystem
create or replace function public._supercup_texts()
returns jsonb language sql immutable as $$
select '{
  "sieg": {"w": 95,
    "h": ["{W} holt den Supercup", "Supercup: {W} schlägt {L}", "Erster Titel der Saison für {W}"],
    "b": ["Der erste Titel der Saison geht an {W}: {E} gegen {L}. Die Tore fielen {TW}. {LT}",
          "{W} gewinnt den Supercup mit {E} gegen {L}. {W} traf {TW}. {LT}"]},
  "klar": {"w": 95,
    "h": ["Supercup-Gala: {W} fegt {L} weg", "{W} deklassiert {L} im Supercup"],
    "b": ["Eine einseitige Angelegenheit: {W} schlägt {L} mit {E}. Die Tore fielen {TW}. {LT}"]},
  "versaeumt": {"w": 92,
    "h": ["Supercup kampflos an {W}", "{L} erscheint nicht: Supercup für {W}"],
    "b": ["{L} hat keine Aufstellung abgegeben. Der Supercup geht mit 2:0 am grünen Tisch an {W}."]},
  "elfmeter": {"w": 96,
    "h": ["Elfmeterkrimi im Supercup: {W} gewinnt", "Supercup vom Punkt entschieden: {W} jubelt"],
    "b": ["Nach dem {ER} muss das Elfmeterschießen entscheiden. {W} gewinnt mit {P} und holt den ersten Titel der Saison."]},
  "glueck": {"w": 96,
    "h": ["Supercup am grünen Tisch: {W}", "Kurioser Supercup: {W} holt den Titel"],
    "b": ["Unentschieden auf dem Platz, kein Sieger vom Punkt. Erst {X} bringt die Entscheidung für {W}."]}
}'::jsonb;
$$;

-- Wie fielen die Tore einer Seite? z. B. „zweimal über den Flügel, einmal durch die Mitte und per Elfmeter“
create or replace function public._supercup_goal_text(p_log jsonb, p_side text)
returns text language plpgsql immutable as $$
declare f int; m int; l int; j int; parts text[] := '{}'; w text[] := array['', 'einmal', 'zweimal', 'dreimal', 'viermal', 'fünfmal', 'sechsmal', 'siebenmal'];
begin
  select count(*) filter (where e ->> 'angriff' = 'F' and (e ->> 'tor')::boolean),
         count(*) filter (where e ->> 'angriff' = 'M' and (e ->> 'tor')::boolean),
         count(*) filter (where e ->> 'angriff' = 'L' and (e ->> 'tor')::boolean),
         count(*) filter (where (e ->> 'joker')::boolean and (e ->> 'tor')::boolean)
    into f, m, l, j from jsonb_array_elements(coalesce(p_log, '[]')) e where e ->> 'seite' = p_side;
  if f > 0 then parts := parts || (w[f + 1] || ' über den Flügel'); end if;
  if m > 0 then parts := parts || (w[m + 1] || ' durch die Mitte'); end if;
  if l > 0 then parts := parts || (w[l + 1] || ' nach einem langen Ball'); end if;
  if j > 0 then parts := parts || 'per Elfmeter'::text; end if;
  if cardinality(parts) = 0 then return 'gar nicht'; end if;
  if cardinality(parts) = 1 then return parts[1]; end if;
  return array_to_string(parts[1:cardinality(parts) - 1], ', ') || ' und ' || parts[cardinality(parts)];
end $$;

create or replace function public._fmt_guess(p numeric)
returns text language sql immutable as $$ select coalesce(replace(to_char(p, 'FM90.00'), '.', ','), 'keine Zahl'); $$;

-- ---------- Bericht zu einem CL-Spiel ----------
create or replace function public._cl_report(p_match uuid)
returns void language plpgsql security definer set search_path = public as $$
declare m record; t record; v_txt jsonb := public._cl_texts(); v_cat text; v_vars jsonb; v_seed int; v_w uuid; v_l uuid;
        gw int; gl int; first record; v_gw numeric; v_gl numeric;
begin
  select cm.*, r.name as round_name, r.leg, r.stage into m
    from public.cl_matches cm join public.cl_rounds r on r.id = cm.round_id where cm.id = p_match;
  if m.home_goals is null then return; end if;
  select * into t from public.cl_ties where id = m.tie_id;
  if m.leg = 1 then
    if m.home_goals = m.away_goals then v_cat := 'hinspiel_remis'; v_w := m.home_club_id; v_l := m.away_club_id;
    else
      v_w := case when m.home_goals > m.away_goals then m.home_club_id else m.away_club_id end;
      v_l := case when v_w = m.home_club_id then m.away_club_id else m.home_club_id end;
      v_cat := case when abs(m.home_goals - m.away_goals) >= 3 then 'hinspiel_klar' else 'hinspiel_sieg' end;
    end if;
  else
    if t.winner_club_id is null then return; end if;
    v_w := t.winner_club_id; v_l := case when v_w = t.club_a then t.club_b else t.club_a end;
    select coalesce(sum(case when x.home_club_id = v_w then x.home_goals else x.away_goals end), 0),
           coalesce(sum(case when x.home_club_id = v_l then x.home_goals else x.away_goals end), 0)
      into gw, gl from public.cl_matches x where x.tie_id = m.tie_id;
    select x.* into first from public.cl_matches x where x.tie_id = m.tie_id and x.id <> m.id;
    v_cat := case
      when m.stage = 'finale' then case t.decided_by when 'regulaer' then 'finale' when 'elfmeter' then 'finale_elfmeter' else 'finale_glueck' end
      when t.decided_by <> 'regulaer' then t.decided_by
      when first.id is not null and (case when first.home_club_id = v_w then first.home_goals - first.away_goals else first.away_goals - first.home_goals end) < 0 then 'weiter_wende'
      when gw - gl = 1 then 'weiter_knapp'
      else 'weiter' end;
  end if;
  select guess into v_gw from public.cl_submissions where match_id = p_match and club_id = v_w;
  select guess into v_gl from public.cl_submissions where match_id = p_match and club_id = v_l;
  v_vars := public._club_vars('W', v_w) || public._club_vars('L', v_l)
         || public._club_vars('H', m.home_club_id) || public._club_vars('A', m.away_club_id)
         || jsonb_build_object(
              'E', case when v_w = m.home_club_id then m.home_goals || ':' || m.away_goals else m.away_goals || ':' || m.home_goals end,
              'ER', m.home_goals || ':' || m.away_goals,
              'S', coalesce(gw || ':' || gl, ''),
              'P', case when t.pen_a is null then '' when v_w = t.club_a then t.pen_a || ':' || t.pen_b else t.pen_b || ':' || t.pen_a end,
              'R', m.round_name,
              'LOHN', case when (select international from public.clubs where id = v_w) then
                        case when (select international from public.clubs where id = v_l) then ''
                             else ' Für Platz zwei bekommt ' || (public._club_vars('L', v_l) ->> 'L') || ' 1 Bonus-Chance für die nächste Saison.' end
                      when (select international from public.clubs where id = v_l) then ' Als Lohn gibt es 3 Bonus-Chancen für die nächste Saison.'
                      else ' Als Lohn gibt es 3 Bonus-Chancen für die nächste Saison, ' || (public._club_vars('L', v_l) ->> 'L') || ' bekommt 1.' end,
              'Z', public._fmt_guess(t.guess_target), 'GW', public._fmt_guess(v_gw), 'GL', public._fmt_guess(v_gl),
              'X', case t.decided_by when 'schaetzfrage' then 'die Schätzfrage' when 'restchancen' then 'der Blick auf die übrigen Chancen'
                                     when 'abgabezeit' then 'die frühere Abgabe' when 'aktivitaet' then 'die Zahl der verpassten Abgaben'
                                     else 'Losfee Hilde Hirsch' end);
  v_seed := abs(hashtext(p_match::text));
  insert into public.cl_reports (match_id, category, weight, headline, body)
  values (p_match, v_cat, (v_txt -> v_cat ->> 'w')::int,
          public._fill(v_txt -> v_cat -> 'h' ->> (v_seed % jsonb_array_length(v_txt -> v_cat -> 'h')), v_vars),
          public._fill(v_txt -> v_cat -> 'b' ->> ((v_seed / 7) % jsonb_array_length(v_txt -> v_cat -> 'b')), v_vars))
  on conflict (match_id) do nothing;
end $$;

-- ---------- Bericht zum Supercup ----------
create or replace function public._supercup_report(p_supercup uuid)
returns void language plpgsql security definer set search_path = public as $$
declare s record; v_txt jsonb := public._supercup_texts(); v_cat text; v_vars jsonb; v_seed int; v_l uuid; sw text; sl text;
begin
  select x.*, y.name as system_name into s from public.supercups x join public.league_systems y on y.id = x.system_id where x.id = p_supercup;
  if s.winner_club_id is null then return; end if;
  v_l := case when s.winner_club_id = s.home_club_id then s.away_club_id else s.home_club_id end;
  sw := case when s.winner_club_id = s.home_club_id then 'heim' else 'gast' end;
  sl := case when sw = 'heim' then 'gast' else 'heim' end;
  v_cat := case s.decided_by when 'versaeumt' then 'versaeumt' when 'elfmeter' then 'elfmeter'
             when 'regulaer' then case when abs(s.home_goals - s.away_goals) >= 4 then 'klar' else 'sieg' end
             else 'glueck' end;
  v_vars := public._club_vars('W', s.winner_club_id) || public._club_vars('L', v_l)
         || public._club_vars('H', s.home_club_id) || public._club_vars('A', s.away_club_id)
         || jsonb_build_object(
              'E', case when sw = 'heim' then s.home_goals || ':' || s.away_goals else s.away_goals || ':' || s.home_goals end,
              'ER', s.home_goals || ':' || s.away_goals,
              'P', case when s.pen_home is null then '' when sw = 'heim' then s.pen_home || ':' || s.pen_away else s.pen_away || ':' || s.pen_home end,
              'TW', public._supercup_goal_text(s.play_log, sw), 'TL', public._supercup_goal_text(s.play_log, sl),
              'LT', case when public._supercup_goal_text(s.play_log, sl) = 'gar nicht' then (public._club_vars('L', v_l) ->> 'L') || ' blieb ohne Tor.'
                         else (public._club_vars('L', v_l) ->> 'L') || ' traf ' || public._supercup_goal_text(s.play_log, sl) || '.' end,
              'SY', s.system_name,
              'X', case s.decided_by when 'schaetzfrage' then 'die Schätzfrage' when 'abgabezeit' then 'die frühere Abgabe'
                                     when 'aktivitaet' then 'die Zahl der verpassten Abgaben' else 'Losfee Hilde Hirsch' end);
  v_seed := abs(hashtext(p_supercup::text));
  insert into public.supercup_reports (supercup_id, category, weight, headline, body)
  values (p_supercup, v_cat, (v_txt -> v_cat ->> 'w')::int,
          public._fill(v_txt -> v_cat -> 'h' ->> (v_seed % jsonb_array_length(v_txt -> v_cat -> 'h')), v_vars),
          public._fill(v_txt -> v_cat -> 'b' ->> ((v_seed / 7) % jsonb_array_length(v_txt -> v_cat -> 'b')), v_vars))
  on conflict (supercup_id) do nothing;
end $$;

-- ---------- Push nach der Auswertung ----------
create or replace function public._cl_push(p_round uuid)
returns void language plpgsql security definer set search_path = public as $$
declare r record; m record; t record;
begin
  select * into r from public.cl_rounds where id = p_round;
  for m in select cm.*, h.name hn, a.name an, h.manager_id hm, a.manager_id am
             from public.cl_matches cm join public.clubs h on h.id = cm.home_club_id join public.clubs a on a.id = cm.away_club_id
            where cm.round_id = p_round loop
    select * into t from public.cl_ties where id = m.tie_id;
    perform public._push_add(x.mgr, 'zeitung', 'cl:' || p_round, format('Champions League: %s', r.name),
      format('%s %s:%s %s%s', m.hn, m.home_goals, m.away_goals, m.an,
             case when r.leg = 1 or t.winner_club_id is null then ''
                  else format(' – weiter: %s', (select name from public.clubs where id = t.winner_club_id)) end),
      './#cl', 'append')
      from (values (m.hm), (m.am)) x(mgr) where x.mgr is not null;
  end loop;
end $$;

create or replace function public._supercup_push(p_supercup uuid)
returns void language plpgsql security definer set search_path = public as $$
declare s record;
begin
  select x.*, h.name hn, a.name an, h.manager_id hm, a.manager_id am into s
    from public.supercups x join public.clubs h on h.id = x.home_club_id join public.clubs a on a.id = x.away_club_id where x.id = p_supercup;
  perform public._push_add(y.mgr, 'zeitung', 'sc:' || p_supercup, 'Supercup',
    format('%s %s:%s %s%s', s.hn, s.home_goals, s.away_goals, s.an,
           case when s.decided_by = 'elfmeter' then format(' (i. E. %s:%s)', s.pen_home, s.pen_away) else '' end),
    './#supercup', 'append')
    from (values (s.hm), (s.am)) y(mgr) where y.mgr is not null;
end $$;

-- ---------- Auswertungen mit Bericht und Push (Stand Teil 3/4, ergänzt) ----------
create or replace function public._cl_evaluate_round(p_round uuid)
returns int language plpgsql security definer set search_path = public as $$
declare r record; m record; c record; sh record; sa record; v_n int := 0; t record; v_loser uuid;
begin
  select * into r from public.cl_rounds where id = p_round for update;
  if r.id is null then raise exception 'CL-Runde nicht gefunden'; end if;
  if r.evaluated_at is not null then raise exception 'Die Runde ist schon ausgewertet'; end if;
  if r.drawn_at is null then raise exception 'Die Runde ist noch nicht ausgelost'; end if;
  if now() < r.deadline then raise exception 'Der Abgabeschluss ist noch nicht erreicht'; end if;
  for m in select * from public.cl_matches where round_id = p_round order by id loop
    for c in select x.club_id from (values (m.home_club_id), (m.away_club_id)) x(club_id)
               join public.clubs cl on cl.id = x.club_id and cl.is_ai loop
      perform public._cl_ai(m.id, c.club_id);
    end loop;
    select * into sh from public.cl_submissions where match_id = m.id and club_id = m.home_club_id;
    select * into sa from public.cl_submissions where match_id = m.id and club_id = m.away_club_id;
    update public.cl_matches set home_goals = coalesce(sh.chances, 0), away_goals = coalesce(sa.chances, 0),
           home_missed = sh.club_id is null, away_missed = sa.club_id is null where id = m.id;
    if r.leg is distinct from 1 then
      perform public._cl_decide_tie(m.tie_id, m.id);
      select * into t from public.cl_ties where id = m.tie_id;
      v_loser := case when t.winner_club_id = t.club_a then t.club_b else t.club_a end;
      update public.cl_clubs set out_round = r.number where cl_id = r.cl_id and club_id = v_loser;
    end if;
    perform public._cl_report(m.id);
    v_n := v_n + 1;
  end loop;
  update public.cl_rounds set evaluated_at = now() where id = p_round;
  if r.number in (2, 4) then
    perform public._cl_draw_next(r.cl_id, r.number);
  elsif r.number = 5 then
    update public.champions_leagues set status = 'beendet',
           winner_club_id = (select winner_club_id from public.cl_ties where cl_id = r.cl_id and stage = 'finale')
     where id = r.cl_id;
  end if;
  perform public._cl_push(p_round);
  perform public._log('cl_auswertung', format('Champions League: %s ausgewertet', r.name), null, jsonb_build_object('round_id', p_round));
  return v_n;
end $$;

-- Supercup-Auswertung (Stand Teil 4), ergänzt um Bericht und Push
create or replace function public._supercup_evaluate(p_supercup uuid)
returns void language plpgsql security definer set search_path = public as $$
declare s record; sh record; sa record; c record; gh int := 0; ga int := 0; i int; v_log jsonb := '[]'; jh boolean := false; ja boolean := false;
        v_season uuid; v_win uuid; v_by text; p record; v_target numeric(4, 2); dh numeric; da numeric; mh int; ma int;
begin
  select * into s from public.supercups where id = p_supercup for update;
  if s.id is null then raise exception 'Supercup nicht gefunden'; end if;
  if s.evaluated_at is not null then raise exception 'Der Supercup ist schon ausgewertet'; end if;
  if now() < s.deadline then raise exception 'Der Abgabeschluss ist noch nicht erreicht'; end if;
  for c in select x.club_id from (values (s.home_club_id), (s.away_club_id)) x(club_id)
             join public.clubs cl on cl.id = x.club_id and cl.is_ai loop
    perform public._supercup_ai(p_supercup, c.club_id);
  end loop;
  select * into sh from public.supercup_submissions where supercup_id = p_supercup and club_id = s.home_club_id;
  select * into sa from public.supercup_submissions where supercup_id = p_supercup and club_id = s.away_club_id;

  if sh.club_id is not null and sa.club_id is not null then
    for i in 1 .. 7 loop
      v_log := v_log || jsonb_build_object('n', i, 'seite', 'heim', 'angriff', substr(sh.attacks, i, 1), 'abwehr', substr(sa.defenses, i, 1),
                                           'tor', not public._supercup_stops(substr(sa.defenses, i, 1), substr(sh.attacks, i, 1)));
      if not public._supercup_stops(substr(sa.defenses, i, 1), substr(sh.attacks, i, 1)) then gh := gh + 1; end if;
      v_log := v_log || jsonb_build_object('n', i, 'seite', 'gast', 'angriff', substr(sa.attacks, i, 1), 'abwehr', substr(sh.defenses, i, 1),
                                           'tor', not public._supercup_stops(substr(sh.defenses, i, 1), substr(sa.attacks, i, 1)));
      if not public._supercup_stops(substr(sh.defenses, i, 1), substr(sa.attacks, i, 1)) then ga := ga + 1; end if;
    end loop;
    -- Elfmeter-Joker: 1 Chance aus dem Ligabudget, falls noch frei; sonst verfällt er
    for c in select x.club_id, x.seite from (values (s.home_club_id, 'heim'), (s.away_club_id, 'gast')) x(club_id, seite) loop
      if (c.seite = 'heim' and sh.joker) or (c.seite = 'gast' and sa.joker) then
        v_season := public._club_season_in(s.period_id, c.club_id);
        if v_season is not null and public._budget_available(v_season, c.club_id) >= 1 then
          insert into public.budget_ledger (season_id, club_id, kind, amount, reason)
          values (v_season, c.club_id, 'verbrauch', -1, 'Elfmeter-Joker im Supercup');
          if c.seite = 'heim' then gh := gh + 1; jh := true; else ga := ga + 1; ja := true; end if;
          v_log := v_log || jsonb_build_object('n', 8, 'seite', c.seite, 'joker', true, 'tor', true);
        else
          v_log := v_log || jsonb_build_object('n', 8, 'seite', c.seite, 'joker', true, 'tor', false, 'verfallen', true);
        end if;
      end if;
    end loop;
  elsif sh.club_id is not null then gh := 2; v_by := 'versaeumt'; v_win := s.home_club_id;
  elsif sa.club_id is not null then ga := 2; v_by := 'versaeumt'; v_win := s.away_club_id;
  end if;

  update public.supercups set home_goals = gh, away_goals = ga, home_missed = sh.club_id is null, away_missed = sa.club_id is null,
         home_joker = jh, away_joker = ja, play_log = v_log where id = p_supercup;

  if v_win is null then
    if gh <> ga then
      v_win := case when gh > ga then s.home_club_id else s.away_club_id end; v_by := 'regulaer';
    else
      select * into p from public._cup_penalties(sh.shots, sh.dives, sa.shots, sa.dives);
      update public.supercups set pen_home = p.ph, pen_away = p.pa, pen_log = p.log where id = p_supercup;
      if p.ph <> p.pa then
        v_win := case when p.ph > p.pa then s.home_club_id else s.away_club_id end; v_by := 'elfmeter';
      else
        v_target := round((1 + random() * 49)::numeric, 2);
        update public.supercups set guess_target = v_target where id = p_supercup;
        dh := abs(sh.guess - v_target); da := abs(sa.guess - v_target);
        mh := public._missed_in_period(s.period_id, s.home_club_id); ma := public._missed_in_period(s.period_id, s.away_club_id);
        if dh is distinct from da and (dh is not null or da is not null) then
          v_win := case when da is null or (dh is not null and dh < da) then s.home_club_id else s.away_club_id end; v_by := 'schaetzfrage';
        elsif sh.updated_at is distinct from sa.updated_at and sh.club_id is not null and sa.club_id is not null then
          v_win := case when sh.updated_at < sa.updated_at then s.home_club_id else s.away_club_id end; v_by := 'abgabezeit';
        elsif mh <> ma then
          v_win := case when mh < ma then s.home_club_id else s.away_club_id end; v_by := 'aktivitaet';
        else
          v_win := case when random() < 0.5 then s.home_club_id else s.away_club_id end; v_by := 'los';
        end if;
      end if;
    end if;
  end if;
  update public.supercups set winner_club_id = v_win, decided_by = v_by, evaluated_at = now() where id = p_supercup;
  perform public._supercup_report(p_supercup);
  perform public._supercup_push(p_supercup);
  perform public._log('supercup_ausgewertet', format('Supercup %s:%s', gh, ga), null, jsonb_build_object('supercup_id', p_supercup, 'winner', v_win));
end $$;

-- ---------- Erinnerungen um 14 Uhr: Liga, Pokal, Champions League, Supercup, CL-Wahl ----------
create or replace function public._push_reminder(p_force boolean default false)
returns int language plpgsql security definer set search_path = public as $$
declare r record; v_n int := 0; v_today date := (now() at time zone 'Europe/Berlin')::date;
begin
  if not p_force and extract(hour from now() at time zone 'Europe/Berlin') <> 14 then return 0; end if;
  for r in
    select d.id as md, d.number, c.id as club, c.manager_id, o.name as opp_name
      from public.matchdays d
      join public.seasons s on s.id = d.season_id and s.status = 'laufend'
      join public.matches m on m.matchday_id = d.id
      cross join lateral (values (m.home_club_id, m.away_club_id), (m.away_club_id, m.home_club_id)) x(own, opp)
      join public.clubs c on c.id = x.own and c.manager_id is not null and not c.is_ai
      join public.clubs o on o.id = x.opp
      join public.season_clubs sc on sc.season_id = d.season_id and sc.club_id = c.id and not sc.is_inactive
     where d.evaluated_at is null and d.deadline > now() and (d.deadline at time zone 'Europe/Berlin')::date = v_today
       and not exists (select 1 from public.submissions sb where sb.match_id = m.id and sb.club_id = c.id)
  loop
    perform public._push_add(r.manager_id, 'erinnerung', 'md:' || r.md || ':' || r.club, 'Abgabe bis 20 Uhr',
      format('Spieltag %s gegen %s: Du hast noch keine Chancen eingetragen.', r.number, r.opp_name), './#spieltage');
    v_n := v_n + 1;
  end loop;
  for r in
    select cr.id as rd, cr.name, c.id as club, c.manager_id, o.name as opp_name
      from public.cup_rounds cr join public.cups cu on cu.id = cr.cup_id and cu.status = 'laufend'
      join public.cup_matches m on m.round_id = cr.id
      cross join lateral (values (m.home_club_id, m.away_club_id), (m.away_club_id, m.home_club_id)) x(own, opp)
      join public.clubs c on c.id = x.own and c.manager_id is not null and not c.is_ai
      join public.clubs o on o.id = x.opp
     where cr.evaluated_at is null and cr.deadline > now() and (cr.deadline at time zone 'Europe/Berlin')::date = v_today
       and not exists (select 1 from public.cup_submissions sb where sb.match_id = m.id and sb.club_id = c.id)
  loop
    perform public._push_add(r.manager_id, 'erinnerung', 'pk:' || r.rd || ':' || r.club, 'Pokal: Abgabe bis 20 Uhr',
      format('%s gegen %s: Du hast noch nichts eingetragen.', r.name, r.opp_name), './#pokal');
    v_n := v_n + 1;
  end loop;
  for r in
    select cr.id as rd, cr.name, c.id as club, c.manager_id, o.name as opp_name
      from public.cl_rounds cr join public.champions_leagues cu on cu.id = cr.cl_id and cu.status = 'laufend'
      join public.cl_matches m on m.round_id = cr.id
      cross join lateral (values (m.home_club_id, m.away_club_id), (m.away_club_id, m.home_club_id)) x(own, opp)
      join public.clubs c on c.id = x.own and c.manager_id is not null and not c.is_ai
      join public.clubs o on o.id = x.opp
     where cr.evaluated_at is null and cr.drawn_at is not null and cr.deadline > now() and (cr.deadline at time zone 'Europe/Berlin')::date = v_today
       and not exists (select 1 from public.cl_submissions sb where sb.match_id = m.id and sb.club_id = c.id)
  loop
    perform public._push_add(r.manager_id, 'erinnerung', 'cl:' || r.rd || ':' || r.club, 'Champions League: Abgabe bis 20 Uhr',
      format('%s gegen %s: Du hast noch nichts eingetragen.', r.name, r.opp_name), './#cl');
    v_n := v_n + 1;
  end loop;
  for r in
    select s.id as sc, c.id as club, c.manager_id, o.name as opp_name
      from public.supercups s
      cross join lateral (values (s.home_club_id, s.away_club_id), (s.away_club_id, s.home_club_id)) x(own, opp)
      join public.clubs c on c.id = x.own and c.manager_id is not null and not c.is_ai
      join public.clubs o on o.id = x.opp
     where s.evaluated_at is null and s.deadline > now() and (s.deadline at time zone 'Europe/Berlin')::date = v_today
       and not exists (select 1 from public.supercup_submissions sb where sb.supercup_id = s.id and sb.club_id = c.id)
  loop
    perform public._push_add(r.manager_id, 'erinnerung', 'sc:' || r.sc || ':' || r.club, 'Supercup: Abgabe bis 20 Uhr',
      format('Supercup gegen %s: Du hast noch keine Aufstellung abgegeben.', r.opp_name), './#supercup');
    v_n := v_n + 1;
  end loop;
  -- Offene CL-Wahl: wie Liga und Pokal nur am Tag der Entscheidung (Auslosung 3 Tage vor dem Viertelfinale), falls noch nicht gewählt
  for r in select ch.cl_id, ch.user_id from public.cl_choices ch join public.champions_leagues c on c.id = ch.cl_id and c.status = 'qualifikation'
             join public.cl_rounds q on q.cl_id = c.id and q.number = 1
            where ch.status = 'offen' and ((q.deadline - interval '3 days') at time zone 'Europe/Berlin')::date = v_today loop
    perform public._push_add(r.user_id, 'erinnerung', 'clwahl:' || r.cl_id, 'Champions League: Wahl bis 20 Uhr',
      'Du hast dich mit zwei Vereinen qualifiziert. Wähle unter „Mein Verein“, welcher antritt. Sonst spielt der höher platzierte.', './#verein');
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- ---------- Berichte für die Seite ----------
create or replace function public.cl_reports(p_cl uuid default null)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('match_id', r.match_id, 'round', cr.name, 'number', cr.number, 'category', r.category,
           'weight', r.weight, 'headline', r.headline, 'body', r.body, 'created_at', r.created_at) order by cr.number desc, r.weight desc), '[]')
    from public.cl_reports r join public.cl_matches m on m.id = r.match_id join public.cl_rounds cr on cr.id = m.round_id
   where auth.uid() is not null
     and cr.cl_id = coalesce(p_cl, (select id from public.champions_leagues order by created_at desc limit 1));
$$;

create or replace function public.supercup_reports(p_period uuid default null)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('supercup_id', r.supercup_id, 'system', y.name, 'category', r.category,
           'headline', r.headline, 'body', r.body, 'created_at', r.created_at) order by y.sort), '[]')
    from public.supercup_reports r join public.supercups s on s.id = r.supercup_id join public.league_systems y on y.id = s.system_id
   where auth.uid() is not null
     and s.period_id = coalesce(p_period, (select x.period_id from public.supercups x order by x.deadline desc limit 1));
$$;

-- ---------- Rechte ----------
revoke all on function public._cl_texts(), public._supercup_texts(), public._supercup_goal_text(jsonb, text), public._fmt_guess(numeric),
  public._cl_report(uuid), public._supercup_report(uuid), public._cl_push(uuid), public._supercup_push(uuid),
  public._cl_evaluate_round(uuid), public._supercup_evaluate(uuid), public._push_reminder(boolean) from public, anon, authenticated;
revoke all on function public.cl_reports(uuid), public.supercup_reports(uuid) from public, anon;
grant execute on function public.cl_reports(uuid), public.supercup_reports(uuid) to authenticated;
