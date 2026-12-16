begin;
select plan(30);

create function pg_temp.als(p_user uuid) returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $$;

create function pg_temp.als_anon() returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  execute 'set local role anon';
end $$;

-- Vaste demo-accounts en bedrijven uit de seed.
-- monteur A: aaaaaaaa-0000-4000-8000-000000000001
-- planner A: aaaaaaaa-0000-4000-8000-000000000002
-- monteur B: bbbbbbbb-0000-4000-8000-000000000001
-- eigenaar B: bbbbbbbb-0000-4000-8000-000000000003

-- 1. Bucket is prive en heeft de serverlimieten.
select is(
  (select public from storage.buckets where id = 'werkbon-fotos'),
  false,
  'de bucket werkbon-fotos is niet openbaar'
);

select is(
  (select file_size_limit from storage.buckets where id = 'werkbon-fotos'),
  5242880::bigint,
  'de bucket staat maximaal 5 MiB toe'
);

select is(
  (select allowed_mime_types from storage.buckets where id = 'werkbon-fotos'),
  array['image/jpeg', 'image/png']::text[],
  'de bucket staat alleen JPEG en PNG toe'
);

select pg_temp.als_anon();

select is(
  (select count(*) from public.werkbon_fotos),
  0::bigint,
  'anon krijgt 0 rijen uit werkbon_fotos'
);

select is(
  (select count(*) from storage.objects where bucket_id = 'werkbon-fotos'),
  0::bigint,
  'anon krijgt 0 objecten uit de fotobucket'
);

-- 2. Monteur A maakt een eigen concept en reserveert daarin een foto.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');

select set_config('test.bon_a', public.maak_werkbon(
  '11111111-1111-4111-8111-111111111111',
  'Fototest',
  'Bon voor de fototests'
)::text, true);

select set_config('test.foto_a', id::text, true)
from public.maak_werkbon_foto(current_setting('test.bon_a')::uuid, 'image/png', 1024);

select set_config('test.pad_a', pad, true)
from public.werkbon_fotos
where id = current_setting('test.foto_a')::uuid;

reset role;

select is(
  current_setting('test.pad_a'),
  '11111111-1111-4111-8111-111111111111/'
    || current_setting('test.bon_a') || '/'
    || current_setting('test.foto_a') || '.png',
  'het pad bestaat uit bedrijf, bon, foto-id en toegestane extensie'
);

-- 3. Zichtbaarheid van fotometadata volgt de bonrechten per bedrijf.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');

select is(
  (select count(*) from public.werkbon_fotos where id = current_setting('test.foto_a')::uuid),
  1::bigint,
  'de auteur ziet de eigen foto'
);

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');

select is(
  (select count(*) from public.werkbon_fotos where id = current_setting('test.foto_a')::uuid),
  1::bigint,
  'planner A ziet de foto van het eigen bedrijf'
);

select pg_temp.als('bbbbbbbb-0000-4000-8000-000000000001');

select is(
  (select count(*) from public.werkbon_fotos where id = current_setting('test.foto_a')::uuid),
  0::bigint,
  'monteur B ziet de foto van A niet'
);

select pg_temp.als('bbbbbbbb-0000-4000-8000-000000000003');

select is(
  (select count(*) from public.werkbon_fotos where id = current_setting('test.foto_a')::uuid),
  0::bigint,
  'eigenaar B ziet de foto van A niet'
);

-- 4. Direct schrijven op fotometadata is verboden; alleen de RPC mag dat.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');

select throws_ok(
  $q$insert into public.werkbon_fotos (bedrijf_id, werkbon_id, pad, content_type, grootte, geupload_door)
     values ('11111111-1111-4111-8111-111111111111', current_setting('test.bon_a')::uuid,
             'x', 'image/png', 10, 'aaaaaaaa-0000-4000-8000-000000000001')$q$,
  '42501', null,
  'authenticated kan niet direct een fotometadata-rij invoegen'
);

-- 5. Storage-policy: B mag niet uploaden naar het juiste pad van A.
select pg_temp.als('bbbbbbbb-0000-4000-8000-000000000001');

select throws_ok(
  format($q$insert into storage.objects (bucket_id, name) values ('werkbon-fotos', %L)$q$, current_setting('test.pad_a')),
  '42501', null,
  'B kan niet naar het exacte pad van de foto van A uploaden'
);

-- De auteur mag het gereserveerde pad vullen; daarna ziet alleen de auteur het object.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');

select lives_ok(
  format($q$insert into storage.objects (bucket_id, name) values ('werkbon-fotos', %L)$q$, current_setting('test.pad_a')),
  'auteur A kan het gereserveerde pad in de private bucket vullen'
);

select is(
  (select count(*) from storage.objects where bucket_id = 'werkbon-fotos' and name = current_setting('test.pad_a')),
  1::bigint,
  'auteur A ziet het eigen storage-object'
);

select pg_temp.als('bbbbbbbb-0000-4000-8000-000000000001');

select is(
  (select count(*) from storage.objects where bucket_id = 'werkbon-fotos' and name = current_setting('test.pad_a')),
  0::bigint,
  'B ziet het storage-object van A niet'
);

select pg_temp.als_anon();

select is(
  (select count(*) from storage.objects where bucket_id = 'werkbon-fotos' and name = current_setting('test.pad_a')),
  0::bigint,
  'anon ziet het storage-object van A niet'
);

-- B mag het storage-object ook niet verwijderen.
select pg_temp.als('bbbbbbbb-0000-4000-8000-000000000001');
select set_config('storage.allow_delete_query', 'true', true);

with verwijderd as (
  delete from storage.objects
  where bucket_id = 'werkbon-fotos' and name = current_setting('test.pad_a')
  returning 1
)
select is(
  (select count(*) from verwijderd),
  0::bigint,
  'B verwijdert het storage-object van A niet'
);

-- 6. Databasevalidatie: pad, type en grootte.
reset role;

select throws_ok(
  $q$insert into public.werkbon_fotos (id, bedrijf_id, werkbon_id, pad, content_type, grootte, geupload_door)
     values ('dddddddd-0000-4000-8000-000000000099', '11111111-1111-4111-8111-111111111111',
             current_setting('test.bon_a')::uuid, 'verkeerd/pad.png', 'image/png', 10,
             'aaaaaaaa-0000-4000-8000-000000000001')$q$,
  '23514', null,
  'een pad dat niet bij bedrijf, bon en foto-id hoort wordt geweigerd'
);

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');

select throws_ok(
  format($q$select * from public.maak_werkbon_foto(%L, 'image/gif', 10)$q$, current_setting('test.bon_a')),
  '22023', 'ongeldig_bestandstype',
  'de reserveerfunctie weigert een ander type dan JPEG of PNG'
);

select throws_ok(
  format($q$select * from public.maak_werkbon_foto(%L, 'image/jpeg', 5242881)$q$, current_setting('test.bon_a')),
  '22023', 'bestand_te_groot',
  'de reserveerfunctie weigert een bestand groter dan 5 MiB'
);

select throws_ok(
  format($q$select * from public.maak_werkbon_foto(%L, 'image/png', 0)$q$, current_setting('test.bon_a')),
  '22023', 'ongeldige_bestandsgrootte',
  'de reserveerfunctie weigert een leeg bestand'
);

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');

select throws_ok(
  format($q$select * from public.maak_werkbon_foto(%L, 'image/png', 10)$q$, current_setting('test.bon_a')),
  '42501', 'niet_toegestaan',
  'een planner die niet de auteur is, kan geen foto aan de bon toevoegen'
);

-- 7. Verwijderregel: een bon met foto's kan niet worden verwijderd.
reset role;

select throws_ok(
  format('delete from public.werkbonnen where id = %L', current_setting('test.bon_a')),
  '23503', null,
  'een werkbon met een foto kan niet worden verwijderd'
);

select pg_temp.als('bbbbbbbb-0000-4000-8000-000000000001');

select throws_ok(
  format($q$select public.verwijder_werkbon_foto(%L)$q$, current_setting('test.foto_a')),
  '42501', 'niet_toegestaan',
  'B kan de fotometadata van A niet verwijderen'
);

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');

select lives_ok(
  format($q$select public.verwijder_werkbon_foto(%L)$q$, current_setting('test.foto_a')),
  'de auteur verwijdert de fotometadata van de eigen bewerkbare bon'
);

select is(
  (select count(*) from public.werkbon_fotos where id = current_setting('test.foto_a')::uuid),
  0::bigint,
  'na verwijderen is de fotometadata weg'
);

reset role;

select lives_ok(
  format('delete from public.werkbonnen where id = %L', current_setting('test.bon_a')),
  'na verwijderen van de foto kan de bon wel door beheer worden verwijderd'
);

-- 8. Na inleveren zijn foto's vergrendeld.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');

select set_config('test.bon2', public.maak_werkbon(
  '11111111-1111-4111-8111-111111111111',
  'Fototest vergrendeld',
  'Bon voor de vergrendeltest'
)::text, true);

select set_config('test.foto2', id::text, true)
from public.maak_werkbon_foto(current_setting('test.bon2')::uuid, 'image/jpeg', 10);

select lives_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.bon2')),
  'monteur A levert de bon met foto in'
);

select throws_ok(
  format($q$select * from public.maak_werkbon_foto(%L, 'image/png', 10)$q$, current_setting('test.bon2')),
  '42501', 'niet_toegestaan',
  'op een ingediende bon kan geen foto meer worden toegevoegd'
);

select throws_ok(
  format($q$select public.verwijder_werkbon_foto(%L)$q$, current_setting('test.foto2')),
  '42501', 'niet_toegestaan',
  'op een ingediende bon kan een foto niet meer worden verwijderd'
);

select * from finish();
rollback;
