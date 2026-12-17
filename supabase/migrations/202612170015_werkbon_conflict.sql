-- Werkbon: versiecontrole bij het opslaan van bonvelden.
-- De bestaande status-RPC's, RLS-policies, grants en directe update blijven bestaan.
-- De app gebruikt voortaan bewaar_werkbon, dat auteur, status en basisversie controleert.

alter table public.werkbonnen
  add column if not exists versie integer not null default 1;

alter table public.werkbonnen
  add constraint werkbon_versie_minimaal check (versie >= 1);

-- Elke wijziging op de server, ook een statuswijziging, maakt de vorige versie oud.
create or replace function public.verhoog_werkbon_versie()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.versie := old.versie + 1;
  return new;
end;
$$;

revoke all on function public.verhoog_werkbon_versie() from public, anon, authenticated;

drop trigger if exists werkbon_versie_op on public.werkbonnen;
create trigger werkbon_versie_op
  before update on public.werkbonnen
  for each row execute function public.verhoog_werkbon_versie();

-- Slaat alleen bonvelden op. Status, bedrijf en keurvelden worden hier nooit gewijzigd.
create or replace function public.bewaar_werkbon(
  p_id uuid,
  p_versie integer,
  p_klant text,
  p_omschrijving text,
  p_uren numeric,
  p_materiaal text
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_bon public.werkbonnen%rowtype;
  v_klant text;
  v_nieuw integer;
begin
  select * into v_bon
  from public.werkbonnen w
  where w.id = p_id
  for update;

  -- Bestaan, login en auteur eerst: onbekende en niet-toegestane bonnen geven dezelfde fout.
  if not found or auth.uid() is null then
    raise exception 'niet_toegestaan' using errcode = '42501';
  end if;

  if v_bon.aangemaakt_door <> auth.uid()
     or not public.heeft_rol(v_bon.bedrijf_id, array['monteur', 'planner', 'eigenaar']::public.rol[]) then
    raise exception 'niet_toegestaan' using errcode = '42501';
  end if;

  -- Een ingediende of verder afgehandelde bon is vergrendeld. Een oude basisversie is een conflict.
  if v_bon.status not in ('concept', 'afgewezen')
     or p_versie is null
     or v_bon.versie <> p_versie then
    raise exception 'conflict' using errcode = 'P0001';
  end if;

  v_klant := btrim(coalesce(p_klant, ''));
  if v_klant = '' then
    raise exception 'klant_verplicht' using errcode = '22023';
  end if;
  if char_length(v_klant) > 160 then
    raise exception 'klant_te_lang' using errcode = '22023';
  end if;
  if char_length(coalesce(p_omschrijving, '')) > 4000 then
    raise exception 'omschrijving_te_lang' using errcode = '22023';
  end if;
  if p_uren is null
     or p_uren not between 0 and 999.99
     or p_uren <> round(p_uren, 2) then
    raise exception 'uren_ongeldig' using errcode = '22023';
  end if;
  if char_length(coalesce(p_materiaal, '')) > 4000 then
    raise exception 'materiaal_te_lang' using errcode = '22023';
  end if;

  update public.werkbonnen
  set klant = v_klant,
      omschrijving = coalesce(p_omschrijving, ''),
      uren = p_uren,
      materiaal = coalesce(p_materiaal, '')
  where id = p_id
  returning versie into v_nieuw;

  return v_nieuw;
end;
$$;

revoke all on function public.bewaar_werkbon(uuid, integer, text, text, numeric, text) from public, anon;
grant execute on function public.bewaar_werkbon(uuid, integer, text, text, numeric, text) to authenticated;

notify pgrst, 'reload schema';
