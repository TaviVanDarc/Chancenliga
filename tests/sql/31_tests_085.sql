-- Version 0.8.5
do $$
declare s uuid; r public.match_reports; n1 int; n2 int; n3 int; n4 int; x text;
begin
  s := t.report_case('G-Gewicht', array[['T1','0','T2','3','t','f'], ['T1','0','T3','0','t','t'], ['T2','6','T1','0','f','t']]);
  perform t.check('G1 Kantersieg schlägt kranken Trainer', (t.rep(s, 1)).category = 'kantersieg', (t.rep(s, 1)).category);
  perform t.check('G2 doppelt krank unter Kantersieg-Gewicht', (t.rep(s, 2)).weight < 90 and (t.rep(s, 2)).category = 'doppelt_verschlafen', (t.rep(s, 2)).category);
  perform t.check('G3 Schützenfest', (t.rep(s, 3)).category = 'schuetzenfest' and (t.rep(s, 3)).weight = 97, (t.rep(s, 3)).category);

  s := t.new_season('N-Aufraeumen', array['BMG','S04','BVB','KOE']);
  n1 := t.as_('admin', format('select public.admin_save_news(null, %L, %L, %L, %L, null)::text', 'A', 'x', 'auswertung', s))::int;
  n2 := t.as_('admin', format('select public.admin_save_news(null, %L, %L, %L, %L, %s)::text', 'B', 'x', 'spieltag', s, 1))::int;
  n3 := t.as_('admin', format('select public.admin_save_news(null, %L, %L, %L, null, null)::text', 'C', 'x', 'dauerhaft'))::int;
  n4 := t.as_('admin', format('select public.admin_save_news(null, %L, %L, %L, %L, null)::text', 'D', 'x', 'saisonende', s))::int;
  update public.news set created_at = now() + interval '1 hour' where id in (n1, n2, n3, n4);
  perform t.eval(s, 1);
  update public.matchdays set evaluated_at = now() + interval '2 hours' where id = t.md(s, 1);
  perform t.check('N1 nach Ablauf noch vorhanden', exists (select 1 from public.news where id = n1) and exists (select 1 from public.news where id = n2)
    and not (select active from public.v_news where id = n1));
  perform t.eval(s, 2);
  perform t.check('N2 bei der nächsten Auswertung gelöscht', not exists (select 1 from public.news where id in (n1, n2)));
  perform t.check('N3 dauerhaft und Saisonende bleiben', exists (select 1 from public.news where id = n3) and exists (select 1 from public.news where id = n4));
end $$;
