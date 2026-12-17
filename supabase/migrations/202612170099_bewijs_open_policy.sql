-- Bewijsbestand voor branch bewijs/aanvaller-werkt. Niet mergen.
-- Opent tijdelijk alle werkbonnen voor elke ingelogde gebruiker.
create policy werkbonnen_bewijs_open
  on public.werkbonnen for select to authenticated
  using (true);

notify pgrst, 'reload schema';
