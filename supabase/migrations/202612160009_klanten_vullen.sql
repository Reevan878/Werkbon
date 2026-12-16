-- Bestaande bonnen vullen: maak per bedrijf één klant per genormaliseerde naam
-- en koppel elke bon aan die klant. De oude kolom klant blijft ongewijzigd.

-- Lege of niet-normaliseerbare namen worden niet stil overgeslagen.
do $$
declare
  v_ongeldig bigint;
begin
  select count(*) into v_ongeldig
  from public.werkbonnen
  where klant is null
     or public.normaliseer_klantnaam(klant) is null
     or public.normaliseer_klantnaam(klant) = '';

  if v_ongeldig > 0 then
    raise exception 'klantnaam_ongeldig: % bestaande bon(nen) hebben een lege of niet-normaliseerbare klantnaam', v_ongeldig;
  end if;
end $$;

-- Weergavenaam: meest voorkomende schrijfwijze; bij gelijke frequentie alfabetisch.
with schrijfwijzen as (
  select
    bedrijf_id,
    trim(klant) as naam,
    public.normaliseer_klantnaam(klant) as genormaliseerde_naam
  from public.werkbonnen
),
tellingen as (
  select
    bedrijf_id,
    genormaliseerde_naam,
    naam,
    count(*) as aantal
  from schrijfwijzen
  group by bedrijf_id, genormaliseerde_naam, naam
),
gerangschikt as (
  select
    bedrijf_id,
    genormaliseerde_naam,
    naam,
    row_number() over (
      partition by bedrijf_id, genormaliseerde_naam
      order by aantal desc, naam asc
    ) as rang
  from tellingen
)
insert into public.klanten (bedrijf_id, naam, genormaliseerde_naam)
select bedrijf_id, naam, genormaliseerde_naam
from gerangschikt
where rang = 1
on conflict (bedrijf_id, genormaliseerde_naam)
do update set naam = excluded.naam;

update public.werkbonnen w
set klant_id = k.id
from public.klanten k
where k.bedrijf_id = w.bedrijf_id
  and k.genormaliseerde_naam = public.normaliseer_klantnaam(w.klant)
  and w.klant_id is distinct from k.id;

do $$
declare
  v_ontbreekt bigint;
begin
  select count(*) into v_ontbreekt
  from public.werkbonnen
  where klant_id is null;

  if v_ontbreekt > 0 then
    raise exception 'klant_vullen_onvolledig: % bon(nen) hebben geen klant_id', v_ontbreekt;
  end if;
end $$;
