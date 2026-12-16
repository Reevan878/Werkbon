-- Tellingen voor de werkbonnenlijst in één query.
-- De rechtencontrole gebeurt één keer per aanroep en volgt exact de policy
-- werkbonnen_select: planner/eigenaar zien alle bonnen van het bedrijf,
-- monteur alleen de eigen bonnen en iedereen daarbuiten niets.

create or replace function public.werkbon_status_tellingen(p_bedrijf_id uuid)
returns table (status public.werkbon_status, aantal bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    return;
  end if;

  if public.heeft_rol(p_bedrijf_id, array['planner', 'eigenaar']::public.rol[]) then
    return query
    select w.status, count(*)::bigint
    from public.werkbonnen w
    where w.bedrijf_id = p_bedrijf_id
    group by w.status;
  elsif public.heeft_rol(p_bedrijf_id, array['monteur', 'planner', 'eigenaar']::public.rol[]) then
    return query
    select w.status, count(*)::bigint
    from public.werkbonnen w
    where w.bedrijf_id = p_bedrijf_id
      and w.aangemaakt_door = auth.uid()
    group by w.status;
  end if;
end;
$$;

revoke all on function public.werkbon_status_tellingen(uuid) from public, anon;
grant execute on function public.werkbon_status_tellingen(uuid) to authenticated;

notify pgrst, 'reload schema';
