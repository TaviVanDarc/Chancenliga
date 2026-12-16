-- Chancenliga 0.9.1: neue Spielberichte
create or replace function public._report_texts_extra()
returns jsonb language sql immutable as $$ select $j$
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
$j$::jsonb $$;

-- Zusätzliche Fälle für ein Spiel: {"cats": [...], "vars": {...}}
create or replace function public._extra_report(p_matchday uuid, p_match uuid, p_win uuid, p_los uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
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

do $m$
declare d text; d2 text;
begin
  d := pg_get_functiondef('public._generate_reports(uuid)'::regprocedure);
  d := replace(d, E'\r\n', E'\n');
  if position('_extra_report' in d) > 0 then return; end if;
  d2 := replace(d, 'v_txt jsonb := public._report_texts();', 'v_txt jsonb := public._report_texts() || public._report_texts_extra();');
  d2 := replace(d2, E'    v_best := -1;\n',
    E'    v_cats := v_cats || coalesce(array(select jsonb_array_elements_text(public._extra_report(p_matchday, m.id, v_win, v_los) -> ''cats'')), ''{}'');\n'
    || E'    v_vars := v_vars || coalesce(public._extra_report(p_matchday, m.id, v_win, v_los) -> ''vars'', ''{}'');\n'
    || E'    v_best := -1;\n');
  d2 := replace(d2, E'if v_win is not null and v_cat <> ''neuer_fuehrer'' then',
    E'if v_win is not null and v_cat not in (''neuer_fuehrer'', ''aufholjagd'', ''raus_keller'') then');
  if d2 = d or position('_extra_report' in d2) = 0 or position('_report_texts_extra' in d2) = 0
     or position('''raus_keller'') then' in d2) = 0 then
    raise exception '_generate_reports: Stelle nicht gefunden';
  end if;
  execute d2;
end $m$;

revoke execute on function public._report_texts_extra() from public, anon, authenticated;
revoke execute on function public._extra_report(uuid, uuid, uuid, uuid) from public, anon, authenticated;
