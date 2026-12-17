begin;
select plan(40);

create function pg_temp.als(p_user uuid) returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $$;

-- 1. Monteur maakt een concept, past het aan en levert het in.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select throws_ok(
  $q$select public.maak_werkbon('11111111-1111-4111-8111-111111111111', '   ', '')$q$,
  '22023', 'klant_verplicht', 'lege klant wordt geweigerd'
);
select throws_ok(
  $q$select public.maak_werkbon('11111111-1111-4111-8111-111111111111', null, '')$q$,
  '22023', 'klant_verplicht', 'null-klant wordt geweigerd'
);
select throws_ok(
  $q$select public.maak_werkbon('11111111-1111-4111-8111-111111111111', repeat('a', 161), '')$q$,
  '22023', 'klant_te_lang', 'klant van 161 tekens wordt geweigerd'
);
select throws_ok(
  $q$select public.maak_werkbon('11111111-1111-4111-8111-111111111111', 'Klant', repeat('x', 4001))$q$,
  '22023', 'omschrijving_te_lang', 'omschrijving van 4001 tekens wordt geweigerd'
);

select set_config('test.flow', public.maak_werkbon('11111111-1111-4111-8111-111111111111', 'Flowklant', 'Eerste omschrijving')::text, true);
select is((select status::text from public.werkbonnen where id = current_setting('test.flow')::uuid), 'concept', 'nieuwe bon is concept');
select is((select ingediend_door from public.werkbonnen where id = current_setting('test.flow')::uuid), null::uuid, 'concept heeft geen indiener');
select is((select beoordeeld_door from public.werkbonnen where id = current_setting('test.flow')::uuid), null::uuid, 'concept heeft geen keurder');

select lives_ok(
  format('update public.werkbonnen set klant = %L, omschrijving = %L where id = %L', 'Flowklant aangepast', 'Tweede omschrijving', current_setting('test.flow')),
  'monteur past eigen concept aan'
);
select is((select klant from public.werkbonnen where id = current_setting('test.flow')::uuid), 'Flowklant aangepast', 'aangepaste klant is opgeslagen');
select is((select omschrijving from public.werkbonnen where id = current_setting('test.flow')::uuid), 'Tweede omschrijving', 'aangepaste omschrijving is opgeslagen');
select throws_ok(
  format('update public.werkbonnen set klant = %L where id = %L', repeat('a', 161), current_setting('test.flow')),
  '23514', null, 'directe update met een te lange klant wordt door de database geweigerd'
);

select lives_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.flow')),
  'monteur levert concept in'
);
select is((select status::text from public.werkbonnen where id = current_setting('test.flow')::uuid), 'ingediend', 'bon staat op ingediend');
select is((select ingediend_door from public.werkbonnen where id = current_setting('test.flow')::uuid), 'aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'indiener is de monteur');
select ok((select ingediend_op is not null from public.werkbonnen where id = current_setting('test.flow')::uuid), 'ingediend_op is gevuld');

select throws_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.flow')),
  'P0001', 'ongeldige_status', 'een ingediende bon kan niet nogmaals worden ingediend'
);
select throws_ok(
  format('select public.dien_werkbon_in(%L)', gen_random_uuid()),
  '42501', 'niet_toegestaan', 'inleveren van onbekende bon geeft geen bestaansinformatie'
);
reset role;

-- 2. Planner wijst af zonder en met reden; daarna past monteur aan en dient opnieuw in.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.beoordeel_werkbon(%L, false, null)', current_setting('test.flow')),
  '22023', 'reden_verplicht', 'afwijzen zonder reden wordt geweigerd'
);
select throws_ok(
  format('select public.beoordeel_werkbon(%L, false, %L)', current_setting('test.flow'), '  '),
  '22023', 'reden_verplicht', 'afwijzen met alleen spaties wordt geweigerd'
);
select throws_ok(
  $q$select public.beoordeel_werkbon((select id from public.werkbonnen where status = 'ingediend' limit 1), false, repeat('x', 1001))$q$,
  '22023', 'reden_te_lang', 'afwijzingsreden van 1001 tekens wordt geweigerd'
);
select lives_ok(
  format('select public.beoordeel_werkbon(%L, false, %L)', current_setting('test.flow'), 'Onvolledig ingevuld'),
  'planner wijst af met reden'
);
select is((select status::text from public.werkbonnen where id = current_setting('test.flow')::uuid), 'afgewezen', 'bon staat op afgewezen');
select is((select afwijzingsreden from public.werkbonnen where id = current_setting('test.flow')::uuid), 'Onvolledig ingevuld', 'afwijzingsreden is opgeslagen');
select is((select beoordeeld_door from public.werkbonnen where id = current_setting('test.flow')::uuid), 'aaaaaaaa-0000-4000-8000-000000000002'::uuid, 'keurder is de planner');
select ok((select beoordeeld_op is not null from public.werkbonnen where id = current_setting('test.flow')::uuid), 'beoordeeld_op is gevuld');
select throws_ok(
  format('select public.beoordeel_werkbon(%L, true, null)', current_setting('test.flow')),
  'P0001', 'ongeldige_status', 'een afgewezen bon kan niet direct worden goedgekeurd'
);
reset role;

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select lives_ok(
  format('update public.werkbonnen set omschrijving = %L where id = %L', 'Aangevulde omschrijving', current_setting('test.flow')),
  'monteur past afgewezen bon aan'
);
select lives_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.flow')),
  'monteur dient afgewezen bon opnieuw in'
);
select is((select status::text from public.werkbonnen where id = current_setting('test.flow')::uuid), 'ingediend', 'bon staat opnieuw op ingediend');
select is((select afwijzingsreden from public.werkbonnen where id = current_setting('test.flow')::uuid), null::text, 'oude afwijzingsreden is gewist');
select is((select beoordeeld_door from public.werkbonnen where id = current_setting('test.flow')::uuid), null::uuid, 'oude keurder is gewist');
select is((select omschrijving from public.werkbonnen where id = current_setting('test.flow')::uuid), 'Aangevulde omschrijving', 'aanvulling is bewaard');
reset role;

-- 3. Planner keurt goed; daarna is de bon vergrendeld.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select lives_ok(
  format('select public.beoordeel_werkbon(%L, true, %L)', current_setting('test.flow'), 'mag genegeerd worden'),
  'planner keurt goed'
);
select is((select status::text from public.werkbonnen where id = current_setting('test.flow')::uuid), 'goedgekeurd', 'bon staat op goedgekeurd');
select is((select afwijzingsreden from public.werkbonnen where id = current_setting('test.flow')::uuid), null::text, 'goedkeuren laat geen afwijzingsreden achter');
select throws_ok(
  format('select public.beoordeel_werkbon(%L, false, %L)', current_setting('test.flow'), 'Toch niet'),
  'P0001', 'ongeldige_status', 'een goedgekeurde bon kan niet worden afgewezen'
);
select throws_ok(
  format('select public.beoordeel_werkbon(%L, true, null)', gen_random_uuid()),
  '42501', 'niet_toegestaan', 'beoordelen van onbekende bon geeft geen bestaansinformatie'
);
reset role;

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
with u as (
  update public.werkbonnen set klant = 'Na goedkeuring' where id = current_setting('test.flow')::uuid returning 1
)
select is((select count(*) from u), 0::bigint, 'monteur kan goedgekeurde bon niet meer wijzigen');
reset role;

-- 4. Database-integriteit: een auteur uit een ander bedrijf kan er niet in worden gezet.
select throws_ok(
  $q$insert into public.werkbonnen (bedrijf_id, klant, aangemaakt_door)
     values ('11111111-1111-4111-8111-111111111111', 'Cross-tenant', 'bbbbbbbb-0000-4000-8000-000000000001')$q$,
  '23503', null, 'auteur moet lid zijn van hetzelfde bedrijf'
);
select throws_ok(
  $q$insert into public.werkbonnen (bedrijf_id, klant, aangemaakt_door, beoordeeld_door)
     values ('11111111-1111-4111-8111-111111111111', 'Cross-tenant', 'aaaaaaaa-0000-4000-8000-000000000001', 'bbbbbbbb-0000-4000-8000-000000000002')$q$,
  '23503', null, 'keurder moet lid zijn van hetzelfde bedrijf'
);

select * from finish();
rollback;
