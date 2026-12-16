-- WerkBon: wekelijkse export van goedgekeurde bonnen naar CSV.
-- Selectie, bestand opbouwen en factureren gebeuren in één transactie.
-- De functie is alleen via de service-role-key aanroepbaar; de Edge Function
-- controleert eerst wie de aanvrager is en bij welk bedrijf hij hoort.

create or replace function public.exporteer_week(
  p_actor uuid,
  p_bedrijf_id uuid,
  p_nu timestamptz default now()
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_gevonden integer;
  v_lokaal_nu timestamp without time zone;
  v_start_lokaal timestamp without time zone;
  v_eind_lokaal timestamp without time zone;
  v_week_start timestamptz;
  v_week_eind timestamptz;
  v_bestandsnaam text;
  v_inhoud text;
  v_aantal integer := 0;
  v_bon record;
  v_klant text;
  v_omschrijving text;
  v_materiaal text;
begin
  if p_actor is null or p_bedrijf_id is null then
    raise exception 'niet_toegestaan' using errcode = '42501';
  end if;

  -- Alleen een actieve eigenaar van dit bedrijf mag exporteren.
  select 1 into v_gevonden
  from public.lidmaatschappen lm
  where lm.bedrijf_id = p_bedrijf_id
    and lm.user_id = p_actor
    and lm.actief
    and lm.rol = 'eigenaar';

  if v_gevonden is null then
    raise exception 'niet_toegestaan' using errcode = '42501';
  end if;

  -- Eén export tegelijk per bedrijf. Een gelijktijdige aanvraag wacht hier
  -- en ziet daarna de al gefactureerde bonnen.
  select 1 into v_gevonden
  from public.bedrijven b
  where b.id = p_bedrijf_id
  for update;

  if v_gevonden is null then
    raise exception 'niet_toegestaan' using errcode = '42501';
  end if;

  -- Lopende kalenderweek (maandag 00:00 tot volgende maandag 00:00) in Amsterdam.
  v_lokaal_nu := p_nu at time zone 'Europe/Amsterdam';
  v_start_lokaal := date_trunc('week', v_lokaal_nu);
  v_eind_lokaal := v_start_lokaal + interval '7 days';
  v_week_start := v_start_lokaal at time zone 'Europe/Amsterdam';
  v_week_eind := v_eind_lokaal at time zone 'Europe/Amsterdam';
  v_bestandsnaam := 'werkbonnen-week-' || to_char(v_start_lokaal, 'IYYY-"W"IW') || '.csv';
  v_inhoud := 'bon_id;klant;omschrijving;uren;materiaal;goedgekeurd_op' || E'\r\n';

  -- De bestaande overgangsregels en logtrigger gebruiken auth.uid().
  -- Binnen deze service-role-transactie is de gecontroleerde actor de gebruiker.
  perform set_config(
    'request.jwt.claims',
    jsonb_build_object('sub', p_actor::text, 'role', 'authenticated')::text,
    true
  );
  perform set_config('request.jwt.claim.sub', p_actor::text, true);

  for v_bon in
    select w.id, w.klant, w.omschrijving, w.uren, w.materiaal, w.beoordeeld_op
    from public.werkbonnen w
    where w.bedrijf_id = p_bedrijf_id
      and w.status = 'goedgekeurd'
      and w.beoordeeld_op >= v_week_start
      and w.beoordeeld_op < v_week_eind
    order by w.beoordeeld_op asc, w.id asc
    for update
  loop
    -- Voorkom dat spreadsheetprogramma's tekst als formule uitvoeren.
    v_klant := coalesce(v_bon.klant, '');
    if left(v_klant, 1) in ('=', '+', '-', '@', E'\t', E'\r') then
      v_klant := '''' || v_klant;
    end if;
    v_omschrijving := coalesce(v_bon.omschrijving, '');
    if left(v_omschrijving, 1) in ('=', '+', '-', '@', E'\t', E'\r') then
      v_omschrijving := '''' || v_omschrijving;
    end if;
    v_materiaal := coalesce(v_bon.materiaal, '');
    if left(v_materiaal, 1) in ('=', '+', '-', '@', E'\t', E'\r') then
      v_materiaal := '''' || v_materiaal;
    end if;

    v_inhoud := v_inhoud
      || v_bon.id::text || ';'
      || '"' || replace(v_klant, '"', '""') || '"' || ';'
      || '"' || replace(v_omschrijving, '"', '""') || '"' || ';'
      || replace(to_char(v_bon.uren, 'FM999990.00'), '.', ',') || ';'
      || '"' || replace(v_materiaal, '"', '""') || '"' || ';'
      || to_char(v_bon.beoordeeld_op at time zone 'Europe/Amsterdam', 'YYYY-MM-DD HH24:MI:SS')
      || E'\r\n';

    perform public.voer_werkbon_overgang_uit(v_bon.id, 'gefactureerd'::public.werkbon_status, null);
    v_aantal := v_aantal + 1;
  end loop;

  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('request.jwt.claim.sub', '', true);

  if v_aantal = 0 then
    return jsonb_build_object(
      'uitkomst', 'leeg',
      'aantal', 0,
      'week_start', v_week_start,
      'week_eind', v_week_eind
    );
  end if;

  return jsonb_build_object(
    'uitkomst', 'geexporteerd',
    'aantal', v_aantal,
    'bestandsnaam', v_bestandsnaam,
    'inhoud', v_inhoud,
    'week_start', v_week_start,
    'week_eind', v_week_eind
  );
end;
$$;

revoke all on function public.exporteer_week(uuid, uuid, timestamptz) from public, anon, authenticated;
grant execute on function public.exporteer_week(uuid, uuid, timestamptz) to service_role;

-- De Edge Function controleert hiermee zelf het actieve eigenaarschap voordat
-- hij de export-RPC aanroept. Dit raakt geen bestaande rol of policy.
grant select on public.lidmaatschappen to service_role;

notify pgrst, 'reload schema';
