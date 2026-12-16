-- Maak de koppeling naar klanten verplicht. De oude kolom klant blijft bestaan.

do $$
declare
  v_ontbreekt bigint;
begin
  select count(*) into v_ontbreekt
  from public.werkbonnen
  where klant_id is null;

  if v_ontbreekt > 0 then
    raise exception 'klant_verplicht_mislukt: % bon(nen) hebben nog geen klant_id', v_ontbreekt;
  end if;
end $$;

alter table public.werkbonnen
  alter column klant_id set not null;
