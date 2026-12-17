-- Werkbon: centrale overgangsregels, RPC's en het schrijven van de overgangslog.

-- 1. Interne kern. Niet aanroepbaar via de API; alleen de RPC's hieronder gebruiken hem.
create or replace function public.voer_werkbon_overgang_uit(
  p_id uuid,
  p_naar public.werkbon_status,
  p_reden text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_bon public.werkbonnen%rowtype;
  v_reden text;
  v_log_reden text;
  v_toegestaan boolean;
begin
  select * into v_bon
  from public.werkbonnen w
  where w.id = p_id
  for update;

  -- Bestaan, login en rol eerst: onbekende en niet-toegestane bonnen geven dezelfde fout.
  if not found or auth.uid() is null then
    raise exception 'niet_toegestaan' using errcode = '42501';
  end if;

  if p_naar = 'ingediend' then
    -- Inleveren mag alleen de auteur met een actieve rol in het bedrijf.
    if v_bon.aangemaakt_door <> auth.uid()
       or not public.heeft_rol(v_bon.bedrijf_id, array['monteur', 'planner', 'eigenaar']::public.rol[]) then
      raise exception 'niet_toegestaan' using errcode = '42501';
    end if;
  else
    -- Beoordelen, factureren en terugzetten zijn voor planner en eigenaar.
    if not public.heeft_rol(v_bon.bedrijf_id, array['planner', 'eigenaar']::public.rol[]) then
      raise exception 'niet_toegestaan' using errcode = '42501';
    end if;
  end if;

  v_toegestaan :=
    (v_bon.status = 'concept'      and p_naar = 'ingediend')
    or (v_bon.status = 'ingediend'   and p_naar = 'goedgekeurd')
    or (v_bon.status = 'ingediend'   and p_naar = 'afgewezen')
    or (v_bon.status = 'ingediend'   and p_naar = 'concept')
    or (v_bon.status = 'goedgekeurd' and p_naar = 'gefactureerd')
    or (v_bon.status = 'goedgekeurd' and p_naar = 'concept')
    or (v_bon.status = 'afgewezen'   and p_naar = 'ingediend')
    or (v_bon.status = 'afgewezen'   and p_naar = 'concept');

  if not v_toegestaan then
    raise exception 'ongeldige_status' using errcode = 'P0001';
  end if;

  v_reden := nullif(btrim(coalesce(p_reden, '')), '');

  -- Afwijzen en terugzetten naar concept vragen altijd een reden.
  if p_naar = 'concept' or (v_bon.status = 'ingediend' and p_naar = 'afgewezen') then
    if v_reden is null then
      raise exception 'reden_verplicht' using errcode = '22023';
    end if;
  end if;

  -- Een meegegeven reden wordt ook bij andere overgangen op lengte gecontroleerd,
  -- maar alleen bij afwijzen en terugzetten vastgelegd.
  if v_reden is not null and length(v_reden) > 1000 then
    raise exception 'reden_te_lang' using errcode = '22023';
  end if;

  v_log_reden := case
    when p_naar = 'concept' or (v_bon.status = 'ingediend' and p_naar = 'afgewezen') then v_reden
    else null
  end;

  perform set_config('werkbon.overgang_reden', coalesce(v_log_reden, ''), true);

  update public.werkbonnen
  set status = p_naar,
      ingediend_door = case
        when p_naar = 'ingediend' then auth.uid()
        when p_naar = 'concept' then null
        else ingediend_door
      end,
      ingediend_op = case
        when p_naar = 'ingediend' then now()
        when p_naar = 'concept' then null
        else ingediend_op
      end,
      beoordeeld_door = case
        when p_naar in ('goedgekeurd', 'afgewezen') then auth.uid()
        when p_naar in ('ingediend', 'concept') then null
        else beoordeeld_door
      end,
      beoordeeld_op = case
        when p_naar in ('goedgekeurd', 'afgewezen') then now()
        when p_naar in ('ingediend', 'concept') then null
        else beoordeeld_op
      end,
      afwijzingsreden = case
        when p_naar = 'afgewezen' then v_reden
        when p_naar in ('ingediend', 'goedgekeurd', 'concept') then null
        else afwijzingsreden
      end
  where id = p_id;

  perform set_config('werkbon.overgang_reden', '', true);
end;
$$;

revoke all on function public.voer_werkbon_overgang_uit(uuid, public.werkbon_status, text) from public, anon, authenticated;

-- 2. Elke echte statuswijziging wordt in dezelfde transactie gelogd.
create or replace function public.log_werkbon_overgang()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_door uuid := auth.uid();
  v_reden text;
begin
  if v_door is null then
    raise exception 'overgang_zonder_actor' using errcode = 'P0001';
  end if;

  v_reden := nullif(current_setting('werkbon.overgang_reden', true), '');

  insert into public.werkbon_overgangen (bedrijf_id, werkbon_id, van, naar, door, reden)
  values (new.bedrijf_id, new.id, old.status, new.status, v_door, v_reden);

  return new;
end;
$$;

revoke all on function public.log_werkbon_overgang() from public, anon, authenticated;

drop trigger if exists werkbon_log_overgang on public.werkbonnen;
create trigger werkbon_log_overgang
  after update of status on public.werkbonnen
  for each row
  when (old.status is distinct from new.status)
  execute function public.log_werkbon_overgang();

-- 3. Bestaande RPC's blijven dezelfde naam, argumenten en foutmeldingen houden.
create or replace function public.dien_werkbon_in(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.voer_werkbon_overgang_uit(p_id, 'ingediend', null);
end;
$$;

revoke all on function public.dien_werkbon_in(uuid) from public, anon;
grant execute on function public.dien_werkbon_in(uuid) to authenticated;

create or replace function public.beoordeel_werkbon(
  p_id uuid,
  p_goedkeuren boolean,
  p_reden text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_goedkeuren is null then
    raise exception 'ongeldige_beoordeling' using errcode = '22023';
  end if;

  perform public.voer_werkbon_overgang_uit(
    p_id,
    (case when p_goedkeuren then 'goedgekeurd' else 'afgewezen' end)::public.werkbon_status,
    p_reden
  );
end;
$$;

revoke all on function public.beoordeel_werkbon(uuid, boolean, text) from public, anon;
grant execute on function public.beoordeel_werkbon(uuid, boolean, text) to authenticated;

-- 4. Nieuwe RPC's voor factureren en terugzetten naar concept.
create or replace function public.factureer_werkbon(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.voer_werkbon_overgang_uit(p_id, 'gefactureerd', null);
end;
$$;

revoke all on function public.factureer_werkbon(uuid) from public, anon;
grant execute on function public.factureer_werkbon(uuid) to authenticated;

create or replace function public.zet_werkbon_terug(
  p_id uuid,
  p_reden text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.voer_werkbon_overgang_uit(p_id, 'concept', p_reden);
end;
$$;

revoke all on function public.zet_werkbon_terug(uuid, text) from public, anon;
grant execute on function public.zet_werkbon_terug(uuid, text) to authenticated;

notify pgrst, 'reload schema';
