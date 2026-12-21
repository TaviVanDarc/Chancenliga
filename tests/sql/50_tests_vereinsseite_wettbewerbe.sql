-- Version 2.0, Teil C: Wettbewerbe auf der Vereinsseite (nutzt die Daten aus 46–49)
do $$
declare v_cl uuid; v_win uuid; v_sc uuid; j jsonb; x text;
begin
  select c.id, c.winner_club_id into v_cl, v_win from public.champions_leagues c join public.periods p on p.id = c.period_id where p.name = 'CLQ-NEU';
  perform t.check('V0 Vorbedingung: die CL aus 47 hat einen Sieger', v_win is not null);
  j := t.as_('koe', format('select public.club_cups(%L)::text', v_win))::jsonb;
  perform t.check('V1 CL-Titel des Siegers', jsonb_array_length(j->'cl_titles') >= 1 and j->'cl_titles'->0->>'period' is not null, j::text);
  perform t.check('V2 CL-Teilnahmen gezählt', (j->>'cl_seasons')::int >= 1, j->>'cl_seasons');
  perform t.check('V3 letzte CL-Spiele: höchstens 5, neueste zuerst, alle mit Ergebnis',
    jsonb_array_length(j->'cl_last') between 1 and 5
    and (j->'cl_last'->0->>'deadline')::timestamptz >= (j->'cl_last'->-1->>'deadline')::timestamptz
    and not exists (select 1 from jsonb_array_elements(j->'cl_last') e where e->>'home_goals' is null), (j->'cl_last')::text);
  perform t.check('V4 jedes Spiel betrifft den Verein',
    not exists (select 1 from jsonb_array_elements(j->'cl_last') e where v_win::text not in (e->>'home', e->>'away')));
  select winner_club_id into v_sc from public.supercups where winner_club_id is not null limit 1;
  j := t.as_('koe', format('select public.club_cups(%L)::text', v_sc))::jsonb;
  perform t.check('V5 Supercup-Titel erscheinen', jsonb_array_length(j->'supercup_titles') >= 1, j::text);
  j := t.as_('koe', format('select public.club_cups(%L)::text', (select id from public.clubs where short_name = 'BMG')))::jsonb;
  perform t.check('V6 Verein ohne Titel: leere Listen statt null',
    jsonb_typeof(j->'cup_titles') = 'array' and jsonb_typeof(j->'cl_titles') = 'array' and jsonb_typeof(j->'cl_last') = 'array', j::text);
  x := t.as_anon(format('select coalesce(public.club_cups(%L)::text, ''leer'')', v_win));
  perform t.check('V7 ohne Anmeldung gesperrt', x like 'ERR%permission denied%', x);
end $$;
do $$ begin
  perform t.check('V8 Spitznamen der Pool-Vereine ohne Artikel (der Artikel kommt aus dem Genus)',
    not exists (select 1 from public.clubs where international and nick ~* '^(der|die|das) '),
    (select string_agg(nick, ', ') from public.clubs where international and nick ~* '^(der|die|das) '));
end $$;
