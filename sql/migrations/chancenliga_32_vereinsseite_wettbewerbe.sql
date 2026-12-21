-- Chancenliga Migration 32: Wettbewerbe auf der Vereinsseite (2.0)
-- Eine Lesefunktion je Verein: Pokal-, Supercup- und CL-Titel, CL-Teilnahmen und die letzten 5 CL-Spiele.
-- Für die Seite der internationalen KI-Vereine und die Titel-Liste aller Vereine.

create or replace function public.club_cups(p_club uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select case when auth.uid() is null then null else jsonb_build_object(
    'cup_titles', (select coalesce(jsonb_agg(jsonb_build_object('period', p.name, 'name', c.name) order by c.created_at), '[]')
                     from public.cups c join public.periods p on p.id = c.period_id where c.winner_club_id = p_club),
    'supercup_titles', public.supercup_titles(p_club),
    'cl_titles', (select coalesce(jsonb_agg(jsonb_build_object('period', p.name) order by c.created_at), '[]')
                    from public.champions_leagues c join public.periods p on p.id = c.period_id where c.winner_club_id = p_club),
    'cl_seasons', (select count(*) from public.cl_clubs x where x.club_id = p_club and not x.withdrawn),
    'cl_last', (select coalesce(jsonb_agg(z order by d desc), '[]') from (
                  select r.deadline d, jsonb_build_object('round', r.name, 'period', p.name, 'deadline', r.deadline,
                         'home', m.home_club_id, 'away', m.away_club_id, 'home_goals', m.home_goals, 'away_goals', m.away_goals) z
                    from public.cl_matches m join public.cl_rounds r on r.id = m.round_id
                    join public.champions_leagues c on c.id = r.cl_id join public.periods p on p.id = c.period_id
                   where p_club in (m.home_club_id, m.away_club_id) and r.evaluated_at is not null
                   order by r.deadline desc limit 5) q)
  ) end;
$$;
revoke all on function public.club_cups(uuid) from public, anon;
grant execute on function public.club_cups(uuid) to authenticated;
