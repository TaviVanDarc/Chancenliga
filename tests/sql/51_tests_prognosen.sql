-- 1.0.1: Prognosen der Trainer im Spielbericht (Migration 19b)
create or replace function t.prog(p_typ_h text, p_txt_h text, p_typ_a text, p_txt_a text, p_h int, p_a int) returns text
language plpgsql as $$
declare m record; v_body text; v_new text;
begin
  -- irgendein Spiel mit Bericht; Interviews daran hängen, Ergebnis setzen, Bericht neu schreiben
  select mt.* into m from public.matches mt join public.match_reports r on r.match_id = mt.id
   order by mt.id limit 1;
  delete from public.interviews where report_match_id = m.id;
  update public.matches set home_goals = p_h, away_goals = p_a, home_missed = false, away_missed = false where id = m.id;
  update public.match_reports set body = 'X.' where match_id = m.id;
  if p_typ_h is not null then
    insert into public.interviews (season_id, club_id, kind, prio, question, report_match_id, answer_text, answer_typ, answered_at)
    values ((select season_id from public.matchdays where id = m.matchday_id), m.home_club_id, 'erzrivale', 1, 'Q', m.id, p_txt_h, p_typ_h, now());
  end if;
  if p_typ_a is not null then
    insert into public.interviews (season_id, club_id, kind, prio, question, report_match_id, answer_text, answer_typ, answered_at)
    values ((select season_id from public.matchdays where id = m.matchday_id), m.away_club_id, 'erzrivale', 1, 'Q', m.id, p_txt_a, p_typ_a, now());
  end if;
  perform public._iv_report(m.matchday_id);
  select body into v_body from public.match_reports where match_id = m.id;
  return v_body;
end $$;

do $$
declare x text;
begin
  perform t.check('P1 knapper Sieg gilt bei 2 Toren', public._iv_outcome('sieg_knapp', 4, 2, null, null) = 'treffer');
  perform t.check('P2 knapper Sieg bei 3 Toren: nur der Sieg stimmt', public._iv_outcome('sieg_knapp', 4, 1, null, null) = 'tendenz');
  perform t.check('P3 klarer Sieg bleibt 2–3 Tore', public._iv_outcome('sieg_klar', 4, 2, null, null) = 'treffer'
    and public._iv_outcome('sieg_klar', 2, 1, null, null) = 'tendenz');
  perform t.check('P4 hoher Sieg ab 4 Toren', public._iv_outcome('sieg_hoch', 5, 1, null, null) = 'treffer');

  -- Beide Trainer: knapp (Heim) gegen klar (Gast), Heim gewinnt 4:2
  x := t.prog('sieg_knapp', 'Das wird ein knapper Sieg.', 'sieg_klar', 'Wir gewinnen klar.', 4, 2);
  perform t.check('P5 ein gemeinsamer Absatz mit beiden Zitaten', x like '%„Das wird ein knapper Sieg.“%„Wir gewinnen klar.“%'
    and (length(x) - length(replace(x, 'Vor dem Spiel', ''))) / length('Vor dem Spiel') = 1, x);
  perform t.check('P6 vorsichtiges Verb bei knapp, kein „getönt“', (x like '%vorsichtig optimistisch%' or x like '%zurückhaltend%') and x not like '%getönt%', x);
  perform t.check('P7 „dagegen“ bei verschiedenen Prognosen', x like '% dagegen %', x);
  perform t.check('P8 Urteil: Heimtrainer behielt recht, Gast ging leer aus', x like '%Am Ende behielt % recht, für % ging die Rechnung nicht auf.', x);
  perform t.check('P9 Interviews als berichtet markiert, nichts doppelt', (select bool_and(reported) from public.interviews where answer_text in ('Das wird ein knapper Sieg.', 'Wir gewinnen klar.')));

  -- Beide daneben: beide tippen Sieg, es gibt ein Remis
  x := t.prog('sieg_hoch', 'Wir gewinnen haushoch.', 'sieg_knapp', 'Das wird ein knapper Sieg.', 1, 1);
  perform t.check('P10 beide daneben', x like '%keiner von beiden.' or x like '%lagen beide daneben.', x);

  -- Beide richtig: beide tippen Remis
  x := t.prog('remis', 'Ein Punkt wäre schon in Ordnung.', 'remis', 'Ein Punkt wäre schon in Ordnung.', 2, 2);
  perform t.check('P11 beide richtig, „ebenfalls“', (x like '%lagen beide richtig.' or x like '%behielten am Ende beide.') and x like '% ebenfalls %', x);

  -- Gast gewinnt 3:1, hatte klar getippt; Heim stapelte tief: Außenseiter richtig, Gast richtig
  x := t.prog('niederlage', 'Wir sind krasser Außenseiter.', 'sieg_klar', 'Wir gewinnen klar.', 1, 3);
  perform t.check('P12 Außenseiter-Tipp: tiefgestapelt bzw. ganz klein', x like '%tief%' or x like '%ganz klein%', x);
  perform t.check('P13 beide richtig', x like '%beide%', x);

  -- Gast gewinnt 2:1 mit „hoch“-Tipp, Heim hatte Remis getippt: Gast nur Tendenz, Heim daneben; Besserer zuerst
  x := t.prog('remis', 'Ein Punkt wäre schon in Ordnung.', 'sieg_hoch', 'Wir gewinnen haushoch.', 1, 2);
  perform t.check('P14 Tendenz vor daneben', x like '%Am Ende lag % zumindest mit dem Sieg richtig, für % ging die Rechnung nicht auf.', x);

  -- Nur ein Trainer: Einzelzitat, kein Punkt vor dem Komma
  x := t.prog('sieg_klar', 'Wir gewinnen klar.', null, null, 4, 2);
  perform t.check('P15 einzelnes Zitat ohne Punkt vor Komma', x not like '%.“,%', x);
  perform t.check('P16 einzelnes Zitat mit passender Einleitung (kein „vorsichtig“ bei klar)', x like '%„Wir gewinnen klar%' and x not like '%vorsichtig%', x);
  x := t.prog('sieg_knapp', 'Das wird ein knapper Sieg.', null, null, 4, 2);
  perform t.check('P17 einzelnes knappes Zitat: nicht getönt, gilt als Treffer', x not like '%getönt%' and x not like '%nicht ganz so%' and x not like '%anders als%', x);
end $$;
