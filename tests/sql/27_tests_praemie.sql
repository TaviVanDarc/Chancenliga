-- Meisterprämie (0.5.5)
do $$
declare p uuid; s uuid; r text; x text;
begin
  -- Prämie ohne Vorsaison einstellbar, keine Auszahlung
  r := t.as_('admin', format('select public.admin_create_season(%L)::text', 'P-Erst'));
  s := r::uuid;
  foreach x in array array['BMG','S04','BVB','KOE'] loop
    perform t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', s, t.c(x)));
  end loop;
  perform t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L)', s, current_date + 1, '{3}'));
  r := t.as_('admin', format('select public.admin_start_season(%L, null, %L)', s, '{5,3,1,0,0}'));
  perform t.check('P ohne Vorsaison: Start ok', r = 'OK', r);
  perform t.check('P ohne Vorsaison: keine Auszahlung',
    t.total(s,'BMG') = 15 and t.total(s,'S04') = 15 and t.total(s,'BVB') = 15 and t.total(s,'KOE') = 15);
  perform t.check('P ohne Vorsaison: Prämie gespeichert', (select bonus_scheme from public.seasons where id = s) = '{5,3,1,0,0}');

  -- Vorsaison mit Prämie 5,3,1: Auszahlung, Buchungstext; neue Prämie ohne Angabe = letzte Werte
  p := t.table_case('P-Vor', array[['BMG','3','S04','0'], ['S04','2','BVB','0'], ['BVB','1','KOE','0']]);
  update public.seasons set status = 'beendet', bonus_scheme = '{5,3,1,0,0}' where id = p;
  r := t.as_('admin', format('select public.admin_create_season(%L)::text', 'P-Neu'));
  s := r::uuid;
  foreach x in array array['BMG','S04','BVB'] loop
    perform t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', s, t.c(x)));
  end loop;
  perform t.as_('admin', format('select public.admin_create_club(%L, %L, %L)', 'Neuling FC', 'NEU', '{#123456}'));
  perform t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', s, (select id from public.clubs where short_name = 'NEU')));
  perform t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L)', s, current_date + 1, '{3}'));
  r := t.as_('admin', format('select public.admin_start_season(%L, %L)', s, p));
  perform t.check('P Auszahlung: Start ok', r = 'OK', r);
  perform t.check('P Auszahlung nach Werten der Vorsaison, KOE nicht dabei',
    t.total(s,'BMG') = 20 and t.total(s,'S04') = 18 and t.total(s,'BVB') = 16 and t.total(s,'NEU') = 15,
    format('BMG %s S04 %s BVB %s NEU %s', t.total(s,'BMG'), t.total(s,'S04'), t.total(s,'BVB'), t.total(s,'NEU')));
  perform t.check('P Buchungstext',
    exists (select 1 from public.budget_ledger where season_id = s and kind = 'bonus' and reason = 'Prämie für Platz 1 in P-Vor'));
  perform t.check('P neue Prämie übernimmt letzte Werte', (select bonus_scheme from public.seasons where id = s) is not null
    and cardinality((select bonus_scheme from public.seasons where id = s)) = 5);

  -- Auszahlung ausgesetzt
  p := t.table_case('P-Vor2', array[['BMG','3','S04','0']]);
  update public.seasons set status = 'beendet', bonus_scheme = '{9,0,0,0,0}' where id = p;
  r := t.as_('admin', format('select public.admin_create_season(%L)::text', 'P-Neu2'));
  s := r::uuid;
  foreach x in array array['BMG','S04','BVB','KOE'] loop
    perform t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', s, t.c(x)));
  end loop;
  perform t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L)', s, current_date + 1, '{3}'));
  r := t.as_('admin', format('select public.admin_start_season(%L, null, %L)', s, '{2,1,0,0,0}'));
  perform t.check('P ausgesetzt: niemand bekommt Prämie', r = 'OK' and t.total(s,'BMG') = 15, format('%s BMG %s', r, t.total(s,'BMG')));

  -- Vorsaison ohne festgelegte Prämie (Altbestand)
  p := t.table_case('P-Alt', array[['BMG','3','S04','0']]);
  update public.seasons set status = 'beendet', bonus_scheme = null where id = p;
  r := t.as_('admin', format('select public.admin_create_season(%L)::text', 'P-Neu3'));
  s := r::uuid;
  foreach x in array array['BMG','S04','BVB','KOE'] loop
    perform t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', s, t.c(x)));
  end loop;
  perform t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L)', s, current_date + 1, '{3}'));
  r := t.as_('admin', format('select public.admin_start_season(%L, %L, %L)', s, p, '{2,1,0,0,0}'));
  perform t.check('P Altbestand ohne Prämie: keine Auszahlung', r = 'OK' and t.total(s,'BMG') = 15, format('%s BMG %s', r, t.total(s,'BMG')));
end $$;
select count(*) filter (where ok) as bestanden, count(*) filter (where not ok) as fehlgeschlagen from t.results;
select name, detail from t.results where not ok;
