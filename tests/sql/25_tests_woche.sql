do $$
declare s uuid; r text; x text;
begin
  r := t.as_('admin', format('select public.admin_create_season(%L)::text', 'WOCHE'));
  s := r::uuid;
  perform t.check('W Standard 2 pro Woche', (select max_per_week from public.seasons where id = s) = 2);
  foreach x in array array['BMG','S04','BVB','KOE','T1','T2'] loop
    perform t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', s, t.c(x)));
  end loop;
  r := t.as_('bmg', format('select public.admin_set_max_per_week(%L, 3)', s));
  perform t.check('W Manager darf nicht ändern', r like 'ERR: Nur für Administratoren%', r);
  r := t.as_('admin', format('select public.admin_set_max_per_week(%L, 8)', s));
  perform t.check('W 8 abgelehnt', r like 'ERR: Bitte eine Zahl von 1 bis 7%', r);
  r := t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L)', s, '2027-01-04', '{1,3,5}'));
  perform t.check('W bei 2: drei Wochentage abgelehnt', r like 'ERR: Bitte 1 bis 2 verschiedene Wochentage%', r);
  r := t.as_('admin', format('select public.admin_set_max_per_week(%L, 3)', s));
  perform t.check('W auf 3 gesetzt + Protokoll', r = 'OK' and exists (select 1 from public.change_log where action = 'spieltage_pro_woche'), r);
  r := t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L)::text', s, '2027-01-04', '{1,3,5}'));
  perform t.check('W bei 3: Mo/Mi/Fr erstellt', r = '10', r);
  perform t.check('W höchstens 3 pro Woche und nur Mo/Mi/Fr',
    (select max(c) from (select date_trunc('week', deadline at time zone 'Europe/Berlin'), count(*) c from public.matchdays where season_id = s group by 1) z) = 3
    and (select bool_and(extract(isodow from deadline at time zone 'Europe/Berlin') in (1,3,5)) from public.matchdays where season_id = s));
  r := t.as_('admin', format('select public.admin_start_season(%L)', s));
  -- Woche 2027-01-04 hat Spieltag 1-3; ein vierter hinein -> abgelehnt
  r := t.as_('admin', format('select public.admin_move_matchday(%L, %L, %L)', t.md(s,4), '2027-01-07 20:00+01', 'Gas geben'));
  perform t.check('W vierter in volle Woche abgelehnt', r like 'ERR: In dieser Woche liegen bereits 3 Spieltage (erlaubt sind höchstens 3 pro Woche)%', r);
  r := t.as_('admin', format('select public.admin_set_max_per_week(%L, 4)', s));
  perform t.check('W während der Saison erhöht', r = 'OK', r);
  r := t.as_('admin', format('select public.admin_move_matchday(%L, %L, %L)', t.md(s,4), '2027-01-07 20:00+01', 'Gas geben'));
  perform t.check('W nach Erhöhung: vierter erlaubt', r = 'OK', r);
end $$;
select count(*) filter (where ok) as bestanden, count(*) filter (where not ok) as fehlgeschlagen from t.results;
select name, detail from t.results where not ok;
