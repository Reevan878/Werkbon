-- WerkBon: basisschema.
-- Elke tabel met bedrijfsdata draagt bedrijf_id. Uitzonderingen zijn hieronder uitgelegd:
--   bedrijven.id is zelf de tenant-sleutel;
--   profielen is de globale login en hoort bewust bij geen enkel bedrijf.

create extension if not exists pgtap with schema extensions;

do $$ begin
  create type public.rol as enum ('monteur', 'planner', 'eigenaar');
exception when duplicate_object then null;
end $$;

do $$ begin
  create type public.werkbon_status as enum ('concept', 'ingediend', 'goedgekeurd', 'afgewezen');
exception when duplicate_object then null;
end $$;

create table if not exists public.bedrijven (
  id uuid primary key default gen_random_uuid(),
  naam text not null check (length(trim(naam)) between 1 and 160),
  aangemaakt_op timestamptz not null default now()
);

create table if not exists public.profielen (
  id uuid primary key references auth.users (id) on delete cascade,
  naam text not null check (length(trim(naam)) between 1 and 120),
  email text not null check (length(email) <= 320),
  aangemaakt_op timestamptz not null default now()
);

create unique index if not exists profielen_email_uniek on public.profielen (lower(email));

create table if not exists public.lidmaatschappen (
  bedrijf_id uuid not null references public.bedrijven (id) on delete cascade,
  user_id uuid not null references public.profielen (id) on delete cascade,
  rol public.rol not null,
  actief boolean not null default true,
  aangemaakt_op timestamptz not null default now(),
  primary key (bedrijf_id, user_id)
);

create index if not exists lidmaatschappen_user_id_idx on public.lidmaatschappen (user_id);

create table if not exists public.werkbonnen (
  id uuid primary key default gen_random_uuid(),
  bedrijf_id uuid not null references public.bedrijven (id) on delete cascade,
  klant text not null check (length(trim(klant)) between 1 and 160),
  omschrijving text not null default '' check (length(omschrijving) <= 4000),
  status public.werkbon_status not null default 'concept',
  aangemaakt_door uuid not null,
  ingediend_door uuid,
  ingediend_op timestamptz,
  beoordeeld_door uuid,
  beoordeeld_op timestamptz,
  afwijzingsreden text check (afwijzingsreden is null or length(afwijzingsreden) <= 1000),
  aangemaakt_op timestamptz not null default now(),
  bijgewerkt_op timestamptz not null default now(),
  constraint werkbon_auteur_binnen_bedrijf
    foreign key (bedrijf_id, aangemaakt_door) references public.lidmaatschappen (bedrijf_id, user_id),
  constraint werkbon_indiener_binnen_bedrijf
    foreign key (bedrijf_id, ingediend_door) references public.lidmaatschappen (bedrijf_id, user_id),
  constraint werkbon_beoordelaar_binnen_bedrijf
    foreign key (bedrijf_id, beoordeeld_door) references public.lidmaatschappen (bedrijf_id, user_id),
  constraint werkbon_afwijzing_heeft_reden
    check (status <> 'afgewezen' or length(trim(coalesce(afwijzingsreden, ''))) > 0)
);

create index if not exists werkbonnen_bedrijf_idx on public.werkbonnen (bedrijf_id, aangemaakt_op desc);
create index if not exists werkbonnen_auteur_idx on public.werkbonnen (aangemaakt_door);

-- Lokale login -> profiel. Ook handig zodra accounts via de Auth API worden aangemaakt.
create or replace function public.maak_profiel_bij_gebruiker()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profielen (id, naam, email)
  values (
    new.id,
    coalesce(nullif(trim(new.raw_user_meta_data ->> 'naam'), ''), split_part(coalesce(new.email, 'gebruiker'), '@', 1)),
    coalesce(new.email, '')
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

revoke all on function public.maak_profiel_bij_gebruiker() from public, anon, authenticated;

drop trigger if exists auth_user_maakt_profiel on auth.users;
create trigger auth_user_maakt_profiel
  after insert on auth.users
  for each row execute function public.maak_profiel_bij_gebruiker();

-- Houd de profielkopie gelijk wanneer iemand het login-e-mailadres wijzigt.
-- auth.users blijft de bron van waarheid; profielen.email is alleen de leesbare kopie.
create or replace function public.werk_profiel_email_bij()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.profielen
  set email = new.email
  where id = new.id;
  return new;
end;
$$;

revoke all on function public.werk_profiel_email_bij() from public, anon, authenticated;

drop trigger if exists auth_user_email_sync on auth.users;
create trigger auth_user_email_sync
  after update of email on auth.users
  for each row execute function public.werk_profiel_email_bij();

create or replace function public.stel_bijgewerkt_op()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  new.bijgewerkt_op = now();
  return new;
end;
$$;

revoke all on function public.stel_bijgewerkt_op() from public, anon, authenticated;

drop trigger if exists werkbon_bijgewerkt_op on public.werkbonnen;
create trigger werkbon_bijgewerkt_op
  before update on public.werkbonnen
  for each row execute function public.stel_bijgewerkt_op();
