-- =====================================================================
-- Chancenliga 0.9.6: Interviews mit Harry Hirsch
-- Fragen, Antworten und Berichtssätze liegen als Daten vor (Fragenkatalog).
-- Mehrfach ausführbar.
-- =====================================================================

-- ---------- Einstellungen je Saison ----------
alter table public.seasons add column if not exists interview_min int;
alter table public.seasons add column if not exists interview_max int;
alter table public.seasons add column if not exists interview_bonus int[];

-- ---------- Fragenkatalog ----------
create table if not exists public.interview_questions (
  id      bigint generated always as identity primary key,
  kind    text not null,
  text    text not null check (char_length(text) between 3 and 300),
  active  boolean not null default true,
  sort    int not null default 0
);
create table if not exists public.interview_answers (
  id          bigint generated always as identity primary key,
  question_id bigint not null references public.interview_questions(id) on delete cascade,
  text        text not null check (char_length(text) between 1 and 200),
  typ         text not null default 'neutral',
  sort        int not null default 0
);
-- Sätze für den Spielbericht: part 'intro' (outcome leer) oder 'tail' (outcome s/u/n bzw. treffer, tendenz, ...)
create table if not exists public.interview_texts (
  id       bigint generated always as identity primary key,
  grp      text not null,
  typ      text not null default '*',
  outcome  text not null default '*',
  part     text not null check (part in ('intro', 'tail')),
  text     text not null check (char_length(text) between 1 and 400)
);
create table if not exists public.interviews (
  id              bigint generated always as identity primary key,
  season_id       uuid not null references public.seasons(id),
  club_id         uuid not null references public.clubs(id),
  kind            text not null,
  prio            int not null,
  question_id     bigint references public.interview_questions(id) on delete set null,
  question        text not null,
  report_match_id uuid not null references public.matches(id),
  origin_match_id uuid references public.matches(id),
  vars            jsonb not null default '{}',
  answer_id       bigint references public.interview_answers(id) on delete set null,
  answer_text     text,
  answer_typ      text,
  pred_own        int,
  pred_opp        int,
  answered_at     timestamptz,
  reported        boolean not null default false,
  created_at      timestamptz not null default now(),
  unique (club_id, report_match_id)
);
create index if not exists interviews_season on public.interviews (season_id, club_id);
alter table public.interviews add column if not exists tip_club uuid references public.clubs(id);
alter table public.interviews drop constraint if exists interviews_club_id_report_match_id_key;
create unique index if not exists interviews_slot on public.interviews (club_id, report_match_id) where kind <> 'meistertipp';
alter table public.interview_questions enable row level security;
alter table public.interview_answers enable row level security;
alter table public.interview_texts enable row level security;
alter table public.interviews enable row level security;
revoke all on public.interview_questions, public.interview_answers, public.interview_texts, public.interviews from anon, authenticated;

-- ---------- Grundbausteine ----------
-- Rangfolge: kleinere Zahl = wichtiger. Pro Verein und Spiel gibt es höchstens ein Interview.
create or replace function public._iv_prio(p_kind text) returns int
language sql immutable as $$
  select case p_kind when 'admin' then 0 when 'erzrivale' then 1 when 'spitzenspiel' then 2 when 'derby' then 3
    when 'keller' then 4 when 'niederlage_hoch' then 5 when 'sieg_hoch' then 6 when 'niederlagenserie' then 7
    when 'siegesserie' then 8 when 'torreich' then 9 when 'neuling' then 10 when 'fazit' then 11 when 'meistertipp' then 99 else 50 end;
$$;
create or replace function public._iv_grp(p_kind text) returns text
language sql immutable as $$
  select case when p_kind in ('erzrivale', 'spitzenspiel', 'derby', 'keller') then 'pre' else p_kind end;
$$;

create or replace function public._loss_streak(p_season uuid, p_club uuid) returns int
language plpgsql stable security definer set search_path = public as $$
declare r record; n int := 0;
begin
  for r in select case when m.home_club_id = p_club then m.home_goals - m.away_goals else m.away_goals - m.home_goals end as diff
             from public.matches m join public.matchdays d on d.id = m.matchday_id
            where d.season_id = p_season and d.evaluated_at is not null and p_club in (m.home_club_id, m.away_club_id)
            order by d.evaluated_at desc, d.number desc loop
    exit when r.diff >= 0;
    n := n + 1;
  end loop;
  return n;
end $$;

-- nächstes offenes Spiel eines Vereins nach Spieltag p_after
create or replace function public._iv_next_match(p_season uuid, p_club uuid, p_after int) returns uuid
language sql stable security definer set search_path = public as $$
  select m.id from public.matches m join public.matchdays d on d.id = m.matchday_id
   where d.season_id = p_season and d.number > p_after and d.evaluated_at is null
     and p_club in (m.home_club_id, m.away_club_id)
   order by d.number limit 1;
$$;

-- Interview anbieten (Regeln: Rangfolge, Höchstzahl, nur echte Manager)
create or replace function public._iv_offer(p_club uuid, p_report_match uuid, p_kind text, p_origin uuid,
                                            p_vars jsonb, p_question bigint default null, p_force boolean default false)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_season uuid; v_md record; v_c record; v_ex record; v_prio int := public._iv_prio(p_kind);
        v_q record; v_opp uuid; v_vars jsonb; v_max int; v_id bigint; v_m record;
begin
  if p_report_match is null then return null; end if;
  select mt.* into v_m from public.matches mt where mt.id = p_report_match;
  select d.* into v_md from public.matchdays d where d.id = v_m.matchday_id;
  v_season := v_md.season_id;
  if v_md.evaluated_at is not null or v_md.deadline <= now() then
    if p_force then raise exception 'Das Spiel ist schon vorbei'; end if;
    return null;
  end if;
  select c.*, sc.is_inactive into v_c from public.clubs c
    join public.season_clubs sc on sc.club_id = c.id and sc.season_id = v_season where c.id = p_club;
  if not found or v_c.is_ai or v_c.manager_id is null or v_c.is_inactive then
    if p_force then raise exception 'Dieser Verein bekommt keine Interviews (KI, ohne Manager oder inaktiv)'; end if;
    return null;
  end if;
  if p_kind = 'meistertipp' then
    if exists (select 1 from public.interviews where season_id = v_season and club_id = p_club and kind = 'meistertipp') then return null; end if;
  else
  select * into v_ex from public.interviews where club_id = p_club and report_match_id = p_report_match and kind <> 'meistertipp';
  if found then
    if v_ex.answered_at is not null then
      if p_force then raise exception 'Für dieses Spiel hat der Manager schon ein Interview beantwortet'; end if;
      return null;
    end if;
    if not p_force and v_ex.prio <= v_prio then return null; end if;
    delete from public.interviews where id = v_ex.id;
  elsif not p_force then
    select interview_max into v_max from public.seasons where id = v_season;
    if v_max is not null and (select count(*) from public.interviews where season_id = v_season and club_id = p_club) >= v_max then
      return null;
    end if;
  end if;
  end if;
  if p_question is not null then
    select * into v_q from public.interview_questions where id = p_question;
  else
    select * into v_q from public.interview_questions where kind = p_kind and active order by random() limit 1;
  end if;
  if v_q.id is null then return null; end if;
  v_opp := case when v_m.home_club_id = p_club then v_m.away_club_id else v_m.home_club_id end;
  v_vars := coalesce(p_vars, '{}') || public._club_vars('O', v_opp);
  insert into public.interviews (season_id, club_id, kind, prio, question_id, question, report_match_id, origin_match_id, vars)
  values (v_season, p_club, p_kind, v_prio, v_q.id, public._fill(v_q.text, v_vars), p_report_match, p_origin, v_vars)
  returning id into v_id;
  return v_id;
end $$;

-- Erzrivalen-Interviews für alle offenen Spiele einer Saison anlegen
create or replace function public._iv_seed(p_season uuid) returns void
language plpgsql security definer set search_path = public as $$
declare m record; c uuid;
begin
  -- Meistertipp zum Saisonstart (ab Saison 2), Frist: erstes eigenes Spiel
  if exists (select 1 from public.seasons where status = 'beendet' and id <> p_season)
     and not exists (select 1 from public.matchdays where season_id = p_season and evaluated_at is not null) then
    for c in select club_id from public.season_clubs where season_id = p_season loop
      perform public._iv_offer(c, public._iv_next_match(p_season, c, 0), 'meistertipp', null, '{}');
    end loop;
  end if;
  for m in select mt.* from public.matches mt join public.matchdays d on d.id = mt.matchday_id
            where d.season_id = p_season and d.evaluated_at is null and d.deadline > now()
              and public._derby_level(mt.home_club_id, mt.away_club_id) = 1
            order by d.number loop
    perform public._iv_offer(m.home_club_id, m.id, 'erzrivale', null, '{}');
    perform public._iv_offer(m.away_club_id, m.id, 'erzrivale', null, '{}');
  end loop;
end $$;

-- Interviews vor den nächsten zwei Spieltagen (nach Tabelle) und Erzrivalen nachtragen
create or replace function public._iv_upcoming(p_season uuid, p_after int) returns void
language plpgsql security definer set search_path = public as $$
declare m record; t_h record; t_a record; v_n int; v_zone int; v_lvl int; v_any boolean; v_top int; v_bottom int;
begin
  select count(*) into v_n from public.season_clubs where season_id = p_season;
  select count(*) filter (where rank <= 2) into v_top from public.league_table(p_season);
  v_zone := case when v_n >= 10 then 3 else 2 end;
  select bool_or(played > 0) into v_any from public.league_table(p_season);
  for m in select mt.* from public.matches mt join public.matchdays d on d.id = mt.matchday_id
            where d.season_id = p_season and d.evaluated_at is null and d.number between p_after + 1 and p_after + 2
            order by d.number loop
    v_lvl := public._derby_level(m.home_club_id, m.away_club_id);
    if v_lvl = 1 then
      perform public._iv_offer(m.home_club_id, m.id, 'erzrivale', null, '{}');
      perform public._iv_offer(m.away_club_id, m.id, 'erzrivale', null, '{}');
    end if;
    select * into t_h from public.league_table(p_season) t where t.club_id = m.home_club_id;
    select * into t_a from public.league_table(p_season) t where t.club_id = m.away_club_id;
    -- Spitzenspiel: genau die beiden ersten der Tabelle treffen aufeinander, frühestens nach Spieltag 5
    if coalesce(v_any, false) and p_after >= 5 and v_top = 2 and t_h.played > 0 and t_a.played > 0 and t_h.rank <= 2 and t_a.rank <= 2 then
      perform public._iv_offer(m.home_club_id, m.id, 'spitzenspiel', null, '{}');
      perform public._iv_offer(m.away_club_id, m.id, 'spitzenspiel', null, '{}');
    end if;
    if v_lvl = 2 then
      perform public._iv_offer(m.home_club_id, m.id, 'derby', null, '{}');
      perform public._iv_offer(m.away_club_id, m.id, 'derby', null, '{}');
    end if;
    select count(*) into v_bottom from public.league_table(p_season) where rank > v_n - v_zone;
    if coalesce(v_any, false) and p_after >= 5 and v_n >= 6 and v_bottom <= v_zone and t_h.played > 0 and t_a.played > 0
       and t_h.rank > v_n - v_zone and t_a.rank > v_n - v_zone then
      perform public._iv_offer(m.home_club_id, m.id, 'keller', null, '{}');
      perform public._iv_offer(m.away_club_id, m.id, 'keller', null, '{}');
    end if;
  end loop;
end $$;

-- Nach der Auswertung eines Spieltags: neue Interviews anlegen
create or replace function public._iv_create(p_matchday uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_md record; m record; c uuid; o uuid; v_own int; v_opp int; v_d int; v_s int; v_kind text;
        v_vars jsonb; v_min int; v_cnt int; v_rest int; r record;
begin
  select * into v_md from public.matchdays where id = p_matchday;
  -- nach dem Spiel
  for m in select * from public.matches where matchday_id = p_matchday and home_goals is not null loop
    foreach c in array array[m.home_club_id, m.away_club_id] loop
      o := case when c = m.home_club_id then m.away_club_id else m.home_club_id end;
      v_own := case when c = m.home_club_id then m.home_goals else m.away_goals end;
      v_opp := case when c = m.home_club_id then m.away_goals else m.home_goals end;
      v_d := v_own - v_opp; v_kind := null;
      v_vars := public._club_vars('Y', o) || jsonb_build_object('E', format('%s:%s', v_own, v_opp), 'T', v_own + v_opp);
      if v_d >= 4 then v_kind := 'sieg_hoch';
      elsif v_d <= -4 then v_kind := 'niederlage_hoch';
      else
        v_s := public._win_streak(v_md.season_id, c);
        if v_s in (3, 5, 8) then v_kind := 'siegesserie'; v_vars := v_vars || jsonb_build_object('N', v_s);
        else
          v_s := public._loss_streak(v_md.season_id, c);
          if v_s in (3, 5, 8) then v_kind := 'niederlagenserie'; v_vars := v_vars || jsonb_build_object('N', v_s);
          elsif v_own + v_opp >= 8 then v_kind := 'torreich';
          end if;
        end if;
      end if;
      if v_kind is not null then
        perform public._iv_offer(c, public._iv_next_match(v_md.season_id, c, v_md.number), v_kind, m.id, v_vars);
      end if;
    end loop;
  end loop;
  -- Neulinge nach dem 3. Spieltag (ab Saison 2)
  if v_md.number = 3 and exists (select 1 from public.seasons where status = 'beendet' and id <> v_md.season_id) then
    for c in select sc.club_id from public.season_clubs sc where sc.season_id = v_md.season_id
              and not exists (select 1 from public.season_clubs x join public.seasons s on s.id = x.season_id
                               where x.club_id = sc.club_id and x.season_id <> v_md.season_id and s.status = 'beendet') loop
      perform public._iv_offer(c, public._iv_next_match(v_md.season_id, c, v_md.number), 'neuling', null, '{}');
    end loop;
  end if;
  -- vor den nächsten Spielen
  perform public._iv_upcoming(v_md.season_id, v_md.number);
  -- Mindestzahl: gegen Saisonende allgemeine Fragen
  select interview_min into v_min from public.seasons where id = v_md.season_id;
  if v_min is not null then
    for r in select sc.club_id from public.season_clubs sc where sc.season_id = v_md.season_id loop
      select count(*) into v_cnt from public.interviews where season_id = v_md.season_id and club_id = r.club_id;
      select count(*) into v_rest from public.matches mt join public.matchdays d on d.id = mt.matchday_id
       where d.season_id = v_md.season_id and d.evaluated_at is null and r.club_id in (mt.home_club_id, mt.away_club_id);
      if v_cnt < v_min and v_rest > 0 and v_rest <= v_min - v_cnt + 1 then
        perform public._iv_offer(r.club_id, public._iv_next_match(v_md.season_id, r.club_id, v_md.number), 'fazit', null, '{}');
      end if;
    end loop;
  end if;
end $$;

-- Ergebnis aus Sicht der Antwort bewerten
create or replace function public._iv_outcome(p_typ text, p_own int, p_opp int, p_pown int, p_popp int) returns text
language sql immutable as $$
  select case p_typ
    when 'sieg_hoch'  then case when p_own - p_opp >= 4 then 'treffer' when p_own > p_opp then 'tendenz' else 'daneben' end
    when 'sieg_klar'  then case when p_own - p_opp between 2 and 3 then 'treffer' when p_own > p_opp then 'tendenz' else 'daneben' end
    when 'sieg_knapp' then case when p_own - p_opp = 1 then 'treffer' when p_own > p_opp then 'tendenz' else 'daneben' end
    when 'exakt'      then case when p_own = p_pown and p_opp = p_popp then 'exakt' when p_own > p_opp then 'tendenz' else 'daneben' end
    when 'remis'      then case when p_own = p_opp then 'treffer' when p_own > p_opp then 'besser' else 'daneben' end
    when 'niederlage' then case when p_own < p_opp then 'treffer' when p_own = p_opp then 'besser' else 'ueberraschung' end
    else case when p_own > p_opp then 's' when p_own = p_opp then 'u' else 'n' end end;
$$;

create or replace function public._iv_pick(p_grp text, p_typ text, p_part text, p_outcome text, p_seed int) returns text
language plpgsql stable security definer set search_path = public as $$
declare v text; k record;
begin
  for k in select * from (values (p_typ, p_outcome, 1), ('*', p_outcome, 2), (p_typ, '*', 3), ('*', '*', 4)) as x(t, o, n) order by n loop
    select text into v from public.interview_texts
     where grp = p_grp and part = p_part and typ = k.t and outcome = k.o
     order by id offset (p_seed % greatest(1, (select count(*) from public.interview_texts
                                               where grp = p_grp and part = p_part and typ = k.t and outcome = k.o))::int) limit 1;
    if v is not null then return v; end if;
  end loop;
  return null;
end $$;

-- Bei der Auswertung: beantwortete Interviews in die Spielberichte schreiben
create or replace function public._iv_report(p_matchday uuid) returns void
language plpgsql security definer set search_path = public as $$
declare i record; m record; v_own int; v_opp int; v_out text; v_grp text; v_vars jsonb; v_intro text; v_tail text;
        v_txt text; v_seed int; v_rank int; v_name text;
begin
  for i in select iv.* from public.interviews iv join public.matches mm on mm.id = iv.report_match_id
            where mm.matchday_id = p_matchday and iv.answered_at is not null and not iv.reported
            order by iv.prio, iv.id loop
    select * into m from public.matches where id = i.report_match_id;
    -- Abgabe versäumt: der Trainer war „erkrankt“, das Interview gilt als nicht gegeben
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
    select p.display_name into v_name from public.clubs c join public.profiles p on p.user_id = c.manager_id where c.id = i.club_id;
    v_vars := i.vars || public._club_vars('X', i.club_id) || jsonb_build_object(
      'TR', coalesce(v_name, 'der Trainer'), 'A', i.answer_text, 'Q', i.question, 'PR', v_rank,
      'R', format('%s:%s', v_own, v_opp));
    v_seed := abs(hashtext(i.id::text));
    v_intro := public._iv_pick(v_grp, i.answer_typ, 'intro', '*', v_seed);
    v_tail := public._iv_pick(v_grp, i.answer_typ, 'tail', v_out, v_seed / 3);
    v_txt := btrim(coalesce(public._fill(v_intro, v_vars), '') || ' ' || coalesce(public._fill(v_tail, v_vars), ''));
    if v_txt <> '' then
      update public.match_reports set body = body || ' ' || v_txt where match_id = i.report_match_id;
    end if;
    update public.interviews set reported = true where id = i.id;
  end loop;
end $$;

-- Auswertungs-Trigger: Berichte, Interviews, Aufräumen
create or replace function public._trg_reports()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public._generate_reports(new.id);
  perform public._iv_report(new.id);
  perform public._iv_create(new.id);
  perform public._cleanup_news(new.id);
  return null;
end $$;

-- Derbys geändert: Erzrivalen-Interviews der laufenden Saison nachtragen
create or replace function public._trg_derby_iv() returns trigger
language plpgsql security definer set search_path = public as $$
declare s uuid;
begin
  for s in select id from public.seasons where status = 'laufend' loop
    perform public._iv_seed(s);
  end loop;
  return null;
end $$;
drop trigger if exists derby_iv on public.club_derbies;
create trigger derby_iv after insert or update on public.club_derbies for each statement execute function public._trg_derby_iv();

-- ---------- Saisonstart: Interview-Prämie der Vorsaison auszahlen, Erzrivalen-Interviews anlegen ----------
create or replace function public._iv_payout(p_prev uuid, p_season uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_b int[]; v_name text; r record; v_pct numeric; v_amt int; v_stufe int;
begin
  select interview_bonus, name into v_b, v_name from public.seasons where id = p_prev;
  if v_b is null or cardinality(v_b) <> 4 then return; end if;
  for r in select sc.club_id,
                  (select count(*) from public.interviews i where i.season_id = p_prev and i.club_id = sc.club_id) as n,
                  (select count(*) from public.interviews i where i.season_id = p_prev and i.club_id = sc.club_id and i.answered_at is not null) as a
             from public.season_clubs sc where sc.season_id = p_season loop
    continue when r.n = 0;
    v_pct := r.a * 100.0 / r.n;
    v_stufe := case when v_pct >= 100 then 100 when v_pct >= 75 then 75 when v_pct >= 50 then 50 when v_pct >= 25 then 25 else 0 end;
    v_amt := case v_stufe when 100 then v_b[1] when 75 then v_b[2] when 50 then v_b[3] when 25 then v_b[4] else 0 end;
    if v_amt > 0 then
      insert into public.budget_ledger (season_id, club_id, kind, amount, reason, created_by)
      values (p_season, r.club_id, 'bonus', v_amt,
              format('Interview-Prämie %s: %s von %s Interviews beantwortet (Stufe %s %%)', v_name, r.a, r.n, v_stufe), auth.uid());
    end if;
  end loop;
end $$;

do $$
declare d text; s text := E'  update public.seasons set status = ''laufend''';
        add text := E'  -- Interviews: Prämie der Vorsaison, Erzrivalen-Interviews\n  if p_previous_season is not null then perform public._iv_payout(p_previous_season, p_season); end if;\n';
        s2 text; add2 text := E'  perform public._iv_seed(p_season);\n';
begin
  d := replace(pg_get_functiondef('public.admin_start_season(uuid,uuid,integer[])'::regprocedure), E'\r\n', E'\n');
  if position('_iv_payout' in d) > 0 then return; end if;
  if position(s in d) = 0 then raise exception 'admin_start_season: Stelle nicht gefunden'; end if;
  d := replace(d, s, add || s);
  -- nach dem Statuswechsel Erzrivalen anlegen: direkt vor dem letzten "end"
  s2 := substring(d from E'update public\\.seasons set status = ''laufend''[^;]*;\n');
  d := replace(d, s2, s2 || add2);
  execute d;
end $$;

-- Interview-Regeln einer Saison (vor dem Start)
create or replace function public.admin_set_interview_rules(p_season uuid, p_min int, p_max int, p_bonus int[])
returns void language plpgsql security definer set search_path = public as $$
declare v_status text; i int;
begin
  perform public._require_admin();
  select status into v_status from public.seasons where id = p_season;
  if v_status is null then raise exception 'Saison nicht gefunden'; end if;
  if v_status <> 'planung' then raise exception 'Die Interview-Regeln legst du vor dem Saisonstart fest'; end if;
  if p_min is not null and p_min < 0 or p_max is not null and p_max < 0 then raise exception 'Bitte keine negativen Zahlen'; end if;
  if p_min is not null and p_max is not null and p_min > p_max then raise exception 'Die Mindestzahl darf nicht größer als die Höchstzahl sein'; end if;
  if p_bonus is not null then
    if cardinality(p_bonus) <> 4 or exists (select 1 from unnest(p_bonus) b where b is null or b not between 0 and 10) then
      raise exception 'Prämien: vier Werte von 0 bis 10';
    end if;
    for i in 2..4 loop
      if p_bonus[i] > p_bonus[i - 1] then raise exception 'Eine niedrigere Stufe darf keine höhere Prämie bekommen'; end if;
    end loop;
  end if;
  update public.seasons set interview_min = p_min, interview_max = p_max, interview_bonus = p_bonus where id = p_season;
  perform public._log('interview_regeln', 'Interview-Regeln festgelegt', null,
    jsonb_build_object('season', p_season, 'min', p_min, 'max', p_max, 'bonus', p_bonus));
end $$;

-- ---------- Für Spieler ----------
create or replace function public.my_interviews(p_club uuid)
returns table (id bigint, kind text, question text, answers jsonb, answer_id bigint, pred_own int, pred_opp int,
               deadline timestamptz, matchday int, opponent text, editable boolean, tip_club uuid)
language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from public.clubs where clubs.id = p_club and (manager_id = auth.uid() or public.is_admin())) then
    raise exception 'Kein Zugriff auf diesen Verein';
  end if;
  return query
    select i.id, i.kind, i.question,
           case when i.kind = 'meistertipp' then
             (select jsonb_agg(jsonb_build_object('id', c.id, 'text', case when c.id = i.club_id then 'Wir, natürlich!' else c.name end, 'typ', 'verein')
                               order by (c.id = i.club_id) desc, c.name)
                from public.season_clubs sc join public.clubs c on c.id = sc.club_id where sc.season_id = i.season_id)
           else coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'text', a.text, 'typ', a.typ) order by a.sort, a.id)
                       from public.interview_answers a where a.question_id = i.question_id), '[]') end,
           i.answer_id, i.pred_own, i.pred_opp, d.deadline, d.number,
           (select c.name from public.clubs c where c.id = case when m.home_club_id = i.club_id then m.away_club_id else m.home_club_id end),
           d.evaluated_at is null and d.deadline > now(), i.tip_club
      from public.interviews i
      join public.matches m on m.id = i.report_match_id
      join public.matchdays d on d.id = m.matchday_id
     where i.club_id = p_club and d.evaluated_at is null
       and exists (select 1 from public.seasons se where se.id = i.season_id and se.status = 'laufend')
     order by d.number, i.id;
end $$;

create or replace function public.answer_interview(p_id bigint, p_answer bigint, p_own int default null, p_opp int default null)
returns void language plpgsql security definer set search_path = public as $$
declare i record; a record; v_md record; v_txt text;
begin
  select * into i from public.interviews where id = p_id;
  if not found then raise exception 'Interview nicht gefunden'; end if;
  if not exists (select 1 from public.clubs where id = i.club_id and (manager_id = auth.uid() or public.is_admin())) then
    raise exception 'Kein Zugriff auf diesen Verein';
  end if;
  select d.* into v_md from public.matches m join public.matchdays d on d.id = m.matchday_id where m.id = i.report_match_id;
  if v_md.evaluated_at is not null or v_md.deadline <= now() then raise exception 'Die Frist für dieses Interview ist abgelaufen'; end if;
  if i.kind = 'meistertipp' then raise exception 'Den Meistertipp gibst du mit der Vereinsauswahl ab'; end if;
  select * into a from public.interview_answers where id = p_answer and question_id = i.question_id;
  if not found then raise exception 'Bitte eine der vorgegebenen Antworten wählen'; end if;
  v_txt := a.text;
  if a.typ = 'exakt' then
    if p_own is null or p_opp is null or p_own < 0 or p_opp < 0 or p_own > 99 or p_opp > 99 then
      raise exception 'Bitte ein Ergebnis eintragen';
    end if;
    if p_own <= p_opp then raise exception 'Bei dieser Antwort muss dein Verein gewinnen'; end if;
    v_txt := replace(v_txt, '{S}', format('%s:%s', p_own, p_opp));
  else
    p_own := null; p_opp := null;
  end if;
  update public.interviews set answer_id = a.id, answer_text = v_txt, answer_typ = a.typ,
         pred_own = p_own, pred_opp = p_opp, answered_at = now()
   where id = p_id;
end $$;

create or replace function public.answer_meistertipp(p_id bigint, p_club uuid)
returns void language plpgsql security definer set search_path = public as $$
declare i record; v_md record;
begin
  select * into i from public.interviews where id = p_id and kind = 'meistertipp';
  if not found then raise exception 'Tipp nicht gefunden'; end if;
  if not exists (select 1 from public.clubs where id = i.club_id and (manager_id = auth.uid() or public.is_admin())) then
    raise exception 'Kein Zugriff auf diesen Verein';
  end if;
  select d.* into v_md from public.matches m join public.matchdays d on d.id = m.matchday_id where m.id = i.report_match_id;
  if v_md.evaluated_at is not null or v_md.deadline <= now() then raise exception 'Die Frist für den Meistertipp ist abgelaufen'; end if;
  if not exists (select 1 from public.season_clubs where season_id = i.season_id and club_id = p_club) then
    raise exception 'Dieser Verein spielt nicht mit';
  end if;
  update public.interviews set tip_club = p_club, answer_text = (select name from public.clubs where id = p_club), answered_at = now()
   where id = p_id;
end $$;

-- Ergebnis des Meistertipps: erst nach der Auswertung von Spieltag 1, nur die Verteilung
create or replace function public.meistertipp_result(p_season uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_n int; v_bars jsonb; v_top record; v_second record; v_third record; v_self int; v_h text; v_b text; v_vars jsonb; v_teams int;
begin
  if auth.uid() is null then return null; end if;
  if not exists (select 1 from public.matchdays where season_id = p_season and number = 1 and evaluated_at is not null) then return null; end if;
  select count(*) into v_n from public.interviews where season_id = p_season and kind = 'meistertipp' and answered_at is not null;
  if v_n = 0 then return null; end if;
  select count(*) into v_teams from public.season_clubs where season_id = p_season;
  select count(*) into v_self from public.interviews where season_id = p_season and kind = 'meistertipp' and answered_at is not null and tip_club = club_id;
  select jsonb_agg(jsonb_build_object('club_id', tip_club, 'name', c.name, 'votes', n) order by n desc, c.name) into v_bars
    from (select tip_club, count(*) as n from public.interviews where season_id = p_season and kind = 'meistertipp' and answered_at is not null group by tip_club) x
    join public.clubs c on c.id = x.tip_club;
  select (v_bars -> 0 ->> 'club_id')::uuid as id, (v_bars -> 0 ->> 'votes')::int as n into v_top;
  select (v_bars -> 1 ->> 'club_id')::uuid as id, coalesce((v_bars -> 1 ->> 'votes')::int, 0) as n into v_second;
  select (v_bars -> 2 ->> 'club_id')::uuid as id, coalesce((v_bars -> 2 ->> 'votes')::int, 0) as n into v_third;
  v_vars := public._club_vars('X', v_top.id) || jsonb_build_object('K', v_top.n, 'N', v_n);
  if v_second.id is not null then v_vars := v_vars || public._club_vars('Y', v_second.id); end if;
  if v_third.id is not null then v_vars := v_vars || public._club_vars('Z', v_third.id); end if;
  if v_n >= 3 and v_self = v_n then
    v_h := 'Jeder glaubt an sich'; v_b := 'Alle Trainer sehen den Titel am Ende bei sich selbst. Die Saison dürfte spannend werden.';
  elsif v_top.n * 2 >= v_n and v_top.n > v_second.n then
    v_h := 'Die Liga hat einen Favoriten'; v_b := '{K} von {N} Trainern tippen auf {Xa}. Der Druck liegt damit klar bei {Xd}.';
  elsif v_second.id is not null and v_top.n >= 2 and v_second.n >= 2 and (v_top.n + v_second.n) * 10 >= v_n * 7 and v_third.n < v_second.n then
    v_h := 'Zweikampf um die Meisterschaft erwartet'; v_b := 'Die meisten Trainer sehen den Titel bei {Xd} oder {Yd}.';
  elsif v_third.id is not null and v_third.n >= 2 and (v_top.n + v_second.n + v_third.n) * 4 >= v_n * 3 then
    v_h := 'Dreikampf um die Schale erwartet'; v_b := '{X}, {Y} und {Z} gelten bei den Trainern als heißeste Titelkandidaten.';
  else
    v_h := 'Die Liga gilt als völlig offen'; v_b := 'Die Tipps der Trainer verteilen sich, einen klaren Favoriten gibt es nicht.';
  end if;
  return jsonb_build_object('headline', public._fill(v_h, v_vars), 'body', public._fill(v_b, v_vars), 'tips', v_n, 'bars', v_bars);
end $$;

-- Saisonende: Auflösung des Meistertipps im Meisterbericht
create or replace function public._iv_meistertipp_end(p_season uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_n int; v_k int; v_names text; v_champ text; v_txt text;
begin
  select count(*) into v_n from public.interviews where season_id = p_season and kind = 'meistertipp' and answered_at is not null;
  if v_n = 0 then return; end if;
  select string_agg(c.name, ' und ' order by c.name) into v_champ
    from public.league_table(p_season) t join public.clubs c on c.id = t.club_id where t.rank = 1;
  select count(*), string_agg(p.display_name, ', ' order by p.display_name)
    into v_k, v_names
    from public.interviews i join public.clubs c on c.id = i.club_id join public.profiles p on p.user_id = c.manager_id
   where i.season_id = p_season and i.kind = 'meistertipp' and i.answered_at is not null
     and i.tip_club in (select club_id from public.league_table(p_season) where rank = 1);
  v_txt := case when v_k = 0 then format('Vor der Saison hatte übrigens kein einziger Trainer auf %s getippt.', v_champ)
                when v_k = 1 then format('Vor der Saison hatte es übrigens nur %s geahnt.', v_names)
                when v_k <= 3 then format('Vor der Saison hatten es übrigens %s geahnt.', regexp_replace(v_names, ', ([^,]*)$', ' und \1'))
                else format('Vor der Saison hatten %s von %s Trainern auf %s getippt.', v_k, v_n, v_champ) end;
  update public.season_reports set body = body || E'\n\n' || v_txt where season_id = p_season;
end $$;

create or replace function public._trg_season_report()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public._generate_season_report(new.id);
  perform public._iv_meistertipp_end(new.id);
  return null;
end $$;

-- ---------- Für den Admin ----------
create or replace function public.admin_interviews(p_season uuid)
returns table (id bigint, club_id uuid, club text, kind text, question text, answer text, matchday int, deadline timestamptz,
               status text)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public._require_admin();
  return query
    select i.id, i.club_id, c.name, i.kind, i.question, i.answer_text, d.number, d.deadline,
           case when i.reported and i.answered_at is not null then (case when i.kind = 'meistertipp' then 'abgegeben' else 'im Bericht' end)
                when i.answered_at is not null then 'beantwortet'
                when d.evaluated_at is not null or d.deadline <= now() then 'nicht beantwortet' else 'offen' end
      from public.interviews i
      join public.clubs c on c.id = i.club_id
      join public.matches m on m.id = i.report_match_id
      join public.matchdays d on d.id = m.matchday_id
     where i.season_id = p_season
     order by d.number desc, c.name;
end $$;

create or replace function public.admin_interview_assign(p_club uuid, p_question bigint, p_custom text default null, p_answers text[] default null)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_season uuid; v_q bigint; v_kind text; v_id bigint; i int; v_after int;
begin
  perform public._require_admin();
  select sc.season_id into v_season from public.season_clubs sc join public.seasons s on s.id = sc.season_id
   where sc.club_id = p_club and s.status = 'laufend';
  if v_season is null then raise exception 'Der Verein spielt in keiner laufenden Saison'; end if;
  if p_custom is not null and btrim(p_custom) <> '' then
    if p_answers is null or cardinality(array_remove(p_answers, '')) not between 2 and 10 then
      raise exception 'Bitte 2 bis 10 Antworten angeben';
    end if;
    insert into public.interview_questions (kind, text, active) values ('admin', btrim(p_custom), false) returning id into v_q;
    for i in 1..cardinality(p_answers) loop
      if btrim(p_answers[i]) <> '' then
        insert into public.interview_answers (question_id, text, typ, sort) values (v_q, btrim(p_answers[i]), 'eigen', i);
      end if;
    end loop;
    v_kind := 'admin';
  else
    select id, kind into v_q, v_kind from public.interview_questions where id = p_question;
    if v_q is null then raise exception 'Frage nicht gefunden'; end if;
  end if;
  select coalesce(max(d.number), 0) into v_after from public.matchdays d where d.season_id = v_season and d.evaluated_at is not null;
  v_id := public._iv_offer(p_club, public._iv_next_match(v_season, p_club, v_after), v_kind, null, '{}', v_q, true);
  if v_id is null then raise exception 'Für diesen Verein gibt es kein offenes Spiel mehr'; end if;
  -- Harry fragt im Auftrag: Kategorie bleibt für die Berichtssätze erhalten, Vorrang wie Admin
  update public.interviews set prio = 0 where id = v_id;
  perform public._log('interview_angesetzt', format('Harry Hirsch befragt %s', (select name from public.clubs where id = p_club)), null,
                      jsonb_build_object('interview', v_id));
  return v_id;
end $$;

create or replace function public.admin_interview_catalog()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public._require_admin();
  return jsonb_build_object(
    'questions', coalesce((select jsonb_agg(to_jsonb(q) order by q.kind, q.sort, q.id) from public.interview_questions q where q.kind <> 'admin'), '[]'),
    'answers', coalesce((select jsonb_agg(to_jsonb(a) order by a.question_id, a.sort, a.id) from public.interview_answers a
                          join public.interview_questions q on q.id = a.question_id where q.kind <> 'admin'), '[]'),
    'texts', coalesce((select jsonb_agg(to_jsonb(t) order by t.grp, t.part desc, t.typ, t.outcome, t.id) from public.interview_texts t), '[]'));
end $$;

create or replace function public.admin_iv_save_question(p_id bigint, p_kind text, p_text text, p_active boolean)
returns bigint language plpgsql security definer set search_path = public as $$
declare v bigint;
begin
  perform public._require_admin();
  if p_kind not in ('erzrivale','spitzenspiel','derby','keller','sieg_hoch','niederlage_hoch','torreich','siegesserie','niederlagenserie','neuling','fazit','meistertipp') then
    raise exception 'Unbekannter Anlass';
  end if;
  if p_id is null then
    insert into public.interview_questions (kind, text, active) values (p_kind, btrim(p_text), coalesce(p_active, true)) returning id into v;
  else
    update public.interview_questions set text = btrim(p_text), active = coalesce(p_active, true) where id = p_id returning id into v;
  end if;
  return v;
end $$;

create or replace function public.admin_iv_save_answer(p_id bigint, p_question bigint, p_text text, p_typ text)
returns bigint language plpgsql security definer set search_path = public as $$
declare v bigint;
begin
  perform public._require_admin();
  if coalesce(btrim(p_typ), '') = '' then raise exception 'Bitte einen Typ wählen'; end if;
  if p_typ = 'exakt' and position('{S}' in p_text) = 0 then raise exception 'Antworten vom Typ „exakt“ brauchen den Platzhalter {S} für das Ergebnis'; end if;
  if p_id is null then
    insert into public.interview_answers (question_id, text, typ, sort)
    values (p_question, btrim(p_text), p_typ, (select coalesce(max(sort), 0) + 1 from public.interview_answers where question_id = p_question))
    returning id into v;
  else
    update public.interview_answers set text = btrim(p_text), typ = p_typ where id = p_id returning id into v;
  end if;
  return v;
end $$;

create or replace function public.admin_iv_delete_answer(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public._require_admin();
  if exists (select 1 from public.interviews where answer_id = p_id and not reported) then
    raise exception 'Diese Antwort ist in einem offenen Interview gewählt und kann gerade nicht gelöscht werden';
  end if;
  delete from public.interview_answers where id = p_id;
end $$;

create or replace function public.admin_iv_save_text(p_id bigint, p_grp text, p_typ text, p_outcome text, p_part text, p_text text)
returns bigint language plpgsql security definer set search_path = public as $$
declare v bigint;
begin
  perform public._require_admin();
  if p_part not in ('intro', 'tail') then raise exception 'Unbekannter Teil'; end if;
  if p_id is null then
    insert into public.interview_texts (grp, typ, outcome, part, text)
    values (p_grp, coalesce(nullif(btrim(p_typ), ''), '*'), case when p_part = 'intro' then '*' else coalesce(nullif(btrim(p_outcome), ''), '*') end, p_part, btrim(p_text))
    returning id into v;
  else
    update public.interview_texts set typ = coalesce(nullif(btrim(p_typ), ''), '*'),
           outcome = case when p_part = 'intro' then '*' else coalesce(nullif(btrim(p_outcome), ''), '*') end,
           part = p_part, text = btrim(p_text)
     where id = p_id returning id into v;
  end if;
  return v;
end $$;

create or replace function public.admin_iv_delete_text(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public._require_admin();
  delete from public.interview_texts where id = p_id;
end $$;

-- ---------- Startkatalog ----------
do $$
declare q bigint; k text; v_pre text[][] := array[
  ['Wir gewinnen haushoch.', 'sieg_hoch'], ['Wir gewinnen klar.', 'sieg_klar'], ['Das wird ein knapper Sieg.', 'sieg_knapp'],
  ['Wir gewinnen {S}.', 'exakt'], ['Ein Punkt wäre schon in Ordnung.', 'remis'], ['Wir sind krasser Außenseiter.', 'niederlage'],
  ['Lassen Sie sich überraschen.', 'offen'], ['Kein Kommentar.', 'neutral']];
  i int;
begin
  if exists (select 1 from public.interview_questions) then return; end if;
  foreach k in array array['erzrivale', 'spitzenspiel', 'derby', 'keller'] loop
    insert into public.interview_questions (kind, text) values (k, case k
      when 'erzrivale' then 'Derbyzeit gegen {O}! Wie geht das Duell aus?'
      when 'spitzenspiel' then 'Gipfeltreffen gegen {O}. Wie geht das Topspiel aus?'
      when 'derby' then 'Das Nachbarschaftsduell gegen {O} steht an. Ihr Tipp?'
      else 'Kellerduell gegen {O}. Was erwarten Sie?' end) returning id into q;
    for i in 1..8 loop
      insert into public.interview_answers (question_id, text, typ, sort) values (q, v_pre[i][1], v_pre[i][2], i);
    end loop;
  end loop;

  insert into public.interview_questions (kind, text) values ('sieg_hoch', 'Was für ein Ausrufezeichen! Was sagen Sie zum {E} gegen {Y}?') returning id into q;
  insert into public.interview_answers (question_id, text, typ, sort) values
    (q, 'Genau so haben wir uns das vorgestellt.', 'zufrieden', 1), (q, 'Wir sind noch lange nicht satt.', 'hungrig', 2),
    (q, 'Ein Sonderlob an die ganze Mannschaft.', 'zufrieden', 3), (q, 'Der Gegner tut mir fast ein bisschen leid.', 'frech', 4),
    (q, 'Jetzt bloß nicht abheben.', 'demut', 5), (q, 'Kein Kommentar.', 'neutral', 6);
  insert into public.interview_questions (kind, text) values ('niederlage_hoch', 'Eine bittere Klatsche. Wie erklären Sie das {E} gegen {Y}?') returning id into q;
  insert into public.interview_answers (question_id, text, typ, sort) values
    (q, 'Wir fordern Wiedergutmachung.', 'kampf', 1), (q, 'Mund abputzen, weitermachen.', 'gelassen', 2),
    (q, 'Das war ein gebrauchter Tag.', 'gelassen', 3), (q, 'Ich nehme das auf meine Kappe.', 'schuld', 4),
    (q, 'Abgerechnet wird am Saisonende.', 'gelassen', 5), (q, 'Wir haben bewusst Kräfte gespart.', 'ausrede', 6),
    (q, 'Kein Kommentar.', 'neutral', 7);
  insert into public.interview_questions (kind, text) values ('torreich', '{T} Tore gegen {Y}, ein echtes Spektakel. Ihr Fazit?') returning id into q;
  insert into public.interview_answers (question_id, text, typ, sort) values
    (q, 'Beste Werbung für die Chancenliga.', 'spass', 1), (q, 'Hinten müssen wir dichter werden.', 'defensiv', 2),
    (q, 'Die Zuschauer hatten ihren Spaß.', 'spass', 3), (q, 'Das war nichts für schwache Nerven.', 'spass', 4),
    (q, 'So macht Fußball Spaß.', 'spass', 5), (q, 'Kein Kommentar.', 'neutral', 6);
  insert into public.interview_questions (kind, text) values ('siegesserie', '{N} Siege in Folge, was ist das Geheimnis?') returning id into q;
  insert into public.interview_answers (question_id, text, typ, sort) values
    (q, 'Harte Arbeit, sonst nichts.', 'stolz', 1), (q, 'Die Mannschaft ist eine echte Einheit.', 'stolz', 2),
    (q, 'Wir denken nur von Spiel zu Spiel.', 'demut', 3), (q, 'Wir sind noch lange nicht am Ziel.', 'hungrig', 4),
    (q, 'Ein bisschen Glück gehört auch dazu.', 'demut', 5), (q, 'Kein Kommentar.', 'neutral', 6);
  insert into public.interview_questions (kind, text) values ('niederlagenserie', '{N} Niederlagen in Folge. Wackelt Ihr Stuhl?') returning id into q;
  insert into public.interview_answers (question_id, text, typ, sort) values
    (q, 'Nein, wir kommen da gemeinsam raus.', 'kampf', 1), (q, 'Die Wende kommt, ganz sicher.', 'kampf', 2),
    (q, 'Jetzt heißt es Ärmel hochkrempeln.', 'kampf', 3), (q, 'Ich habe das volle Vertrauen des Präsidiums.', 'vertrauen', 4),
    (q, 'Mir fällt dazu nichts mehr ein.', 'ratlos', 5), (q, 'Kein Kommentar.', 'neutral', 6);
  insert into public.interview_questions (kind, text) values ('neuling', 'Wie kommen Sie als Neuling in der Liga zurecht?') returning id into q;
  insert into public.interview_answers (question_id, text, typ, sort) values
    (q, 'Läuft alles nach Plan.', 'zufrieden', 1), (q, 'Besser als erwartet.', 'zufrieden', 2),
    (q, 'Wir brauchen noch etwas Zeit.', 'geduld', 3), (q, 'Die Liga ist härter als gedacht.', 'geduld', 4),
    (q, 'Wir wollen hier mehr als nur mitspielen.', 'hungrig', 5), (q, 'Kein Kommentar.', 'neutral', 6);
  insert into public.interview_questions (kind, text) values ('meistertipp', 'Vor dem Saisonstart: Wer wird Meister?');
  insert into public.interview_questions (kind, text) values ('fazit', 'Wie zufrieden sind Sie mit der bisherigen Saison?') returning id into q;
  insert into public.interview_answers (question_id, text, typ, sort) values
    (q, 'Rundum zufrieden.', 'zufrieden', 1), (q, 'Wir liegen voll im Soll.', 'zufrieden', 2),
    (q, 'Da ist noch Luft nach oben.', 'geduld', 3), (q, 'Jetzt greifen wir erst richtig an.', 'hungrig', 4),
    (q, 'Abgerechnet wird zum Schluss.', 'gelassen', 5), (q, 'Kein Kommentar.', 'neutral', 6);

  insert into public.interview_texts (grp, typ, outcome, part, text) values
  -- vor dem Spiel
  ('pre', '*', '*', 'intro', '{TR}, Trainer {Xg}, hatte vor dem Spiel angekündigt: „{A}“'),
  ('pre', '*', '*', 'intro', 'Vor dem Anpfiff hatte {TR}, Trainer {Xg}, dem Kurier gesagt: „{A}“'),
  ('pre', '*', '*', 'intro', '„{A}“, hatte {TR}, Trainer {Xg}, noch vor dem Spiel getönt.'),
  ('pre', 'neutral', '*', 'intro', '{TR}, Trainer {Xg}, wollte sich vor dem Spiel nicht in die Karten schauen lassen.'),
  ('pre', 'neutral', '*', 'intro', 'Vor dem Spiel gab sich {TR}, Trainer {Xg}, noch wortkarg.'),
  ('pre', '*', 'treffer', 'tail', 'Und genau so kam es.'),
  ('pre', '*', 'treffer', 'tail', 'Gesagt, getan.'),
  ('pre', '*', 'exakt', 'tail', 'Auf das Tor genau getroffen, Respekt!'),
  ('pre', '*', 'exakt', 'tail', 'Volltreffer: Das Ergebnis stimmte exakt.'),
  ('pre', '*', 'tendenz', 'tail', 'Gewonnen wurde zwar, aber anders als angekündigt.'),
  ('pre', '*', 'tendenz', 'tail', 'Der Sieg kam, nur nicht ganz so wie vorhergesagt.'),
  ('pre', '*', 'besser', 'tail', 'Es kam sogar besser als erwartet.'),
  ('pre', '*', 'ueberraschung', 'tail', 'Von wegen Außenseiter!'),
  ('pre', '*', 'daneben', 'tail', 'Es kam anders.'),
  ('pre', '*', 'daneben', 'tail', 'Daraus wurde nichts.'),
  ('pre', '*', 'daneben', 'tail', 'Das ging gründlich daneben.'),
  ('pre', 'offen', 's', 'tail', 'Die Überraschung ist gelungen.'),
  ('pre', 'offen', 'u', 'tail', 'Überraschend war am Ende vor allem die Punkteteilung.'),
  ('pre', 'offen', 'n', 'tail', 'Die Überraschung blieb aus.'),
  ('pre', 'neutral', 's', 'tail', 'Am Ende sprach das Ergebnis für sich.'),
  ('pre', 'neutral', 'u', 'tail', 'Am Ende stand ein Punkt.'),
  ('pre', 'neutral', 'n', 'tail', 'Zu erzählen gab es danach wohl auch nicht viel.'),
  -- hoher Sieg
  ('sieg_hoch', '*', '*', 'intro', 'Nach dem Kantersieg gegen {Y} hatte {TR}, Trainer {Xg}, gesagt: „{A}“'),
  ('sieg_hoch', 'neutral', '*', 'intro', 'Nach dem Kantersieg gegen {Y} hielt sich {TR}, Trainer {Xg}, bedeckt.'),
  ('sieg_hoch', '*', 's', 'tail', 'Und es ging genauso weiter.'),
  ('sieg_hoch', '*', 'u', 'tail', 'Diesmal reichte es nur zu einem Punkt.'),
  ('sieg_hoch', '*', 'n', 'tail', 'Diesmal folgte die Ernüchterung.'),
  ('sieg_hoch', 'hungrig', 'n', 'tail', 'Satt waren dann wohl doch andere.'),
  ('sieg_hoch', 'demut', 'n', 'tail', 'Die Warnung vor dem Abheben war berechtigt.'),
  -- hohe Niederlage
  ('niederlage_hoch', '*', '*', 'intro', 'Nach der Klatsche gegen {Y} hatte {TR}, Trainer {Xg}, gesagt: „{A}“'),
  ('niederlage_hoch', '*', '*', 'intro', '„{A}“, so hatte {TR}, Trainer {Xg}, die hohe Niederlage gegen {Y} kommentiert.'),
  ('niederlage_hoch', 'neutral', '*', 'intro', 'Nach der Klatsche gegen {Y} hatte {TR}, Trainer {Xg}, geschwiegen.'),
  ('niederlage_hoch', '*', 's', 'tail', 'Diesmal klappte es.'),
  ('niederlage_hoch', '*', 'u', 'tail', 'Immerhin ein Punkt.'),
  ('niederlage_hoch', '*', 'n', 'tail', 'Doch auch diesmal reichte es nicht.'),
  ('niederlage_hoch', 'kampf', 's', 'tail', 'Die geforderte Wiedergutmachung gelang.'),
  ('niederlage_hoch', 'kampf', 'n', 'tail', 'Von Wiedergutmachung keine Spur.'),
  ('niederlage_hoch', 'ausrede', 's', 'tail', 'Offenbar waren die Kräfte tatsächlich gespart.'),
  ('niederlage_hoch', 'ausrede', 'n', 'tail', 'Gespart wurde wohl auch diesmal.'),
  ('niederlage_hoch', 'neutral', 's', 'tail', 'Heute ließ die Mannschaft Taten sprechen.'),
  -- torreiches Spiel
  ('torreich', '*', '*', 'intro', 'Nach dem Torspektakel gegen {Y} hatte {TR}, Trainer {Xg}, gesagt: „{A}“'),
  ('torreich', 'neutral', '*', 'intro', 'Nach dem Torspektakel gegen {Y} blieb {TR}, Trainer {Xg}, still.'),
  ('torreich', '*', 's', 'tail', 'Diesmal stimmte auch das Ergebnis.'),
  ('torreich', '*', 'u', 'tail', 'Diesmal reichte es zu einem Punkt.'),
  ('torreich', '*', 'n', 'tail', 'Diesmal lief es weniger gut.'),
  ('torreich', 'defensiv', 's', 'tail', 'Hinten stand es diesmal besser.'),
  ('torreich', 'defensiv', 'n', 'tail', 'Dichter wurde es hinten aber nicht.'),
  -- Siegesserie
  ('siegesserie', '*', '*', 'intro', 'Nach dem {N}. Sieg in Folge hatte {TR}, Trainer {Xg}, verraten: „{A}“'),
  ('siegesserie', 'neutral', '*', 'intro', 'Nach dem {N}. Sieg in Folge hatte {TR}, Trainer {Xg}, kein Wort über das Erfolgsgeheimnis verloren.'),
  ('siegesserie', '*', 's', 'tail', 'Die Serie hält.'),
  ('siegesserie', '*', 's', 'tail', 'Und die Serie geht weiter.'),
  ('siegesserie', '*', 'u', 'tail', 'Die Serie ist gerissen, immerhin gab es einen Punkt.'),
  ('siegesserie', '*', 'n', 'tail', 'Doch die Serie ist gerissen.'),
  ('siegesserie', 'hungrig', 'n', 'tail', 'Doch die Serie ist gerissen, das Ziel muss warten.'),
  -- Niederlagenserie
  ('niederlagenserie', '*', '*', 'intro', 'Nach der {N}. Niederlage in Folge hatte {TR}, Trainer {Xg}, gesagt: „{A}“'),
  ('niederlagenserie', 'kampf', '*', 'intro', '{TR}, Trainer {Xg}, hatte nach der Pleitenserie versprochen: „{A}“'),
  ('niederlagenserie', 'neutral', '*', 'intro', 'Nach der {N}. Niederlage in Folge hatte {TR}, Trainer {Xg}, geschwiegen.'),
  ('niederlagenserie', '*', 's', 'tail', 'Die Pleitenserie ist gerissen.'),
  ('niederlagenserie', '*', 'u', 'tail', 'Immerhin ein erster Punkt, die ganz große Wende ist es aber noch nicht.'),
  ('niederlagenserie', '*', 'n', 'tail', 'Doch auch diesmal reichte es nicht.'),
  ('niederlagenserie', 'kampf', 's', 'tail', 'Versprechen gehalten: Die Serie ist gerissen.'),
  ('niederlagenserie', 'vertrauen', 's', 'tail', 'Das Präsidium dürfte aufatmen.'),
  ('niederlagenserie', 'vertrauen', 'n', 'tail', 'Ob das Präsidium das noch genauso sieht?'),
  ('niederlagenserie', 'ratlos', 's', 'tail', 'Jetzt dürfte die Ratlosigkeit verflogen sein: endlich ein Sieg!'),
  ('niederlagenserie', 'ratlos', 'n', 'tail', 'Auch heute fiel der Mannschaft nichts ein.'),
  ('niederlagenserie', 'neutral', 's', 'tail', 'Heute ließ die Mannschaft Taten sprechen.'),
  ('niederlagenserie', 'neutral', 'n', 'tail', 'Auch die Mannschaft blieb stumm.'),
  -- Neuling
  ('neuling', '*', '*', 'intro', 'Nach den ersten drei Spieltagen hatte {TR}, Trainer von Liganeuling {X}, Bilanz gezogen: „{A}“'),
  ('neuling', 'neutral', '*', 'intro', 'Liganeuling {X} wollte nach drei Spieltagen noch keine Bilanz ziehen.'),
  ('neuling', '*', '*', 'tail', '{^Xn} {X:steht|stehen} jetzt auf Platz {PR}.'),
  -- Saisonfazit
  ('fazit', '*', '*', 'intro', 'Nach dem bisherigen Saisonverlauf gefragt, hatte {TR}, Trainer {Xg}, geantwortet: „{A}“'),
  ('fazit', 'neutral', '*', 'intro', 'Nach dem bisherigen Saisonverlauf gefragt, hatte sich {TR}, Trainer {Xg}, nicht äußern wollen.'),
  ('fazit', '*', '*', 'tail', '{^Xn} {X:steht|stehen} jetzt auf Platz {PR}.'),
  -- vom Admin angesetzt
  ('admin', '*', '*', 'intro', 'Auf die Frage des Kuriers „{Q}“ hatte {TR}, Trainer {Xg}, geantwortet: „{A}“');
end $$;

-- ---------- Laufende Saison: Erzrivalen und anstehende Spiele ----------
do $$
declare s record; v_after int;
begin
  for s in select id from public.seasons where status = 'laufend' loop
    perform public._iv_seed(s.id);
    select coalesce(max(number), 0) into v_after from public.matchdays where season_id = s.id and evaluated_at is not null;
    perform public._iv_upcoming(s.id, v_after);
  end loop;
end $$;

-- ---------- Rechte ----------
do $$
declare f text;
begin
  foreach f in array array['my_interviews(uuid)', 'answer_interview(bigint,bigint,integer,integer)', 'admin_interviews(uuid)',
    'admin_interview_assign(uuid,bigint,text,text[])', 'admin_interview_catalog()', 'admin_iv_save_question(bigint,text,text,boolean)',
    'admin_iv_save_answer(bigint,bigint,text,text)', 'admin_iv_delete_answer(bigint)', 'admin_iv_save_text(bigint,text,text,text,text,text)',
    'admin_iv_delete_text(bigint)', 'admin_set_interview_rules(uuid,integer,integer,integer[])',
    'answer_meistertipp(bigint,uuid)', 'meistertipp_result(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
  foreach f in array array['_iv_prio(text)', '_iv_grp(text)', '_loss_streak(uuid,uuid)', '_iv_next_match(uuid,uuid,integer)',
    '_iv_offer(uuid,uuid,text,uuid,jsonb,bigint,boolean)', '_iv_seed(uuid)', '_iv_upcoming(uuid,integer)', '_iv_create(uuid)',
    '_iv_outcome(text,integer,integer,integer,integer)', '_iv_pick(text,text,text,text,integer)', '_iv_report(uuid)',
    '_trg_derby_iv()', '_iv_payout(uuid,uuid)', '_iv_meistertipp_end(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
end $$;
