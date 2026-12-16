-- Chancenliga 0.9.2: Abgaben für die ganze Saison im Voraus
do $m$
declare d text; d2 text;
begin
  d := pg_get_functiondef('public.submit_chances(uuid, integer, uuid)'::regprocedure);
  d := replace(d, E'\r\n', E'\n');
  if position('drei Wochen' in d) = 0 then return; end if;
  d2 := replace(d, E'  if v_d.deadline > now() + interval ''21 days'' then\n    raise exception ''Abgaben sind höchstens drei Wochen im Voraus möglich'';\n  end if;\n', '');
  if d2 = d then raise exception 'submit_chances: Stelle nicht gefunden'; end if;
  execute d2;
end $m$;
