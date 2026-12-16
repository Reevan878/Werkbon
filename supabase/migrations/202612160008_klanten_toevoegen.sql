-- Klanten toevoegen naast de bestaande tekstkolom werkbonnen.klant.
-- De oude kolom blijft leidend voor de huidige app en RPC's. Een trigger vult
-- klant_id zodat bestaande inserts en updates blijven werken.

create or replace function public.normaliseer_klantnaam(p_naam text)
returns text
language sql
immutable
strict
set search_path = ''
as $$
  select trim(regexp_replace(replace(lower(p_naam), '.', ''), '[[:space:]]+', ' ', 'g'));
$$;

revoke all on function public.normaliseer_klantnaam(text) from public, anon, authenticated;

create table public.klanten (
  id uuid primary key default gen_random_uuid(),
  bedrijf_id uuid not null references public.bedrijven (id) on delete cascade,
  naam text not null check (length(trim(naam)) between 1 and 160),
  genormaliseerde_naam text not null check (length(genormaliseerde_naam) between 1 and 160),
  aangemaakt_op timestamptz not null default now(),
  constraint klanten_uniek_per_bedrijf unique (bedrijf_id, genormaliseerde_naam),
  constraint klanten_id_binnen_bedrijf unique (bedrijf_id, id),
  constraint klanten_naam_is_genormaliseerd
    check (genormaliseerde_naam = public.normaliseer_klantnaam(naam))
);

-- Uniek per bedrijf: dezelfde naam bij A en B blijft twee aparte klanten.
create index klanten_bedrijf_idx on public.klanten (bedrijf_id, naam);

alter table public.werkbonnen
  add column klant_id uuid;

-- Samengestelde FK: een bon kan alleen aan een klant van hetzelfde bedrijf hangen.
alter table public.werkbonnen
  add constraint werkbon_klant_binnen_bedrijf
  foreign key (bedrijf_id, klant_id) references public.klanten (bedrijf_id, id)
  on delete restrict;

create or replace function public.koppel_klant_aan_werkbon()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_genormaliseerd text;
  v_klant_id uuid;
begin
  if new.klant is null or length(trim(new.klant)) = 0 then
    raise exception 'klant_verplicht' using errcode = '22023';
  end if;

  v_genormaliseerd := public.normaliseer_klantnaam(new.klant);
  if v_genormaliseerd is null or v_genormaliseerd = '' then
    raise exception 'klant_verplicht' using errcode = '22023';
  end if;

  insert into public.klanten (bedrijf_id, naam, genormaliseerde_naam)
  values (new.bedrijf_id, trim(new.klant), v_genormaliseerd)
  on conflict (bedrijf_id, genormaliseerde_naam) do nothing;

  select k.id into v_klant_id
  from public.klanten k
  where k.bedrijf_id = new.bedrijf_id
    and k.genormaliseerde_naam = v_genormaliseerd;

  new.klant_id := v_klant_id;
  return new;
end;
$$;

revoke all on function public.koppel_klant_aan_werkbon() from public, anon, authenticated;

drop trigger if exists werkbon_klant_koppelen on public.werkbonnen;
create trigger werkbon_klant_koppelen
  before insert or update of klant, bedrijf_id on public.werkbonnen
  for each row execute function public.koppel_klant_aan_werkbon();

-- Toegang: RLS aan. Anon krijgt net als bij de andere tabellen select zonder
-- policy (altijd 0 rijen). Authenticated krijgt in deze stap nog geen leesrecht;
-- schrijven gebeurt alleen via de security definer-trigger hierboven.
alter table public.klanten enable row level security;

revoke all on table public.klanten from public, anon, authenticated;
grant select on table public.klanten to anon;

notify pgrst, 'reload schema';
