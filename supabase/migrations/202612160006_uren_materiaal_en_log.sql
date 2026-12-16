-- Werkbon: uren en materiaal op de bon, plus een onveranderlijke overgangslog.

-- 1. Uren en materiaal.
alter table public.werkbonnen
  add column if not exists uren numeric(5,2) not null default 0,
  add column if not exists materiaal text not null default '';

alter table public.werkbonnen
  add constraint werkbon_uren_geldig check (uren >= 0 and uren <= 999.99),
  add constraint werkbon_materiaal_lengte check (length(materiaal) <= 4000),
  add constraint werkbon_bedrijf_id_uniek unique (bedrijf_id, id);

-- Alleen de auteur mag deze velden bewerken, en de bestaande RLS-policy
-- werkbonnen_update_eigen_concept beperkt dat tot concept en afgewezen.
grant update (uren, materiaal) on public.werkbonnen to authenticated;

-- 2. Overgangslog. Schrijven gebeurt uitsluitend via de trigger in de volgende migratie.
create table if not exists public.werkbon_overgangen (
  id bigint generated always as identity primary key,
  bedrijf_id uuid not null,
  werkbon_id uuid not null,
  van public.werkbon_status not null,
  naar public.werkbon_status not null,
  door uuid not null,
  op timestamptz not null default now(),
  reden text,
  constraint overgang_van_anders_dan_naar check (van <> naar),
  constraint overgang_reden_geldig
    check (reden is null or length(btrim(reden)) between 1 and 1000),
  constraint overgang_bon_binnen_bedrijf
    foreign key (bedrijf_id, werkbon_id) references public.werkbonnen (bedrijf_id, id) on delete restrict,
  constraint overgang_acteur_binnen_bedrijf
    foreign key (bedrijf_id, door) references public.lidmaatschappen (bedrijf_id, user_id)
);

create index if not exists werkbon_overgangen_bon_idx
  on public.werkbon_overgangen (werkbon_id, id);

alter table public.werkbon_overgangen enable row level security;

revoke all on table public.werkbon_overgangen from public, anon, authenticated;
grant select on public.werkbon_overgangen to authenticated;
-- Anon heeft net als bij de andere tabellen alleen leesrecht en geen policy: altijd 0 rijen.
grant select on public.werkbon_overgangen to anon;

-- Monteur ziet de historie van eigen bonnen; planner en eigenaar zien die van het hele bedrijf.
create policy werkbon_overgangen_select
  on public.werkbon_overgangen for select to authenticated
  using (
    public.heeft_rol(bedrijf_id, array['planner', 'eigenaar']::public.rol[])
    or (
      public.heeft_rol(bedrijf_id, array['monteur', 'planner', 'eigenaar']::public.rol[])
      and exists (
        select 1
        from public.werkbonnen w
        where w.id = werkbon_id
          and w.bedrijf_id = bedrijf_id
          and w.aangemaakt_door = auth.uid()
      )
    )
  );

-- 3. De log is voor de applicatierollen onveranderlijk en niet te legen.
create or replace function public.weiger_logwijziging()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'log_onveranderlijk' using errcode = 'P0001';
end;
$$;

revoke all on function public.weiger_logwijziging() from public, anon, authenticated;

create trigger werkbon_overgangen_onveranderlijk
  before update or delete on public.werkbon_overgangen
  for each row execute function public.weiger_logwijziging();

create trigger werkbon_overgangen_niet_legen
  before truncate on public.werkbon_overgangen
  for each statement execute function public.weiger_logwijziging();

notify pgrst, 'reload schema';
