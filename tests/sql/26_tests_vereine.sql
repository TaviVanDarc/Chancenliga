insert into auth.users (email) values ('neu1@x.de'), ('neu2@x.de');
do $$
declare r text; c uuid; p uuid; s uuid; x text;
begin
  -- Verein gründen
  r := t.as_('neu1', $q$select public.create_my_club('Grumpy Bärchen FC', 'GBÄ', '{#123456,#ffffff}')::text$q$);
  perform t.check('V Gründen mit Umlaut-Kürzel', r ~ '^[0-9a-f-]{36}$', r);
  c := (select id from public.clubs where short_name = 'GBÄ');
  perform t.check('V Manager automatisch zugeordnet', (select manager_id from public.clubs where id = c) = t.u('neu1'));
  r := t.as_('neu1', $q$select public.create_my_club('Zweiter FC', 'ZFC', '{#123456}')::text$q$);
  perform t.check('V nur ein Verein je Manager', r like 'ERR: Du hast bereits einen Verein%', r);
  r := t.as_('bmg', $q$select public.create_my_club('Noch einer', 'NE', '{#123456}')::text$q$);
  perform t.check('V Manager mit Verein kann keinen zweiten gründen', r like 'ERR: Du hast bereits%', r);
  r := t.as_('neu2', $q$select public.create_my_club('grumpy bärchen fc ', 'GB2', '{#123456}')::text$q$);
  perform t.check('V Name eindeutig (Groß/Klein, Leerzeichen)', r like 'ERR: Diesen Vereinsnamen gibt es schon%', r);
  r := t.as_('neu2', $q$select public.create_my_club('Anderer Name', 'GBÄ', '{#123456}')::text$q$);
  perform t.check('V Kürzel eindeutig', r like 'ERR: Dieses Kürzel gibt es schon%', r);
  r := t.as_('neu2', $q$select public.create_my_club('Anderer Name', 'ab', '{#123456}')::text$q$);
  perform t.check('V Kürzel klein abgelehnt', r like 'ERR: Das Kürzel braucht%', r);
  r := t.as_('neu2', $q$select public.create_my_club('Anderer Name', 'ABCDEF', '{#123456}')::text$q$);
  perform t.check('V Kürzel zu lang abgelehnt', r like 'ERR: Das Kürzel braucht%', r);
  r := t.as_('neu2', $q$select public.create_my_club('Anderer Name', 'AN', '{}')::text$q$);
  perform t.check('V keine Farbe abgelehnt', r like 'ERR: Bitte 1 bis 3 Vereinsfarben%', r);
  r := t.as_('neu2', $q$select public.create_my_club('Anderer Name', 'AN', '{#111111,#222222,#333333,#444444}')::text$q$);
  perform t.check('V vier Farben abgelehnt', r like 'ERR: Bitte 1 bis 3 Vereinsfarben%', r);
  r := t.as_('neu2', $q$select public.create_my_club('Anderer Name', 'AN', '{rot}')::text$q$);
  perform t.check('V ungültige Farbe abgelehnt', r like 'ERR: Bitte 1 bis 3 Vereinsfarben%', r);
  r := t.as_('neu2', $q$select public.create_my_club('X', 'AN', '{#111111}')::text$q$);
  perform t.check('V Name zu kurz abgelehnt', r like 'ERR: Der Vereinsname braucht%', r);
  r := t.as_('neu2', $q$update public.clubs set name = 'Hack' where short_name = 'GBÄ' returning 1$q$);
  perform t.check('V Manager kann Verein nicht direkt ändern', r like 'ERR: permission denied%', r);

  -- Logo
  r := t.as_('neu1', format('select public.set_club_logo(%L, %L)', c, c || '/logo-1.png'));
  perform t.check('V Logo setzen eigener Verein', r = 'OK' and (select logo_path from public.clubs where id = c) = c || '/logo-1.png', r);
  r := t.as_('bmg', format('select public.set_club_logo(%L, %L)', c, c || '/x.png'));
  perform t.check('V Logo fremder Verein abgelehnt', r like 'ERR: Keine Berechtigung%', r);
  r := t.as_('neu1', format('select public.set_club_logo(%L, %L)', c, t.c('BMG') || '/x.png'));
  perform t.check('V Logo-Pfad eines anderen Vereins abgelehnt', r like 'ERR: Ungültiger Dateipfad%', r);
  r := t.as_('neu1', format('select public.set_club_logo(%L, %L)', c, c || '/logo.svg'));
  perform t.check('V SVG abgelehnt', r like 'ERR: Ungültiger Dateipfad%', r);
  r := t.as_('admin', format('select public.set_club_logo(%L, %L)', c, c || '/admin.jpg'));
  perform t.check('V Admin setzt Logo', r = 'OK', r);

  -- Admin
  r := t.as_('neu2', $q$select public.admin_create_club('Admin FC', 'AFC', '{#123456}')::text$q$);
  perform t.check('V Admin-Anlage nur für Admin', r like 'ERR: Nur für Administratoren%', r);
  r := t.as_('admin', $q$select public.admin_create_club('Admin FC', 'AFC', '{#123456}')::text$q$);
  perform t.check('V Admin legt Verein ohne Manager an', r ~ '^[0-9a-f-]{36}$' and (select manager_id from public.clubs where short_name = 'AFC') is null, r);
  r := t.as_('admin', format($q$select public.admin_update_club(%L, 'Grumpy Bärchen FC', 'GBF', '{#654321}')$q$, c));
  perform t.check('V Admin ändert Kürzel und Farben, Name bleibt gleich', r = 'OK' and (select short_name from public.clubs where id = c) = 'GBF', r);
  r := t.as_('admin', format($q$select public.admin_update_club(%L, 'Admin FC', 'GBF', '{#654321}')$q$, c));
  perform t.check('V Admin-Änderung beachtet Eindeutigkeit', r like 'ERR: Diesen Vereinsnamen gibt es schon%', r);
  perform t.check('V Protokoll', exists (select 1 from public.change_log where action = 'verein_bearbeitet'));

  -- Bonus einstellbar
  p := t.table_case('B-Vor', array[['BMG','3','S04','0'], ['S04','2','BVB','0'], ['BVB','1','KOE','0'], ['KOE','5','BVB','0']]);
  update public.seasons set status = 'beendet', bonus_scheme = '{6,6,2,1,0}' where id = p;
  -- Tabelle: BMG 3P +3, KOE 3P +4, S04 3P -1, BVB 3P -5 ... Plätze prüfen wir über league_table
  r := t.as_('admin', format('select public.admin_create_season(%L)::text', 'B-Neu'));
  s := r::uuid;
  foreach x in array array['BMG','S04','BVB','KOE'] loop
    perform t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', s, t.c(x)));
  end loop;
  perform t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L)', s, current_date + 1, '{3}'));
  r := t.as_('admin', format('select public.admin_start_season(%L, %L, %L)', s, p, '{1,2,0,0,0}'));
  perform t.check('B aufsteigend abgelehnt', r like 'ERR: Platz 2 darf keine höhere Prämie bekommen als Platz 1%', r);
  r := t.as_('admin', format('select public.admin_start_season(%L, %L, %L)', s, p, '{11,0,0,0,0}'));
  perform t.check('B über 10 abgelehnt', r like 'ERR: Bitte für Platz 1 bis 5%', r);
  r := t.as_('admin', format('select public.admin_start_season(%L, %L, %L)', s, p, '{5,5,2}'));
  perform t.check('B weniger als 5 Werte abgelehnt', r like 'ERR: Bitte für Platz 1 bis 5%', r);
  r := t.as_('admin', format('select public.admin_start_season(%L, %L, %L)', s, p, '{7,7,2,1,0}'));
  perform t.check('B gleiche Werte erlaubt, Start ok', r = 'OK', r);
  perform t.check('B Bonus je Platz gebucht',
    (select bool_and(t.total(s, lt.short_name) = 15 + (array[6,6,2,1])[lt.rank]) from public.league_table(p) lt),
    (select string_agg(lt.short_name || ' Platz ' || lt.rank || ' = ' || t.total(s, lt.short_name), ', ') from public.league_table(p) lt));
  perform t.check('B Schema gespeichert', (select bonus_scheme from public.seasons where id = s) = '{7,7,2,1,0}');

  -- geteilter Platz 1
  p := t.table_case('B-Geteilt', array[['BMG','1','BVB','0'], ['S04','1','KOE','0']]);
  update public.seasons set status = 'beendet', bonus_scheme = '{5,3,2,1,0}' where id = p;
  r := t.as_('admin', format('select public.admin_create_season(%L)::text', 'B-Neu2'));
  s := r::uuid;
  foreach x in array array['BMG','S04','BVB','KOE'] loop
    perform t.as_('admin', format('select public.admin_add_club_to_season(%L, %L)', s, t.c(x)));
  end loop;
  perform t.as_('admin', format('select public.admin_generate_schedule(%L, %L, %L)', s, current_date + 1, '{3}'));
  r := t.as_('admin', format('select public.admin_start_season(%L, %L, %L)', s, p, '{4,2,0,0,0}'));
  perform t.check('B geteilter Platz 1: beide +5, Platz 3 je +2, kein Platz 2',
    t.total(s,'BMG') = 20 and t.total(s,'S04') = 20 and t.total(s,'BVB') = 17 and t.total(s,'KOE') = 17,
    format('BMG %s S04 %s BVB %s KOE %s', t.total(s,'BMG'), t.total(s,'S04'), t.total(s,'BVB'), t.total(s,'KOE')));
end $$;
select count(*) filter (where ok) as bestanden, count(*) filter (where not ok) as fehlgeschlagen from t.results;
select name, detail from t.results where not ok;
