begin;
select plan(45);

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

-- Vaste rij uit de seed voor de cel "bewerken/inleveren door iemand anders".
select set_config('test.monteur_concept', (
  select id::text from public.werkbonnen
  where bedrijf_id = '11111111-1111-4111-8111-111111111111'
    and aangemaakt_door = 'aaaaaaaa-0000-4000-8000-000000000001'
    and status = 'concept'
  order by klant limit 1
), true);

-- 1. Rolwaarde: alleen de drie vaste waarden uit het enum zijn toegestaan.
select is(
  (
    select string_agg(e.enumlabel, ', ' order by e.enumsortorder)
    from pg_catalog.pg_enum e
    join pg_catalog.pg_type t on t.oid = e.enumtypid
    join pg_catalog.pg_namespace n on n.oid = t.typnamespace
    where n.nspname = 'public' and t.typname = 'rol'
  ),
  'monteur, planner, eigenaar',
  '[ROL] rol is een enum met precies drie vaste waarden'
);

select throws_ok(
  $q$insert into public.lidmaatschappen (bedrijf_id, user_id, rol)
     values ('11111111-1111-4111-8111-111111111111', 'bbbbbbbb-0000-4000-8000-000000000001', 'admin')$q$,
  '22P02', null,
  '[ROL] een ongeldige rolwaarde wordt door de database geweigerd'
);

select throws_ok(
  $q$insert into public.lidmaatschappen (bedrijf_id, user_id, rol)
     values ('11111111-1111-4111-8111-111111111111', 'bbbbbbbb-0000-4000-8000-000000000001', null)$q$,
  '23502', null,
  '[ROL] een lege rolwaarde wordt door de database geweigerd'
);

-- 2. Anon: acties die in 001 nog niet als weigering waren getest.
select pg_temp.als_anon();

select throws_ok(
  $q$select public.dien_werkbon_in('00000000-0000-4000-8000-000000000001')$q$,
  '42501', null,
  '[ANON-INLEVEREN] anon kan geen bon inleveren'
);

select throws_ok(
  $q$update public.werkbonnen set klant = 'Anon' where id = '00000000-0000-4000-8000-000000000001'$q$,
  '42501', null,
  '[ANON-BEWERKEN] anon kan geen boninhoud bewerken'
);

select throws_ok(
  $q$select public.voeg_lid_toe('11111111-1111-4111-8111-111111111111', 'monteur-b@werkbon.test', 'monteur')$q$,
  '42501', null,
  '[ANON-LEDEN] anon kan geen lid toevoegen'
);

select throws_ok(
  $q$select public.wijzig_lid('11111111-1111-4111-8111-111111111111', 'aaaaaaaa-0000-4000-8000-000000000001', 'eigenaar', true)$q$,
  '42501', null,
  '[ANON-LEDEN] anon kan geen lid wijzigen'
);

select throws_ok(
  $q$insert into public.lidmaatschappen (bedrijf_id, user_id, rol)
     values ('11111111-1111-4111-8111-111111111111', 'bbbbbbbb-0000-4000-8000-000000000001', 'monteur')$q$,
  '42501', null,
  '[ANON-LEDEN] anon kan geen lidmaatschap direct invoegen'
);

select throws_ok(
  $q$update public.lidmaatschappen set rol = 'eigenaar'$q$,
  '42501', null,
  '[ANON-LEDEN] anon kan geen lidmaatschap direct wijzigen'
);

reset role;

-- 3. Monteur: eigen rol wijzigen via directe update en via beide beheer-RPC's.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');

select throws_ok(
  $q$update public.lidmaatschappen set rol = 'eigenaar'
     where bedrijf_id = '11111111-1111-4111-8111-111111111111'
       and user_id = 'aaaaaaaa-0000-4000-8000-000000000001'$q$,
  '42501', null,
  '[MON-LEDEN] monteur A kan eigen rol niet via een directe update wijzigen'
);

select throws_ok(
  $q$select public.wijzig_lid(
       '11111111-1111-4111-8111-111111111111',
       'aaaaaaaa-0000-4000-8000-000000000001',
       'eigenaar', true)$q$,
  '42501', 'niet_toegestaan',
  '[MON-LEDEN] monteur A kan eigen rol niet via wijzig_lid wijzigen'
);

select throws_ok(
  $q$select public.voeg_lid_toe(
       '11111111-1111-4111-8111-111111111111',
       'monteur-a@werkbon.test', 'eigenaar')$q$,
  '42501', 'niet_toegestaan',
  '[MON-LEDEN] monteur A kan eigen rol niet via voeg_lid_toe wijzigen'
);

select is(
  (
    select rol::text from public.lidmaatschappen
    where bedrijf_id = '11111111-1111-4111-8111-111111111111'
      and user_id = 'aaaaaaaa-0000-4000-8000-000000000001'
  ),
  'monteur',
  '[MON-LEDEN] monteur A heeft na de pogingen nog steeds de rol monteur'
);

reset role;

-- 4. Planner A: kan geen lid van B worden of maken, ook niet via directe API.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');

select throws_ok(
  $q$select public.voeg_lid_toe(
       '22222222-2222-4222-8222-222222222222',
       'planner-a@werkbon.test', 'monteur')$q$,
  '42501', 'niet_toegestaan',
  '[PLAN-LEDEN] planner A kan zichzelf niet als lid aan B toevoegen'
);

select throws_ok(
  $q$select public.voeg_lid_toe(
       '22222222-2222-4222-8222-222222222222',
       'monteur-a@werkbon.test', 'monteur')$q$,
  '42501', 'niet_toegestaan',
  '[PLAN-LEDEN] planner A kan geen ander lid aan B toevoegen'
);

select throws_ok(
  $q$select public.wijzig_lid(
       '22222222-2222-4222-8222-222222222222',
       'bbbbbbbb-0000-4000-8000-000000000001',
       'planner', true)$q$,
  '42501', 'niet_toegestaan',
  '[PLAN-LEDEN] planner A kan geen lid van B wijzigen'
);

select throws_ok(
  $q$insert into public.lidmaatschappen (bedrijf_id, user_id, rol)
     values ('22222222-2222-4222-8222-222222222222', 'aaaaaaaa-0000-4000-8000-000000000002', 'monteur')$q$,
  '42501', null,
  '[PLAN-LEDEN] planner A kan zichzelf niet direct lid maken van B'
);

select throws_ok(
  $q$insert into public.lidmaatschappen (bedrijf_id, user_id, rol)
     values ('22222222-2222-4222-8222-222222222222', 'aaaaaaaa-0000-4000-8000-000000000001', 'monteur')$q$,
  '42501', null,
  '[PLAN-LEDEN] planner A kan een ander niet direct lid maken van B'
);

select throws_ok(
  $q$update public.lidmaatschappen set rol = 'eigenaar'
     where bedrijf_id = '11111111-1111-4111-8111-111111111111'
       and user_id = 'aaaaaaaa-0000-4000-8000-000000000002'$q$,
  '42501', null,
  '[PLAN-LEDEN] planner A kan de eigen rol niet direct wijzigen'
);

reset role;

select is(
  (
    select count(*) from public.lidmaatschappen
    where bedrijf_id = '22222222-2222-4222-8222-222222222222'
      and user_id in ('aaaaaaaa-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-000000000001')
  ),
  0::bigint,
  '[PLAN-LEDEN] planner A en monteur A zijn na de pogingen geen lid van B'
);

-- 5. Planner A: eigen bon aanmaken, concept bewerken en inleveren.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');

select lives_ok(
  $q$select set_config(
       'test.planner_bon',
       public.maak_werkbon(
         '11111111-1111-4111-8111-111111111111',
         'Planner eigen bon',
         'Concept van planner'
       )::text,
       true)$q$,
  '[PLAN-AANMAKEN] planner A maakt een eigen bon aan'
);

select lives_ok(
  format(
    'update public.werkbonnen set klant = %L, omschrijving = %L where id = %L',
    'Planner eigen bon aangepast', 'Aangepast concept', current_setting('test.planner_bon')
  ),
  '[PLAN-BEWERKEN] planner A bewerkt het eigen concept'
);

select is(
  (select klant from public.werkbonnen where id = current_setting('test.planner_bon')::uuid),
  'Planner eigen bon aangepast',
  '[PLAN-BEWERKEN] de wijziging van planner A is opgeslagen'
);

select throws_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.monteur_concept')),
  '42501', 'niet_toegestaan',
  '[PLAN-INLEVEREN] planner A kan het concept van een collega niet inleveren'
);

select lives_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.planner_bon')),
  '[PLAN-INLEVEREN] planner A levert het eigen concept in'
);

select is(
  (select status::text from public.werkbonnen where id = current_setting('test.planner_bon')::uuid),
  'ingediend',
  '[PLAN-INLEVEREN] de bon van planner A staat na inleveren op ingediend'
);

reset role;

-- 6. Eigenaar A wijst de bon van planner A af.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000003');

select lives_ok(
  format('select public.beoordeel_werkbon(%L, false, %L)', current_setting('test.planner_bon'), 'Graag aanvullen'),
  '[EIG-KEUREN] eigenaar A wijst een ingediende bon af met een reden'
);

select is(
  (select status::text from public.werkbonnen where id = current_setting('test.planner_bon')::uuid),
  'afgewezen',
  '[EIG-KEUREN] de afgewezen bon staat op afgewezen'
);

reset role;

-- 7. Planner A bewerkt en dient de eigen afgewezen bon opnieuw in.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');

select lives_ok(
  format(
    'update public.werkbonnen set omschrijving = %L where id = %L',
    'Aangevuld na afwijzing', current_setting('test.planner_bon')
  ),
  '[PLAN-BEWERKEN] planner A bewerkt de eigen afgewezen bon'
);

select is(
  (select omschrijving from public.werkbonnen where id = current_setting('test.planner_bon')::uuid),
  'Aangevuld na afwijzing',
  '[PLAN-BEWERKEN] de aanvulling op de afgewezen bon is opgeslagen'
);

select lives_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.planner_bon')),
  '[PLAN-INLEVEREN] planner A levert de eigen afgewezen bon opnieuw in'
);

select is(
  (select status::text from public.werkbonnen where id = current_setting('test.planner_bon')::uuid),
  'ingediend',
  '[PLAN-INLEVEREN] de opnieuw ingediende bon staat weer op ingediend'
);

reset role;

-- 8. Eigenaar A: eigen bon aanmaken, bewerken, inleveren en geen andermans inhoud wijzigen.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000003');

select lives_ok(
  $q$select set_config(
       'test.eigenaar_bon',
       public.maak_werkbon(
         '11111111-1111-4111-8111-111111111111',
         'Eigenaar eigen bon',
         'Concept van eigenaar'
       )::text,
       true)$q$,
  '[EIG-AANMAKEN] eigenaar A maakt een eigen bon aan'
);

select lives_ok(
  format(
    'update public.werkbonnen set klant = %L, omschrijving = %L where id = %L',
    'Eigenaar eigen bon aangepast', 'Aangepast door eigenaar', current_setting('test.eigenaar_bon')
  ),
  '[EIG-BEWERKEN] eigenaar A bewerkt het eigen concept'
);

select is(
  (select klant from public.werkbonnen where id = current_setting('test.eigenaar_bon')::uuid),
  'Eigenaar eigen bon aangepast',
  '[EIG-BEWERKEN] de wijziging van eigenaar A is opgeslagen'
);

with u as (
  update public.werkbonnen set klant = 'Gekaapt door eigenaar'
  where id = current_setting('test.monteur_concept')::uuid
  returning 1
)
select is((select count(*) from u), 0::bigint, '[EIG-BEWERKEN] eigenaar A kan het concept van een collega niet bewerken');

select lives_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.eigenaar_bon')),
  '[EIG-INLEVEREN] eigenaar A levert het eigen concept in'
);

select is(
  (select status::text from public.werkbonnen where id = current_setting('test.eigenaar_bon')::uuid),
  'ingediend',
  '[EIG-INLEVEREN] de bon van eigenaar A staat na inleveren op ingediend'
);

select throws_ok(
  $q$update public.lidmaatschappen set rol = 'planner'
     where bedrijf_id = '11111111-1111-4111-8111-111111111111'
       and user_id = 'aaaaaaaa-0000-4000-8000-000000000001'$q$,
  '42501', null,
  '[EIG-LEDEN] eigenaar A kan een lidmaatschap niet direct wijzigen'
);

select throws_ok(
  $q$insert into public.lidmaatschappen (bedrijf_id, user_id, rol)
     values ('11111111-1111-4111-8111-111111111111', 'bbbbbbbb-0000-4000-8000-000000000001', 'monteur')$q$,
  '42501', null,
  '[EIG-LEDEN] eigenaar A kan een lidmaatschap niet direct invoegen'
);

reset role;

-- 9. Planner A wijst de bon van eigenaar A af; eigenaar A bewerkt en dient opnieuw in.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');

select lives_ok(
  format('select public.beoordeel_werkbon(%L, false, %L)', current_setting('test.eigenaar_bon'), 'Nog niet compleet'),
  '[PLAN-KEUREN] planner A wijst de bon van eigenaar A af'
);

reset role;

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000003');

select lives_ok(
  format(
    'update public.werkbonnen set omschrijving = %L where id = %L',
    'Aangevuld door eigenaar na afwijzing', current_setting('test.eigenaar_bon')
  ),
  '[EIG-BEWERKEN] eigenaar A bewerkt de eigen afgewezen bon'
);

select is(
  (select omschrijving from public.werkbonnen where id = current_setting('test.eigenaar_bon')::uuid),
  'Aangevuld door eigenaar na afwijzing',
  '[EIG-BEWERKEN] de aanvulling van eigenaar A is opgeslagen'
);

select lives_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.eigenaar_bon')),
  '[EIG-INLEVEREN] eigenaar A levert de eigen afgewezen bon opnieuw in'
);

select is(
  (select status::text from public.werkbonnen where id = current_setting('test.eigenaar_bon')::uuid),
  'ingediend',
  '[EIG-INLEVEREN] de opnieuw ingediende bon van eigenaar A staat op ingediend'
);

select * from finish();
rollback;
