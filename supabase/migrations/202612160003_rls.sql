-- Toegang: standaard dicht. Alleen de authenticated rol krijgt gerichte rechten.
-- De anon rol krijgt niets; de service_role blijft alleen voor beheer/seed.

alter table public.bedrijven enable row level security;
alter table public.profielen enable row level security;
alter table public.lidmaatschappen enable row level security;
alter table public.werkbonnen enable row level security;

revoke all on table public.bedrijven, public.profielen, public.lidmaatschappen, public.werkbonnen
  from public, anon, authenticated;

grant select on public.bedrijven, public.profielen, public.lidmaatschappen, public.werkbonnen to authenticated;
grant update (naam) on public.bedrijven to authenticated;
grant update (naam) on public.profielen to authenticated;
grant update (klant, omschrijving) on public.werkbonnen to authenticated;

-- bedrijven: zichtbaar voor actieve leden; alleen de eigenaar mag de naam wijzigen.
create policy bedrijven_select_lid
  on public.bedrijven for select to authenticated
  using (public.heeft_rol(id, array['monteur', 'planner', 'eigenaar']::public.rol[]));

create policy bedrijven_update_eigenaar
  on public.bedrijven for update to authenticated
  using (public.heeft_rol(id, array['eigenaar']::public.rol[]))
  with check (public.heeft_rol(id, array['eigenaar']::public.rol[]));

-- profielen: eigen profiel en profielen van mensen met wie je een actief bedrijf deelt.
create policy profielen_select_bekend
  on public.profielen for select to authenticated
  using (id = auth.uid() or public.deelt_bedrijf(id));

create policy profielen_update_eigen
  on public.profielen for update to authenticated
  using (id = auth.uid())
  with check (id = auth.uid());

-- lidmaatschappen: eigen lidmaatschap en al het ledenbeheer van een bedrijf waar je eigenaar bent.
-- Schrijven gaat uitsluitend via voeg_lid_toe en wijzig_lid.
create policy lidmaatschappen_select
  on public.lidmaatschappen for select to authenticated
  using (user_id = auth.uid() or public.heeft_rol(bedrijf_id, array['eigenaar']::public.rol[]));

-- werkbonnen: monteur ziet alleen eigen bonnen; planner en eigenaar zien alle bonnen van hun bedrijf.
create policy werkbonnen_select
  on public.werkbonnen for select to authenticated
  using (
    (aangemaakt_door = auth.uid()
      and public.heeft_rol(bedrijf_id, array['monteur', 'planner', 'eigenaar']::public.rol[]))
    or public.heeft_rol(bedrijf_id, array['planner', 'eigenaar']::public.rol[])
  );

-- Alleen de auteur mag klant en omschrijving aanpassen, en alleen zolang de bon concept of afgewezen is.
-- Status, bedrijf_id en keurdervelden zijn niet gegrant en dus niet via een directe update te wijzigen.
create policy werkbonnen_update_eigen_concept
  on public.werkbonnen for update to authenticated
  using (
    aangemaakt_door = auth.uid()
    and status in ('concept', 'afgewezen')
    and public.heeft_rol(bedrijf_id, array['monteur', 'planner', 'eigenaar']::public.rol[])
  )
  with check (
    aangemaakt_door = auth.uid()
    and status in ('concept', 'afgewezen')
    and public.heeft_rol(bedrijf_id, array['monteur', 'planner', 'eigenaar']::public.rol[])
  );

notify pgrst, 'reload schema';
