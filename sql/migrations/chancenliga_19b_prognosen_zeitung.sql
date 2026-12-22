-- =====================================================================
-- Chancenliga 1.0.1 (22.12.2026): Prognosen der Trainer im Spielbericht
-- - „Knapper Sieg“ gilt bei 1 bis 2 Toren Unterschied (klar: 2–3, hoch: ab 4).
-- - Haben beide Trainer eines Spiels eine Prognose abgegeben, stehen beide
--   Zitate in einem Absatz mit einem gemeinsamen Urteil.
-- - Das Verb passt zur Prognose: vorsichtig bei „knapp“, siegessicher bei
--   „klar“ oder „hoch“, tiefgestapelt bei „Außenseiter“.
-- - Kein Punkt mehr im Zitat vor einem Komma („Das wird ein knapper Sieg“, hatte …).
-- Nur Zeitungstext, keine Spielregel. Voraussetzung: 19. Mehrfach ausführbar.
-- =====================================================================

create or replace function public._iv_outcome(p_typ text, p_own int, p_opp int, p_pown int, p_popp int) returns text
language sql immutable as $$
  select case p_typ
    when 'sieg_hoch'  then case when p_own - p_opp >= 4 then 'treffer' when p_own > p_opp then 'tendenz' else 'daneben' end
    when 'sieg_klar'  then case when p_own - p_opp between 2 and 3 then 'treffer' when p_own > p_opp then 'tendenz' else 'daneben' end
    when 'sieg_knapp' then case when p_own - p_opp between 1 and 2 then 'treffer' when p_own > p_opp then 'tendenz' else 'daneben' end
    when 'exakt'      then case when p_own = p_pown and p_opp = p_popp then 'exakt' when p_own > p_opp then 'tendenz' else 'daneben' end
    when 'remis'      then case when p_own = p_opp then 'treffer' when p_own > p_opp then 'besser' else 'daneben' end
    when 'niederlage' then case when p_own < p_opp then 'treffer' when p_own = p_opp then 'besser' else 'ueberraschung' end
    else case when p_own > p_opp then 's' when p_own = p_opp then 'u' else 'n' end end;
$$;

-- Einzelnes Zitat: Einleitung passend zur Prognose (geht vor den allgemeinen Einleitungen)
do $$
declare r text[]; v text[][] := array[
  ['sieg_knapp', '{TR}, Trainer {Xg}, hatte sich vor dem Spiel vorsichtig gezeigt: „{A}“'],
  ['sieg_knapp', 'Vor dem Anpfiff gab sich {TR}, Trainer {Xg}, zurückhaltend: „{A}“'],
  ['sieg_klar',  '„{A}“, hatte {TR}, Trainer {Xg}, noch vor dem Spiel getönt.'],
  ['sieg_klar',  'Vor dem Anpfiff gab sich {TR}, Trainer {Xg}, siegessicher: „{A}“'],
  ['sieg_hoch',  '„{A}“, hatte {TR}, Trainer {Xg}, vor dem Spiel großspurig angekündigt.'],
  ['sieg_hoch',  'Vor dem Anpfiff spuckte {TR}, Trainer {Xg}, große Töne: „{A}“'],
  ['exakt',      '{TR}, Trainer {Xg}, hatte sich vor dem Spiel festgelegt: „{A}“'],
  ['exakt',      'Vor dem Anpfiff wagte {TR}, Trainer {Xg}, eine genaue Prognose: „{A}“'],
  ['remis',      '{TR}, Trainer {Xg}, hatte vor dem Spiel mit einer Punkteteilung gerechnet: „{A}“'],
  ['remis',      'Vor dem Anpfiff gab sich {TR}, Trainer {Xg}, bescheiden: „{A}“'],
  ['niederlage', '{TR}, Trainer {Xg}, hatte vor dem Spiel tiefgestapelt: „{A}“'],
  ['niederlage', 'Vor dem Anpfiff machte sich {TR}, Trainer {Xg}, ganz klein: „{A}“'],
  ['*tendenz',   'Immerhin lag der Trainer mit dem Sieg richtig, nur die Höhe stimmte nicht.']];
begin
  foreach r slice 1 in array v loop
    if r[1] = '*tendenz' then
      insert into public.interview_texts (grp, typ, outcome, part, text)
      select 'pre', '*', 'tendenz', 'tail', r[2]
       where not exists (select 1 from public.interview_texts where grp = 'pre' and text = r[2]);
    else
      insert into public.interview_texts (grp, typ, outcome, part, text)
      select 'pre', r[1], '*', 'intro', r[2]
       where not exists (select 1 from public.interview_texts where grp = 'pre' and text = r[2]);
    end if;
  end loop;
end $$;

-- Gemeinsamer Absatz für beide Trainer: Verb und Ergänzung je Prognose
create or replace function public._iv_pair_phrase(p_typ text, p_seed int) returns text[]
language plpgsql immutable as $$
declare v jsonb := '{
  "sieg_hoch":  [["spuckte", "große Töne"], ["gab sich", "siegessicher"]],
  "sieg_klar":  [["gab sich", "siegessicher"], ["zeigte sich", "selbstbewusst"]],
  "sieg_knapp": [["zeigte sich", "vorsichtig optimistisch"], ["gab sich", "zurückhaltend"]],
  "exakt":      [["legte sich", "fest"], ["wagte", "eine genaue Prognose"]],
  "remis":      [["rechnete", "mit einer Punkteteilung"], ["gab sich", "bescheiden"]],
  "niederlage": [["stapelte", "tief"], ["machte sich", "ganz klein"]]
}'::jsonb; a jsonb;
begin
  a := v -> p_typ;
  if a is null then return null; end if;
  a := a -> (abs(p_seed) % jsonb_array_length(a));
  return array[a ->> 0, a ->> 1];
end $$;

-- Urteil je Trainer: Rang (je kleiner, desto besser) und zwei Satzformen
-- (erste Stelle nach „Am Ende“, zweite Stelle nach dem Komma)
create or replace function public._iv_pair_verdict(p_out text, p_who text) returns text[]
language sql immutable as $$
  select case p_out
    when 'exakt'         then array['1', format('traf %s das Ergebnis sogar exakt', p_who), format('%s traf das Ergebnis sogar exakt', p_who)]
    when 'treffer'       then array['2', format('behielt %s recht', p_who), format('%s behielt recht', p_who)]
    when 'tendenz'       then array['3', format('lag %s zumindest mit dem Sieg richtig', p_who), format('%s lag zumindest mit dem Sieg richtig', p_who)]
    when 'besser'        then array['4', format('kam es für %s sogar besser als erwartet', p_who), format('für %s kam es sogar besser als erwartet', p_who)]
    when 'ueberraschung' then array['4', format('gelang %s die Überraschung', p_who), format('%s gelang die Überraschung', p_who)]
    else                      array['5', format('ging für %s die Rechnung nicht auf', p_who), format('für %s ging die Rechnung nicht auf', p_who)] end;
$$;

create or replace function public._iv_report(p_matchday uuid) returns void
language plpgsql security definer set search_path = public as $$
declare i record; m record; v_own int; v_opp int; v_out text; v_grp text; v_vars jsonb; v_intro text; v_tail text;
        v_txt text; v_seed int; v_rank int; v_name text;
        p record; a record; b record; v_who text[]; v_tr text[]; v_ph text[]; v_ou text[]; v_vd text[]; v_vd2 text[];
        k int; v_first int; v_second int;
        c_typen constant text[] := array['sieg_hoch', 'sieg_klar', 'sieg_knapp', 'exakt', 'remis', 'niederlage'];
begin
  -- Beide Trainer eines Spiels mit Prognose: ein gemeinsamer Absatz
  for p in select ia.id as a_id, ib.id as b_id from public.interviews ia
             join public.interviews ib on ib.report_match_id = ia.report_match_id and ib.club_id <> ia.club_id and ib.id > ia.id
             join public.matches mm on mm.id = ia.report_match_id
            where mm.matchday_id = p_matchday
              and ia.answered_at is not null and ib.answered_at is not null and not ia.reported and not ib.reported
              and public._iv_grp(ia.kind) = 'pre' and public._iv_grp(ib.kind) = 'pre'
              and ia.answer_typ = any(c_typen) and ib.answer_typ = any(c_typen)
              and not coalesce(mm.home_missed, false) and not coalesce(mm.away_missed, false)
            order by ia.id loop
    select * into a from public.interviews where id = p.a_id;
    select * into b from public.interviews where id = p.b_id;
    select * into m from public.matches where id = a.report_match_id;
    -- Heimtrainer zuerst
    if a.club_id <> m.home_club_id then select * into a from public.interviews where id = p.b_id; select * into b from public.interviews where id = p.a_id; end if;
    v_who := array[]::text[]; v_tr := array[]::text[]; v_ph := array[]::text[]; v_ou := array[]::text[];
    for k in 1..2 loop
      if k = 1 then i := a; else i := b; end if;
      select p2.display_name, c.name into v_name, v_txt from public.clubs c left join public.profiles p2 on p2.user_id = c.manager_id where c.id = i.club_id;
      v_name := coalesce(v_name, 'der Trainer');
      v_tr := v_tr || v_name;
      v_who := v_who || case when v_name = v_txt then v_name
                             else v_name || ', Trainer ' || (public._club_vars('X', i.club_id) ->> 'Xg') || ',' end;
      v_seed := abs(hashtext(i.id::text));
      v_ph := v_ph || public._iv_pair_phrase(i.answer_typ, v_seed);
      v_own := case when i.club_id = m.home_club_id then m.home_goals else m.away_goals end;
      v_opp := case when i.club_id = m.home_club_id then m.away_goals else m.home_goals end;
      v_ou := v_ou || public._iv_outcome(i.answer_typ, v_own, v_opp, i.pred_own, i.pred_opp);
    end loop;
    -- „Vor dem Spiel zeigte sich X vorsichtig optimistisch: „…“ Y gab sich dagegen siegessicher: „…““
    v_txt := format('Vor dem Spiel %s %s %s: „%s“', v_ph[1], v_who[1], v_ph[2], a.answer_text)
          || ' ' || format('%s %s %s %s: „%s“', v_who[2], v_ph[3],
                           case when a.answer_typ = b.answer_typ then 'ebenfalls' else 'dagegen' end, v_ph[4], b.answer_text);
    -- Urteil
    if v_ou[1] in ('treffer', 'exakt') and v_ou[2] in ('treffer', 'exakt') then
      v_txt := v_txt || ' ' || case when abs(hashtext(a.id::text)) % 2 = 0 then 'Am Ende lagen beide richtig.' else 'Recht behielten am Ende beide.' end;
    elsif v_ou[1] = 'daneben' and v_ou[2] = 'daneben' then
      v_txt := v_txt || ' ' || case when abs(hashtext(a.id::text)) % 2 = 0 then 'Recht behalten hat am Ende keiner von beiden.' else 'Am Ende lagen beide daneben.' end;
    else
      v_vd := public._iv_pair_verdict(v_ou[1], v_tr[1]);
      v_vd2 := public._iv_pair_verdict(v_ou[2], v_tr[2]);
      if v_vd2[1]::int < v_vd[1]::int then v_first := 2; v_second := 1; else v_first := 1; v_second := 2; end if;
      v_txt := v_txt || ' Am Ende ' || (case when v_first = 1 then v_vd else v_vd2 end)[2] || ', '
                     || (case when v_second = 1 then v_vd else v_vd2 end)[3] || '.';
    end if;
    v_txt := regexp_replace(v_txt, '\.“,', '“,', 'g');
    update public.match_reports set body = body || ' ' || v_txt where match_id = a.report_match_id;
    update public.interviews set reported = true where id in (a.id, b.id);
  end loop;

  -- Übrige Interviews einzeln (wie bisher)
  for i in select iv.* from public.interviews iv join public.matches mm on mm.id = iv.report_match_id
            where mm.matchday_id = p_matchday and iv.answered_at is not null and not iv.reported
            order by iv.prio, iv.id loop
    select * into m from public.matches where id = i.report_match_id;
    if (i.club_id = m.home_club_id and coalesce(m.home_missed, false)) or (i.club_id = m.away_club_id and coalesce(m.away_missed, false)) then
      update public.interviews set answer_id = null, answer_text = null, answer_typ = null, pred_own = null, pred_opp = null,
             tip_club = null, answered_at = null, reported = true where id = i.id;
      continue;
    end if;
    if i.kind = 'meistertipp' then
      update public.interviews set reported = true where id = i.id;
      continue;
    end if;
    v_own := case when i.club_id = m.home_club_id then m.home_goals else m.away_goals end;
    v_opp := case when i.club_id = m.home_club_id then m.away_goals else m.home_goals end;
    v_grp := public._iv_grp(i.kind);
    v_out := case when v_grp = 'pre' then public._iv_outcome(i.answer_typ, v_own, v_opp, i.pred_own, i.pred_opp)
                  when v_own > v_opp then 's' when v_own = v_opp then 'u' else 'n' end;
    select t.rank into v_rank from public.league_table((select season_id from public.matchdays where id = m.matchday_id)) t where t.club_id = i.club_id;
    select p2.display_name into v_name from public.clubs c join public.profiles p2 on p2.user_id = c.manager_id where c.id = i.club_id;
    v_vars := i.vars || public._club_vars('X', i.club_id) || jsonb_build_object(
      'TR', coalesce(v_name, 'der Trainer'), 'A', i.answer_text, 'Q', i.question, 'PR', v_rank,
      'R', format('%s:%s', v_own, v_opp));
    v_seed := abs(hashtext(i.id::text));
    v_intro := public._iv_pick(v_grp, i.answer_typ, 'intro', '*', v_seed);
    v_tail := public._iv_pick(v_grp, i.answer_typ, 'tail', v_out, v_seed / 3);
    v_txt := btrim(coalesce(public._fill(v_intro, v_vars), '') || ' ' || coalesce(public._fill(v_tail, v_vars), ''));
    v_txt := regexp_replace(v_txt, '\.“,', '“,', 'g');
    if v_txt <> '' then
      update public.match_reports set body = body || ' ' || v_txt where match_id = i.report_match_id;
    end if;
    update public.interviews set reported = true where id = i.id;
  end loop;
end $$;

revoke all on function public._iv_pair_phrase(text, int), public._iv_pair_verdict(text, text) from public, anon, authenticated;
