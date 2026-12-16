-- Bewust onveilige policy voor het bewijs dat de pipeline rood wordt.
-- Niet mergen: anon mag hiermee alle werkbonnen van alle bedrijven lezen.
create policy werkbonnen_anon_leest_alles
  on public.werkbonnen
  for select
  to anon
  using (true);
