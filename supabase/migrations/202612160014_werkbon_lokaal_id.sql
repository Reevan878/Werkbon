-- Werkbon aanmaken met een id dat de client vooraf koos.
-- Daardoor kan de app een bon zonder verbinding opslaan en later veilig
-- opnieuw versturen: een tweede aanroep met hetzelfde id maakt geen tweede bon.

create or replace function public.maak_werkbon_met_id(
  p_id uuid,
  p_bedrijf_id uuid,
  p_klant text,
  p_omschrijving text default ''
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_bestaand public.werkbonnen%rowtype;
begin
  if p_id is null then
    raise exception 'id_verplicht' using errcode = '22023';
  end if;

  if auth.uid() is null
     or not public.heeft_rol(p_bedrijf_id, array['monteur', 'planner', 'eigenaar']::public.rol[]) then
    raise exception 'niet_toegestaan' using errcode = '42501';
  end if;

  if p_klant is null or length(trim(p_klant)) = 0 then
    raise exception 'klant_verplicht' using errcode = '22023';
  end if;

  if length(trim(p_klant)) > 160 then
    raise exception 'klant_te_lang' using errcode = '22023';
  end if;

  if length(coalesce(p_omschrijving, '')) > 4000 then
    raise exception 'omschrijving_te_lang' using errcode = '22023';
  end if;

  insert into public.werkbonnen (id, bedrijf_id, klant, omschrijving, aangemaakt_door)
  values (p_id, p_bedrijf_id, trim(p_klant), coalesce(p_omschrijving, ''), auth.uid())
  on conflict (id) do nothing
  returning id into v_id;

  if v_id is not null then
    return v_id;
  end if;

  -- Het id bestond al. Alleen dezelfde gebruiker in hetzelfde bedrijf krijgt
  -- het bestaande id terug; anders is het een botsing met andermans bon.
  select * into v_bestaand
  from public.werkbonnen w
  where w.id = p_id;

  if not found
     or v_bestaand.bedrijf_id <> p_bedrijf_id
     or v_bestaand.aangemaakt_door <> auth.uid() then
    raise exception 'id_already_used' using errcode = '23505';
  end if;

  return v_bestaand.id;
end;
$$;

revoke all on function public.maak_werkbon_met_id(uuid, uuid, text, text) from public, anon;
grant execute on function public.maak_werkbon_met_id(uuid, uuid, text, text) to authenticated;

notify pgrst, 'reload schema';
