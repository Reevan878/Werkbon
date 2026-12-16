-- Hulp- en schrijffuncties. Alle schrijfacties lopen via deze functies;
-- de authenticated rol krijgt geen directe INSERT/DELETE op domeintabellen.

create or replace function public.heeft_rol(p_bedrijf_id uuid, p_rollen public.rol[])
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.lidmaatschappen l
    where l.bedrijf_id = p_bedrijf_id
      and l.user_id = auth.uid()
      and l.actief
      and l.rol = any (p_rollen)
  );
$$;

revoke all on function public.heeft_rol(uuid, public.rol[]) from public, anon;
grant execute on function public.heeft_rol(uuid, public.rol[]) to authenticated;

create or replace function public.deelt_bedrijf(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.lidmaatschappen mij
    join public.lidmaatschappen ander
      on ander.bedrijf_id = mij.bedrijf_id
     and ander.user_id = p_user_id
    where mij.user_id = auth.uid()
      and mij.actief
      and (ander.actief or mij.rol = 'eigenaar')
  );
$$;

revoke all on function public.deelt_bedrijf(uuid) from public, anon;
grant execute on function public.deelt_bedrijf(uuid) to authenticated;

create or replace function public.maak_werkbon(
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
begin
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

  insert into public.werkbonnen (bedrijf_id, klant, omschrijving, aangemaakt_door)
  values (p_bedrijf_id, trim(p_klant), coalesce(p_omschrijving, ''), auth.uid())
  returning id into v_id;

  return v_id;
end;
$$;

revoke all on function public.maak_werkbon(uuid, text, text) from public, anon;
grant execute on function public.maak_werkbon(uuid, text, text) to authenticated;

create or replace function public.dien_werkbon_in(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_bon public.werkbonnen%rowtype;
begin
  select * into v_bon
  from public.werkbonnen w
  where w.id = p_id
  for update;

  if not found
     or auth.uid() is null
     or v_bon.aangemaakt_door <> auth.uid()
     or not public.heeft_rol(v_bon.bedrijf_id, array['monteur', 'planner', 'eigenaar']::public.rol[]) then
    raise exception 'niet_toegestaan' using errcode = '42501';
  end if;

  if v_bon.status not in ('concept', 'afgewezen') then
    raise exception 'ongeldige_status' using errcode = 'P0001';
  end if;

  update public.werkbonnen
  set status = 'ingediend',
      ingediend_door = auth.uid(),
      ingediend_op = now(),
      beoordeeld_door = null,
      beoordeeld_op = null,
      afwijzingsreden = null
  where id = p_id;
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
declare
  v_bon public.werkbonnen%rowtype;
  v_reden text;
begin
  select * into v_bon
  from public.werkbonnen w
  where w.id = p_id
  for update;

  if not found
     or auth.uid() is null
     or not public.heeft_rol(v_bon.bedrijf_id, array['planner', 'eigenaar']::public.rol[]) then
    raise exception 'niet_toegestaan' using errcode = '42501';
  end if;

  if p_goedkeuren is null then
    raise exception 'ongeldige_beoordeling' using errcode = '22023';
  end if;

  if v_bon.status <> 'ingediend' then
    raise exception 'ongeldige_status' using errcode = 'P0001';
  end if;

  v_reden := nullif(trim(coalesce(p_reden, '')), '');
  if v_reden is not null and length(v_reden) > 1000 then
    raise exception 'reden_te_lang' using errcode = '22023';
  end if;
  if not p_goedkeuren and v_reden is null then
    raise exception 'reden_verplicht' using errcode = '22023';
  end if;

  update public.werkbonnen
  set status = case when p_goedkeuren then 'goedgekeurd'::public.werkbon_status else 'afgewezen'::public.werkbon_status end,
      beoordeeld_door = auth.uid(),
      beoordeeld_op = now(),
      afwijzingsreden = case when p_goedkeuren then null else v_reden end
  where id = p_id;
end;
$$;

revoke all on function public.beoordeel_werkbon(uuid, boolean, text) from public, anon;
grant execute on function public.beoordeel_werkbon(uuid, boolean, text) to authenticated;

create or replace function public.voeg_lid_toe(
  p_bedrijf_id uuid,
  p_email text,
  p_rol public.rol
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
  v_lid public.lidmaatschappen%rowtype;
begin
  if auth.uid() is null
     or not public.heeft_rol(p_bedrijf_id, array['eigenaar']::public.rol[]) then
    raise exception 'niet_toegestaan' using errcode = '42501';
  end if;

  if p_email is null or length(trim(p_email)) = 0 then
    raise exception 'email_verplicht' using errcode = '22023';
  end if;

  -- Alleen een bestaand account met een bevestigd e-mailadres telt.
  -- auth.users is de bron van waarheid; een onbevestigd account kan anders een bedrijf binnensluipen.
  select p.id into v_user_id
  from public.profielen p
  join auth.users u on u.id = p.id
  where lower(u.email) = lower(trim(p_email))
    and u.email_confirmed_at is not null;

  if not found then
    raise exception 'lid_niet_toegevoegd' using errcode = 'P0002';
  end if;

  select * into v_lid
  from public.lidmaatschappen l
  where l.bedrijf_id = p_bedrijf_id and l.user_id = v_user_id
  for update;

  if found then
    -- Bestaande leden en rollen lopen via dezelfde weg als wijzig_lid, inclusief de laatste-eigenaar-controle.
    perform public.wijzig_lid(p_bedrijf_id, v_user_id, p_rol, true);
  else
    insert into public.lidmaatschappen (bedrijf_id, user_id, rol, actief)
    values (p_bedrijf_id, v_user_id, p_rol, true);
  end if;
end;
$$;

revoke all on function public.voeg_lid_toe(uuid, text, public.rol) from public, anon;
grant execute on function public.voeg_lid_toe(uuid, text, public.rol) to authenticated;

create or replace function public.wijzig_lid(
  p_bedrijf_id uuid,
  p_user_id uuid,
  p_rol public.rol,
  p_actief boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_lid public.lidmaatschappen%rowtype;
  v_actieve_eigenaren integer;
begin
  if auth.uid() is null
     or not public.heeft_rol(p_bedrijf_id, array['eigenaar']::public.rol[]) then
    raise exception 'niet_toegestaan' using errcode = '42501';
  end if;

  -- Serialiseer wijzigingen op de actieve eigenaren van dit bedrijf.
  -- Twee gelijktijdige degradaties kunnen anders allebei de laatste eigenaar zien en samen nul eigenaren achterlaten.
  perform 1
  from public.lidmaatschappen l
  where l.bedrijf_id = p_bedrijf_id
    and l.rol = 'eigenaar'
    and l.actief
  order by l.user_id
  for update;

  select * into v_lid
  from public.lidmaatschappen l
  where l.bedrijf_id = p_bedrijf_id and l.user_id = p_user_id
  for update;

  if not found then
    raise exception 'lid_niet_gevonden' using errcode = 'P0002';
  end if;

  if p_actief is null then
    raise exception 'actief_verplicht' using errcode = '22023';
  end if;

  if v_lid.rol = 'eigenaar' and v_lid.actief and (p_rol <> 'eigenaar' or not p_actief) then
    select count(*) into v_actieve_eigenaren
    from public.lidmaatschappen l
    where l.bedrijf_id = p_bedrijf_id and l.rol = 'eigenaar' and l.actief;

    if v_actieve_eigenaren <= 1 then
      raise exception 'laatste_eigenaar' using errcode = 'P0001';
    end if;
  end if;

  update public.lidmaatschappen
  set rol = p_rol, actief = p_actief
  where bedrijf_id = p_bedrijf_id and user_id = p_user_id;
end;
$$;

revoke all on function public.wijzig_lid(uuid, uuid, public.rol, boolean) from public, anon;
grant execute on function public.wijzig_lid(uuid, uuid, public.rol, boolean) to authenticated;
