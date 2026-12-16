-- Werkbon-foto's: private opslag, metadata met alleen het pad en een verwijderregel.

-- 1. Private bucket met serverlimieten. De app controleert daarnaast de echte bytes.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'werkbon-fotos',
  'werkbon-fotos',
  false,
  5242880,
  array['image/jpeg', 'image/png']
)
on conflict (id) do update set
  public = excluded.public,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- 2. Fotometadata. De database bepaalt het pad; er wordt nooit een URL opgeslagen.
create table if not exists public.werkbon_fotos (
  id uuid primary key default gen_random_uuid(),
  bedrijf_id uuid not null,
  werkbon_id uuid not null,
  pad text not null,
  content_type text not null,
  grootte integer not null,
  geupload_door uuid not null,
  aangemaakt_op timestamptz not null default now(),
  constraint foto_pad_uniek unique (pad),
  constraint foto_content_type_geldig check (content_type in ('image/jpeg', 'image/png')),
  constraint foto_grootte_geldig check (grootte > 0 and grootte <= 5242880),
  constraint foto_bon_binnen_bedrijf
    foreign key (bedrijf_id, werkbon_id)
    references public.werkbonnen (bedrijf_id, id)
    on delete restrict,
  constraint foto_uploader_binnen_bedrijf
    foreign key (bedrijf_id, geupload_door)
    references public.lidmaatschappen (bedrijf_id, user_id),
  constraint foto_pad_geldig check (
    pad = bedrijf_id::text || '/' || werkbon_id::text || '/' || id::text
      || case when content_type = 'image/jpeg' then '.jpg' else '.png' end
  )
);

create index if not exists werkbon_fotos_bon_idx
  on public.werkbon_fotos (werkbon_id, aangemaakt_op);

-- 3. Alleen lezen via de API; schrijven en verwijderen lopen via de functies hieronder.
alter table public.werkbon_fotos enable row level security;

revoke all on table public.werkbon_fotos from public, anon, authenticated;
grant select on public.werkbon_fotos to authenticated;
-- Anon heeft net als bij de andere tabellen alleen leesrecht en geen policy: altijd 0 rijen.
grant select on public.werkbon_fotos to anon;

create policy werkbon_fotos_select
  on public.werkbon_fotos for select to authenticated
  using (
    public.heeft_rol(werkbon_fotos.bedrijf_id, array['planner', 'eigenaar']::public.rol[])
    or (
      public.heeft_rol(werkbon_fotos.bedrijf_id, array['monteur', 'planner', 'eigenaar']::public.rol[])
      and exists (
        select 1
        from public.werkbonnen w
        where w.id = werkbon_fotos.werkbon_id
          and w.bedrijf_id = werkbon_fotos.bedrijf_id
          and w.aangemaakt_door = auth.uid()
      )
    )
  );

-- 4. Alleen de auteur van een bewerkbare bon mag foto's toevoegen of verwijderen.
create or replace function public.mag_werkbon_foto_beheren(p_werkbon_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.werkbonnen w
    where w.id = p_werkbon_id
      and w.aangemaakt_door = auth.uid()
      and w.status in ('concept', 'afgewezen')
      and public.heeft_rol(w.bedrijf_id, array['monteur', 'planner', 'eigenaar']::public.rol[])
  );
$$;

revoke all on function public.mag_werkbon_foto_beheren(uuid) from public, anon;
grant execute on function public.mag_werkbon_foto_beheren(uuid) to authenticated;

-- Reserveert de metadata en geeft het door de database bepaalde pad terug.
-- De upload zelf volgt daarna via de Storage API met de sessie van de gebruiker.
create or replace function public.maak_werkbon_foto(
  p_werkbon_id uuid,
  p_content_type text,
  p_grootte integer
)
returns table (id uuid, pad text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_bon public.werkbonnen%rowtype;
  v_id uuid := gen_random_uuid();
  v_ext text;
  v_pad text;
begin
  select * into v_bon
  from public.werkbonnen w
  where w.id = p_werkbon_id
  for update;

  if not found
     or auth.uid() is null
     or v_bon.aangemaakt_door <> auth.uid()
     or v_bon.status not in ('concept', 'afgewezen')
     or not public.heeft_rol(v_bon.bedrijf_id, array['monteur', 'planner', 'eigenaar']::public.rol[]) then
    raise exception 'niet_toegestaan' using errcode = '42501';
  end if;

  if p_content_type = 'image/jpeg' then
    v_ext := '.jpg';
  elsif p_content_type = 'image/png' then
    v_ext := '.png';
  else
    raise exception 'ongeldig_bestandstype' using errcode = '22023';
  end if;

  if p_grootte is null or p_grootte <= 0 then
    raise exception 'ongeldige_bestandsgrootte' using errcode = '22023';
  end if;

  if p_grootte > 5242880 then
    raise exception 'bestand_te_groot' using errcode = '22023';
  end if;

  v_pad := v_bon.bedrijf_id::text || '/' || v_bon.id::text || '/' || v_id::text || v_ext;

  insert into public.werkbon_fotos (
    id, bedrijf_id, werkbon_id, pad, content_type, grootte, geupload_door
  )
  values (
    v_id, v_bon.bedrijf_id, v_bon.id, v_pad, p_content_type, p_grootte, auth.uid()
  );

  return query select v_id, v_pad;
end;
$$;

revoke all on function public.maak_werkbon_foto(uuid, text, integer) from public, anon;
grant execute on function public.maak_werkbon_foto(uuid, text, integer) to authenticated;

create or replace function public.verwijder_werkbon_foto(p_foto_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_foto public.werkbon_fotos%rowtype;
  v_bon public.werkbonnen%rowtype;
begin
  select * into v_foto
  from public.werkbon_fotos f
  where f.id = p_foto_id
  for update;

  if not found or auth.uid() is null then
    raise exception 'niet_toegestaan' using errcode = '42501';
  end if;

  select * into v_bon
  from public.werkbonnen w
  where w.id = v_foto.werkbon_id
  for update;

  if not found
     or v_bon.aangemaakt_door <> auth.uid()
     or v_bon.status not in ('concept', 'afgewezen')
     or not public.heeft_rol(v_bon.bedrijf_id, array['monteur', 'planner', 'eigenaar']::public.rol[]) then
    raise exception 'niet_toegestaan' using errcode = '42501';
  end if;

  delete from public.werkbon_fotos where id = p_foto_id;
end;
$$;

revoke all on function public.verwijder_werkbon_foto(uuid) from public, anon;
grant execute on function public.verwijder_werkbon_foto(uuid) to authenticated;

-- 5. Storage-RLS: alleen objecten waarvan het pad bij een zichtbare fotometadata-rij hoort.
-- De subquery op public.werkbon_fotos valt zelf onder de RLS-policy hierboven.
create policy werkbon_fotos_storage_select
  on storage.objects for select to authenticated
  using (
    bucket_id = 'werkbon-fotos'
    and exists (
      select 1 from public.werkbon_fotos f where f.pad = name
    )
  );

create policy werkbon_fotos_storage_insert
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'werkbon-fotos'
    and exists (
      select 1 from public.werkbon_fotos f
      where f.pad = name
        and public.mag_werkbon_foto_beheren(f.werkbon_id)
    )
  );

create policy werkbon_fotos_storage_delete
  on storage.objects for delete to authenticated
  using (
    bucket_id = 'werkbon-fotos'
    and exists (
      select 1 from public.werkbon_fotos f
      where f.pad = name
        and public.mag_werkbon_foto_beheren(f.werkbon_id)
    )
  );

notify pgrst, 'reload schema';
