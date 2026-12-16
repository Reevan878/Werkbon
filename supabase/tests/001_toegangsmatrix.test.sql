begin;
select plan(84);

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

-- Vaste testobjecten, als beheerder gekozen voordat we van rol wisselen.
select set_config('test.monteur_concept', (
  select id::text from public.werkbonnen
  where bedrijf_id = '11111111-1111-4111-8111-111111111111'
    and aangemaakt_door = 'aaaaaaaa-0000-4000-8000-000000000001'
    and status = 'concept'
  order by klant limit 1
), true);

select set_config('test.monteur_ingediend', (
  select id::text from public.werkbonnen
  where bedrijf_id = '11111111-1111-4111-8111-111111111111'
    and aangemaakt_door = 'aaaaaaaa-0000-4000-8000-000000000001'
    and status = 'ingediend'
  order by klant limit 1
), true);

select set_config('test.twee_concept', (
  select id::text from public.werkbonnen
  where bedrijf_id = '11111111-1111-4111-8111-111111111111'
    and aangemaakt_door = 'cccccccc-0000-4000-8000-000000000001'
    and status = 'concept'
  order by klant limit 1
), true);

select set_config('test.planner_ingediend_1', (
  select id::text from public.werkbonnen
  where bedrijf_id = '11111111-1111-4111-8111-111111111111'
    and status = 'ingediend'
  order by klant limit 1 offset 0
), true);

select set_config('test.planner_ingediend_2', (
  select id::text from public.werkbonnen
  where bedrijf_id = '11111111-1111-4111-8111-111111111111'
    and status = 'ingediend'
  order by klant limit 1 offset 1
), true);

select set_config('test.owner_ingediend', (
  select id::text from public.werkbonnen
  where bedrijf_id = '11111111-1111-4111-8111-111111111111'
    and status = 'ingediend'
  order by klant limit 1 offset 2
), true);

select set_config('test.b_ingediend', (
  select id::text from public.werkbonnen
  where bedrijf_id = '22222222-2222-4222-8222-222222222222'
    and status = 'ingediend'
  order by klant limit 1
), true);

-- 1. Niet ingelogd: 0 rijen op elke tabel; schrijf-RPC's geweigerd.
select pg_temp.als_anon();
select is((select count(*) from public.bedrijven), 0::bigint, 'anon krijgt 0 rijen uit bedrijven');
select is((select count(*) from public.profielen), 0::bigint, 'anon krijgt 0 rijen uit profielen');
select is((select count(*) from public.lidmaatschappen), 0::bigint, 'anon krijgt 0 rijen uit lidmaatschappen');
select is((select count(*) from public.werkbonnen), 0::bigint, 'anon krijgt 0 rijen uit werkbonnen');
select throws_ok(
  $q$select public.maak_werkbon('11111111-1111-4111-8111-111111111111', 'Anon', '')$q$,
  '42501', null, 'anon kan geen werkbon aanmaken'
);
select throws_ok(
  format('select public.beoordeel_werkbon(%L, true, null)', current_setting('test.monteur_ingediend')),
  '42501', null, 'anon kan niet beoordelen'
);
reset role;

-- 2. Monteur A: alleen eigen bonnen in A, geen beheer, geen goedkeuring.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select is((select count(*) from public.werkbonnen), 85::bigint, 'monteur A ziet alleen zijn eigen 85 bonnen');
select is((select count(*) from public.werkbonnen where aangemaakt_door <> auth.uid()), 0::bigint, 'monteur A ziet geen bon van iemand anders');
select is((select count(*) from public.werkbonnen where bedrijf_id = '22222222-2222-4222-8222-222222222222'), 0::bigint, 'monteur A ziet geen bonnen van B');
select is((select count(*) from public.bedrijven), 1::bigint, 'monteur A ziet alleen bedrijf A');
select is((select count(*) from public.lidmaatschappen), 1::bigint, 'monteur A ziet alleen eigen lidmaatschap');

select lives_ok(
  format('update public.werkbonnen set klant = %L where id = %L', 'Aangepaste klant', current_setting('test.monteur_concept')),
  'monteur A mag klant van eigen concept wijzigen'
);
select is((select klant from public.werkbonnen where id = current_setting('test.monteur_concept')::uuid), 'Aangepaste klant', 'wijziging is opgeslagen');

select throws_ok(
  $q$update public.werkbonnen set status = 'goedgekeurd'$q$,
  '42501', null, 'monteur A kan status niet direct wijzigen'
);
select throws_ok(
  $q$update public.werkbonnen set bedrijf_id = '22222222-2222-4222-8222-222222222222'$q$,
  '42501', null, 'monteur A kan bedrijf_id niet wijzigen'
);
select throws_ok(
  $q$update public.werkbonnen set beoordeeld_door = 'aaaaaaaa-0000-4000-8000-000000000001'$q$,
  '42501', null, 'monteur A kan keurder niet zetten'
);
select throws_ok(
  $q$insert into public.werkbonnen (bedrijf_id, klant, aangemaakt_door) values ('11111111-1111-4111-8111-111111111111', 'X', 'aaaaaaaa-0000-4000-8000-000000000001')$q$,
  '42501', null, 'monteur A kan niet direct invoegen'
);
select throws_ok(
  $q$delete from public.werkbonnen$q$,
  '42501', null, 'monteur A kan niet verwijderen'
);

with u as (
  update public.profielen set naam = 'Hack' where id = 'cccccccc-0000-4000-8000-000000000001' returning 1
)
select is((select count(*) from u), 0::bigint, 'monteur A kan profiel van collega niet wijzigen');

with u as (
  update public.bedrijven set naam = 'Hack' returning 1
)
select is((select count(*) from u), 0::bigint, 'monteur A kan bedrijfsnaam niet wijzigen');

select throws_ok(
  $q$update public.lidmaatschappen set rol = 'eigenaar'$q$,
  '42501', null, 'monteur A kan lidmaatschap niet direct wijzigen'
);
select throws_ok(
  $q$insert into public.lidmaatschappen (bedrijf_id, user_id, rol) values ('11111111-1111-4111-8111-111111111111', 'bbbbbbbb-0000-4000-8000-000000000001', 'monteur')$q$,
  '42501', null, 'monteur A kan lidmaatschap niet direct invoegen'
);
select throws_ok(
  $q$delete from public.lidmaatschappen$q$,
  '42501', null, 'monteur A kan lidmaatschap niet verwijderen'
);

with u as (
  update public.werkbonnen set klant = 'Stiekem'
  where id = current_setting('test.monteur_ingediend')::uuid
  returning 1
)
select is((select count(*) from u), 0::bigint, 'monteur A kan ingediende bon niet wijzigen');

with u as (
  update public.werkbonnen set klant = 'Stiekem'
  where id = current_setting('test.twee_concept')::uuid
  returning 1
)
select is((select count(*) from u), 0::bigint, 'monteur A kan bon van collega niet wijzigen');

select set_config('test.nieuw_a', public.maak_werkbon('11111111-1111-4111-8111-111111111111', '  Nieuwe klant  ', '  Omschrijving  ')::text, true);
select is((select status::text from public.werkbonnen where id = current_setting('test.nieuw_a')::uuid), 'concept', 'nieuwe bon start als concept');
select is((select klant from public.werkbonnen where id = current_setting('test.nieuw_a')::uuid), 'Nieuwe klant', 'klant wordt getrimd');
select is((select omschrijving from public.werkbonnen where id = current_setting('test.nieuw_a')::uuid), '  Omschrijving  ', 'omschrijving blijft bewaard');

select lives_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.nieuw_a')),
  'monteur A kan eigen concept inleveren'
);
select is((select status::text from public.werkbonnen where id = current_setting('test.nieuw_a')::uuid), 'ingediend', 'bon staat na inleveren op ingediend');
select is((select ingediend_door from public.werkbonnen where id = current_setting('test.nieuw_a')::uuid), 'aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'indiener is vastgelegd');

select throws_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.twee_concept')),
  '42501', 'niet_toegestaan', 'monteur A kan bon van collega niet inleveren'
);
select throws_ok(
  format('select public.beoordeel_werkbon(%L, true, null)', current_setting('test.nieuw_a')),
  '42501', 'niet_toegestaan', 'monteur A kan eigen bon niet goedkeuren'
);
select throws_ok(
  format('select public.voeg_lid_toe(%L, %L, %L)', '11111111-1111-4111-8111-111111111111', 'monteur-b@werkbon.test', 'monteur'),
  '42501', 'niet_toegestaan', 'monteur A kan geen lid toevoegen'
);
select throws_ok(
  format('select public.wijzig_lid(%L, %L, %L, false)', '11111111-1111-4111-8111-111111111111', 'cccccccc-0000-4000-8000-000000000001', 'monteur'),
  '42501', 'niet_toegestaan', 'monteur A kan geen lid wijzigen'
);
reset role;

-- 3. Planner A: ziet alles in A, keurt goed/af, beheert geen leden en wijzigt geen andermans inhoud.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select is((select count(*) from public.werkbonnen), 101::bigint, 'planner A ziet alle 100 seedbonnen plus de zojuist aangemaakte bon van A');
select is((select count(*) from public.werkbonnen where bedrijf_id = '22222222-2222-4222-8222-222222222222'), 0::bigint, 'planner A ziet geen bonnen van B');
select is((select count(*) from public.lidmaatschappen), 1::bigint, 'planner A ziet alleen eigen lidmaatschap, geen ledenbeheer');

with u as (
  update public.werkbonnen set klant = 'Stiekem'
  where id = current_setting('test.twee_concept')::uuid
  returning 1
)
select is((select count(*) from u), 0::bigint, 'planner A kan inhoud van andermans bon niet wijzigen');

select throws_ok(
  format('select public.voeg_lid_toe(%L, %L, %L)', '11111111-1111-4111-8111-111111111111', 'monteur-b@werkbon.test', 'monteur'),
  '42501', 'niet_toegestaan', 'planner A kan geen lid toevoegen'
);
select throws_ok(
  format('select public.wijzig_lid(%L, %L, %L, false)', '11111111-1111-4111-8111-111111111111', 'cccccccc-0000-4000-8000-000000000001', 'monteur'),
  '42501', 'niet_toegestaan', 'planner A kan geen lid wijzigen'
);

select lives_ok(
  format('select public.beoordeel_werkbon(%L, true, null)', current_setting('test.planner_ingediend_1')),
  'planner A keurt een ingediende bon goed'
);
select is((select status::text from public.werkbonnen where id = current_setting('test.planner_ingediend_1')::uuid), 'goedgekeurd', 'bon is goedgekeurd');
select is((select beoordeeld_door from public.werkbonnen where id = current_setting('test.planner_ingediend_1')::uuid), 'aaaaaaaa-0000-4000-8000-000000000002'::uuid, 'keurder is vastgelegd');

select throws_ok(
  format('select public.beoordeel_werkbon(%L, false, %L)', current_setting('test.planner_ingediend_2'), '   '),
  '22023', 'reden_verplicht', 'afwijzen zonder reden wordt geweigerd'
);
select lives_ok(
  format('select public.beoordeel_werkbon(%L, false, %L)', current_setting('test.planner_ingediend_2'), 'Foto ontbreekt'),
  'planner A wijst een ingediende bon af met reden'
);
select is((select status::text from public.werkbonnen where id = current_setting('test.planner_ingediend_2')::uuid), 'afgewezen', 'bon is afgewezen');
select is((select afwijzingsreden from public.werkbonnen where id = current_setting('test.planner_ingediend_2')::uuid), 'Foto ontbreekt', 'reden is opgeslagen');

select throws_ok(
  format('select public.beoordeel_werkbon(%L, true, null)', current_setting('test.planner_ingediend_1')),
  'P0001', 'ongeldige_status', 'een goedgekeurde bon kan niet opnieuw worden beoordeeld'
);
select throws_ok(
  format('select public.beoordeel_werkbon(%L, true, null)', current_setting('test.monteur_concept')),
  'P0001', 'ongeldige_status', 'een concept kan niet worden goedgekeurd'
);
select throws_ok(
  format('select public.beoordeel_werkbon(%L, null, null)', current_setting('test.planner_ingediend_2')),
  '22023', 'ongeldige_beoordeling', 'een lege beoordeling wordt geweigerd'
);
reset role;

-- 4. Eigenaar A: mag goedkeuren, leden beheren en de laatste eigenaar niet weghalen.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000003');
select is((select count(*) from public.werkbonnen), 101::bigint, 'eigenaar A ziet alle 100 seedbonnen plus de nieuw aangemaakte bon van A');
select is((select count(*) from public.lidmaatschappen), 4::bigint, 'eigenaar A ziet alle vier leden van A');
select lives_ok(
  format('select public.beoordeel_werkbon(%L, true, null)', current_setting('test.owner_ingediend')),
  'eigenaar A keurt een ingediende bon goed'
);
select lives_ok(
  format('select public.voeg_lid_toe(%L, %L, %L)', '11111111-1111-4111-8111-111111111111', 'monteur-b@werkbon.test', 'monteur'),
  'eigenaar A voegt monteur B toe aan A'
);
select is((
  select rol::text from public.lidmaatschappen
  where bedrijf_id = '11111111-1111-4111-8111-111111111111'
    and user_id = 'bbbbbbbb-0000-4000-8000-000000000001'
), 'monteur', 'nieuw lid heeft rol monteur');
select lives_ok(
  format('select public.wijzig_lid(%L, %L, %L, false)', '11111111-1111-4111-8111-111111111111', 'bbbbbbbb-0000-4000-8000-000000000001', 'planner'),
  'eigenaar A wijzigt en deactiveert een lid'
);
select is((
  select actief from public.lidmaatschappen
  where bedrijf_id = '11111111-1111-4111-8111-111111111111'
    and user_id = 'bbbbbbbb-0000-4000-8000-000000000001'
), false, 'gedeactiveerd lid staat op actief = false');
select is((
  select count(*) from public.profielen
  where id = 'bbbbbbbb-0000-4000-8000-000000000001'
), 1::bigint, 'eigenaar blijft het profiel van een gedeactiveerd lid zien');

select throws_ok(
  format('select public.wijzig_lid(%L, %L, %L, true)', '11111111-1111-4111-8111-111111111111', 'aaaaaaaa-0000-4000-8000-000000000003', 'planner'),
  'P0001', 'laatste_eigenaar', 'de laatste actieve eigenaar kan niet worden gedegradeerd'
);
select throws_ok(
  format('select public.wijzig_lid(%L, %L, %L, %L)', '11111111-1111-4111-8111-111111111111', 'aaaaaaaa-0000-4000-8000-000000000003', 'eigenaar', false),
  'P0001', 'laatste_eigenaar', 'de laatste actieve eigenaar kan niet worden gedeactiveerd'
);
select throws_ok(
  format('select public.voeg_lid_toe(%L, %L, %L)', '11111111-1111-4111-8111-111111111111', 'eigenaar-a@werkbon.test', 'monteur'),
  'P0001', 'laatste_eigenaar', 'de laatste actieve eigenaar kan niet via lid toevoegen worden gedegradeerd'
);
select throws_ok(
  format('select public.wijzig_lid(%L, %L, %L, true)', '22222222-2222-4222-8222-222222222222', 'bbbbbbbb-0000-4000-8000-000000000002', 'monteur'),
  '42501', 'niet_toegestaan', 'eigenaar A kan geen lid van B wijzigen'
);
select throws_ok(
  format('select public.voeg_lid_toe(%L, %L, %L)', '22222222-2222-4222-8222-222222222222', 'monteur-a@werkbon.test', 'monteur'),
  '42501', 'niet_toegestaan', 'eigenaar A kan geen leden aan B toevoegen'
);
select throws_ok(
  format('select public.voeg_lid_toe(%L, %L, %L)', '11111111-1111-4111-8111-111111111111', 'bestaat-niet@werkbon.test', 'monteur'),
  'P0002', 'lid_niet_toegevoegd', 'onbekend e-mailadres wordt met een algemene fout geweigerd'
);
reset role;

-- 4b. Een onbevestigd account telt niet als bestaand account tot het e-mailadres bevestigd is.
insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
)
values (
  '00000000-0000-0000-0000-000000000000', 'dddddddd-0000-4000-8000-000000000001', 'authenticated', 'authenticated',
  'onbevestigd@werkbon.test', '', null, '{"provider":"email","providers":["email"]}', '{"naam":"Onbevestigd"}', now(), now()
);

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000003');
select throws_ok(
  format('select public.voeg_lid_toe(%L, %L, %L)', '11111111-1111-4111-8111-111111111111', 'onbevestigd@werkbon.test', 'monteur'),
  'P0002', 'lid_niet_toegevoegd', 'een onbevestigd account kan niet aan een bedrijf worden toegevoegd'
);
reset role;

update auth.users set email_confirmed_at = now()
where id = 'dddddddd-0000-4000-8000-000000000001';

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000003');
select lives_ok(
  format('select public.voeg_lid_toe(%L, %L, %L)', '11111111-1111-4111-8111-111111111111', 'onbevestigd@werkbon.test', 'monteur'),
  'een bevestigd account kan wel worden toegevoegd'
);
select is((
  select count(*) from public.lidmaatschappen
  where bedrijf_id = '11111111-1111-4111-8111-111111111111'
    and user_id = 'dddddddd-0000-4000-8000-000000000001'
), 1::bigint, 'het bevestigde account is lid geworden van A');
reset role;

-- 4c. Een gedeactiveerd lid is onzichtbaar voor gewone leden, maar niet voor de eigenaar.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select is((
  select count(*) from public.profielen
  where id = 'bbbbbbbb-0000-4000-8000-000000000001'
), 0::bigint, 'monteur A ziet het profiel van een gedeactiveerd lid in A niet');
reset role;

-- 4d. E-mailwijziging in Auth werkt door naar het profiel en naar lid toevoegen.
update auth.users set email = 'milo-gewijzigd@werkbon.test'
where id = 'bbbbbbbb-0000-4000-8000-000000000001';
select is((
  select email from public.profielen
  where id = 'bbbbbbbb-0000-4000-8000-000000000001'
), 'milo-gewijzigd@werkbon.test', 'profiel-email volgt een wijziging in auth.users');
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000003');
select lives_ok(
  format('select public.voeg_lid_toe(%L, %L, %L)', '11111111-1111-4111-8111-111111111111', 'milo-gewijzigd@werkbon.test', 'monteur'),
  'eigenaar A kan het gewijzigde e-mailadres toevoegen'
);
select is((
  select actief from public.lidmaatschappen
  where bedrijf_id = '11111111-1111-4111-8111-111111111111'
    and user_id = 'bbbbbbbb-0000-4000-8000-000000000001'
), true, 'bestaand lid is via het nieuwe e-mailadres opnieuw geactiveerd');
reset role;

-- 5. Twee bedrijven: Tessa is monteur in A en planner in B.
select pg_temp.als('cccccccc-0000-4000-8000-000000000001');
select is((select count(*) from public.werkbonnen where bedrijf_id = '11111111-1111-4111-8111-111111111111'), 10::bigint, 'Tessa ziet in A alleen haar eigen 10 bonnen');
select is((select count(*) from public.werkbonnen where bedrijf_id = '22222222-2222-4222-8222-222222222222'), 100::bigint, 'Tessa ziet in B alle 100 seedbonnen als planner');
select set_config('test.twee_nieuw_b', public.maak_werkbon('22222222-2222-4222-8222-222222222222', 'Nieuwe klant B', '')::text, true);
select lives_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.twee_nieuw_b')),
  'Tessa kan in B een bon inleveren'
);
select lives_ok(
  format('select public.beoordeel_werkbon(%L, true, null)', current_setting('test.twee_nieuw_b')),
  'Tessa kan in B haar eigen ingediende bon goedkeuren als planner'
);
select throws_ok(
  format('select public.beoordeel_werkbon(%L, true, null)', current_setting('test.twee_concept')),
  '42501', 'niet_toegestaan', 'Tessa kan in A niet goedkeuren als monteur'
);
select throws_ok(
  format('select public.maak_werkbon(%L, %L, %L)', '33333333-3333-4333-8333-333333333333', 'Onbekend bedrijf', ''),
  '42501', 'niet_toegestaan', 'Tessa kan geen bon in een onbekend bedrijf aanmaken'
);
reset role;

-- 6. Lidmaatschap wordt ingetrokken terwijl de gebruiker is ingelogd.
update public.lidmaatschappen
set actief = false
where bedrijf_id = '11111111-1111-4111-8111-111111111111'
  and user_id = 'cccccccc-0000-4000-8000-000000000001';

select pg_temp.als('cccccccc-0000-4000-8000-000000000001');
select is((select count(*) from public.werkbonnen where bedrijf_id = '11111111-1111-4111-8111-111111111111'), 0::bigint, 'ingetrokken lid ziet geen bonnen meer in A');
select is((select count(*) from public.werkbonnen where bedrijf_id = '22222222-2222-4222-8222-222222222222'), 101::bigint, 'ingetrokken lid behoudt toegang tot B');
select throws_ok(
  format('select public.maak_werkbon(%L, %L, %L)', '11111111-1111-4111-8111-111111111111', 'Na ontslag', ''),
  '42501', 'niet_toegestaan', 'ingetrokken lid kan geen bon meer aanmaken in A'
);
reset role;

-- 7. Planner A raadt het UUID van een bon in B en probeert die te lezen of te keuren.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select is((select count(*) from public.werkbonnen where id = current_setting('test.b_ingediend')::uuid), 0::bigint, 'UUID van B levert planner A geen rij op');
select throws_ok(
  format('select public.beoordeel_werkbon(%L, true, null)', current_setting('test.b_ingediend')),
  '42501', 'niet_toegestaan', 'planner A kan bon in B niet keuren via UUID'
);
select throws_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.b_ingediend')),
  '42501', 'niet_toegestaan', 'planner A kan bon in B niet inleveren via UUID'
);
reset role;

select * from finish();
rollback;
