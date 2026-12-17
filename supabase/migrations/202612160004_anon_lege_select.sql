-- Anonieme lezers krijgen een lege resultatenset in plaats van een permission error.
-- RLS staat aan en er bestaat geen enkele policy voor anon, dus elke select filtert alle rijen weg.
-- Schrijfacties en RPC's blijven voor anon verboden.
grant select on table public.bedrijven, public.profielen, public.lidmaatschappen, public.werkbonnen to anon;

notify pgrst, 'reload schema';
