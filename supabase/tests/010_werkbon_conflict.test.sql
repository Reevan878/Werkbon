begin;
select plan(46);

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

-- Vaste accounts en bedrijven uit de seed.
-- monteur A: aaaaaaaa-0000-4000-8000-000000000001
-- planner A: aaaaaaaa-0000-4000-8000-000000000002
-- monteur B: bbbbbbbb-0000-4000-8000-000000000001
-- bedrijf A: 11111111-1111-4111-8111-111111111111

-- 1. De opslagfunctie is afgeschermd en heeft een vaste lege search_path.
select ok(
  (select prosecdef from pg_proc where oid = 'public.bewaar_werkbon(uuid, integer, text, text, numeric, text)'::regprocedure),
  'bewaar_werkbon is security definer'
);

select ok(
  (select proconfig @> array['search_path=""']::text[]
   from pg_proc where oid = 'public.bewaar_werkbon(uuid, integer, text, text, numeric, text)'::regprocedure),
  'bewaar_werkbon heeft search_path op een lege waarde'
);

select ok(
  has_function_privilege('authenticated', 'public.bewaar_werkbon(uuid, integer, text, text, numeric, text)', 'execute'),
  'authenticated heeft execute-recht op bewaar_werkbon'
);

select ok(
  not has_function_privilege('anon', 'public.bewaar_werkbon(uuid, integer, text, text, numeric, text)', 'execute'),
  'anon heeft geen execute-recht op bewaar_werkbon'
);

select pg_temp.als_anon();
select throws_ok(
  $q$select public.bewaar_werkbon(
    gen_random_uuid(), 1, 'Klant', '', 1, ''
  )$q$,
  '42501',
  null,
  'anon kan bewaar_werkbon niet aanroepen'
);
reset role;

-- 2. Alleen de app gewijzigd: de juiste basisversie wordt geaccepteerd.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select set_config(
  'test.bon',
  public.maak_werkbon('11111111-1111-4111-8111-111111111111', 'Conflictklant', 'Beginsituatie')::text,
  true
);
select is(
  (select versie from public.werkbonnen where id = current_setting('test.bon')::uuid),
  1,
  'een nieuwe bon begint op versie 1'
);

select is(
  public.bewaar_werkbon(
    current_setting('test.bon')::uuid,
    1,
    '  Klant na opslaan  ',
    'Omschrijving na opslaan',
    2.50,
    'Materiaal na opslaan'
  ),
  2,
  'opslaan met de huidige versie geeft versie 2 terug'
);

select is(
  (select klant from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'Klant na opslaan',
  'de klant is getrimd opgeslagen'
);

select is(
  (select omschrijving from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'Omschrijving na opslaan',
  'de omschrijving is opgeslagen'
);

select is(
  (select uren from public.werkbonnen where id = current_setting('test.bon')::uuid),
  2.50::numeric,
  'de uren zijn opgeslagen'
);

select is(
  (select materiaal from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'Materiaal na opslaan',
  'het materiaal is opgeslagen'
);

select is(
  (select versie from public.werkbonnen where id = current_setting('test.bon')::uuid),
  2,
  'de versie staat na opslaan op 2'
);

select is(
  (select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'concept',
  'opslaan laat de status concept'
);

-- Ook een wijziging via het bestaande directe pad verhoogt de versie.
update public.werkbonnen
set omschrijving = 'Gewijzigd op de server'
where id = current_setting('test.bon')::uuid;

select is(
  (select versie from public.werkbonnen where id = current_setting('test.bon')::uuid),
  3,
  'een wijziging op de server verhoogt de versie naar 3'
);

select throws_ok(
  format(
    'select public.bewaar_werkbon(%L, %s, %L, %L, %s, %L)',
    current_setting('test.bon'), 2, 'Oude klant', 'Oude omschrijving', 1, 'Oud materiaal'
  ),
  'P0001',
  'conflict',
  'een oude basisversie wordt als conflict geweigerd'
);

select is(
  (select omschrijving from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'Gewijzigd op de server',
  'de serverwijziging blijft na een conflict staan'
);

select is(
  public.bewaar_werkbon(
    current_setting('test.bon')::uuid, 3, 'Klant versie 3', 'Omschrijving versie 3', 3.25, 'Materiaal versie 3'
  ),
  4,
  'opslaan met de nieuwste versie lukt en geeft versie 4 terug'
);

-- 3. Alleen de server gewijzigd: statuswijzigingen maken de oude appversie ongeldig.
select public.dien_werkbon_in(current_setting('test.bon')::uuid);
select is(
  (select versie from public.werkbonnen where id = current_setting('test.bon')::uuid),
  5,
  'inleveren verhoogt de versie naar 5'
);

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select public.zet_werkbon_terug(current_setting('test.bon')::uuid, 'Aanvulling nodig');
select is(
  (select versie from public.werkbonnen where id = current_setting('test.bon')::uuid),
  6,
  'terugzetten naar concept verhoogt de versie naar 6'
);

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select throws_ok(
  format(
    'select public.bewaar_werkbon(%L, %s, %L, %L, %s, %L)',
    current_setting('test.bon'), 4, 'Stale klant', 'Stale omschrijving', 9, 'Stale materiaal'
  ),
  'P0001',
  'conflict',
  'een oude appversie wordt geweigerd nadat de planner de bon heeft teruggezet'
);

select is(
  (select omschrijving from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'Omschrijving versie 3',
  'de oude appversie overschrijft de bon niet'
);

select is(
  (select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'concept',
  'de status blijft concept na het geweigerde opslaan'
);

select is(
  (select count(*) from public.werkbon_overgangen where werkbon_id = current_setting('test.bon')::uuid),
  2::bigint,
  'een geweigerde opslag voegt geen regel aan de statusgeschiedenis toe'
);

select is(
  public.bewaar_werkbon(
    current_setting('test.bon')::uuid, 6, 'Klant na herladen', 'Omschrijving na herladen', 4, 'Materiaal na herladen'
  ),
  7,
  'na herladen opslaan met de actuele versie lukt en geeft versie 7 terug'
);

-- 4. Een ingediende, goedgekeurde of gefactureerde bon is altijd vergrendeld.
select public.dien_werkbon_in(current_setting('test.bon')::uuid);
select is(
  (select versie from public.werkbonnen where id = current_setting('test.bon')::uuid),
  8,
  'opnieuw inleveren verhoogt de versie naar 8'
);

select throws_ok(
  format(
    'select public.bewaar_werkbon(%L, %s, %L, %L, %s, %L)',
    current_setting('test.bon'), 8, 'Klant bij ingediend', 'Omschrijving bij ingediend', 8, 'Materiaal bij ingediend'
  ),
  'P0001',
  'conflict',
  'een ingediende bon wordt geweigerd, ook met het juiste versienummer'
);

select is(
  (select omschrijving from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'Omschrijving na herladen',
  'een ingediende bon houdt de oorspronkelijke omschrijving'
);

select is(
  (select versie from public.werkbonnen where id = current_setting('test.bon')::uuid),
  8,
  'een geweigerde opslag op een ingediende bon laat de versie staan'
);

select is(
  (select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'ingediend',
  'een geweigerde opslag op een ingediende bon laat de status staan'
);

select is(
  (select count(*) from public.werkbon_overgangen where werkbon_id = current_setting('test.bon')::uuid),
  3::bigint,
  'een geweigerde opslag op een ingediende bon voegt geen geschiedenis toe'
);

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select public.beoordeel_werkbon(current_setting('test.bon')::uuid, true, null);
select is(
  (select versie from public.werkbonnen where id = current_setting('test.bon')::uuid),
  9,
  'goedkeuren verhoogt de versie naar 9'
);

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select throws_ok(
  format(
    'select public.bewaar_werkbon(%L, %s, %L, %L, %s, %L)',
    current_setting('test.bon'), 9, 'Klant bij goedgekeurd', '', 8, ''
  ),
  'P0001',
  'conflict',
  'een goedgekeurde bon wordt geweigerd, ook met het juiste versienummer'
);

select is(
  (select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'goedgekeurd',
  'de goedgekeurde status blijft staan'
);

select is(
  (select versie from public.werkbonnen where id = current_setting('test.bon')::uuid),
  9,
  'de goedgekeurde bon houdt versie 9'
);

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select public.factureer_werkbon(current_setting('test.bon')::uuid);
select is(
  (select versie from public.werkbonnen where id = current_setting('test.bon')::uuid),
  10,
  'factureren verhoogt de versie naar 10'
);

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select throws_ok(
  format(
    'select public.bewaar_werkbon(%L, %s, %L, %L, %s, %L)',
    current_setting('test.bon'), 10, 'Klant bij gefactureerd', '', 8, ''
  ),
  'P0001',
  'conflict',
  'een gefactureerde bon wordt geweigerd, ook met het juiste versienummer'
);

select is(
  (select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'gefactureerd',
  'de gefactureerde status blijft staan'
);

select is(
  (select versie from public.werkbonnen where id = current_setting('test.bon')::uuid),
  10,
  'de gefactureerde bon houdt versie 10'
);

-- 5. Alleen de auteur in het eigen bedrijf mag opslaan.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select set_config(
  'test.rechten',
  public.maak_werkbon('11111111-1111-4111-8111-111111111111', 'Rechtenklant', 'Rechtenomschrijving')::text,
  true
);
select is(
  (select versie from public.werkbonnen where id = current_setting('test.rechten')::uuid),
  1,
  'de bon voor de rechtencontrole begint op versie 1'
);

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format(
    'select public.bewaar_werkbon(%L, %s, %L, %L, %s, %L)',
    current_setting('test.rechten'), 1, 'Plannerklant', '', 1, ''
  ),
  '42501',
  'niet_toegestaan',
  'de planner mag de bonvelden van de monteur niet opslaan'
);

select is(
  (select versie from public.werkbonnen where id = current_setting('test.rechten')::uuid),
  1,
  'de geweigerde planneropslag laat de versie staan'
);

select pg_temp.als('bbbbbbbb-0000-4000-8000-000000000001');
select throws_ok(
  format(
    'select public.bewaar_werkbon(%L, %s, %L, %L, %s, %L)',
    current_setting('test.rechten'), 1, 'Monteur B klant', '', 1, ''
  ),
  '42501',
  'niet_toegestaan',
  'een monteur uit een ander bedrijf mag niet opslaan'
);

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select throws_ok(
  format(
    'select public.bewaar_werkbon(%L, %s, %L, %L, %s, %L)',
    gen_random_uuid(), 1, 'Onbekende klant', '', 1, ''
  ),
  '42501',
  'niet_toegestaan',
  'een onbekende bon geeft dezelfde toegangsfout'
);

-- 6. Ongeldige invoer wordt geweigerd zonder de versie te verhogen.
select throws_ok(
  format(
    'select public.bewaar_werkbon(%L, %s, %L, %L, %s, %L)',
    current_setting('test.rechten'), 1, '   ', '', 1, ''
  ),
  '22023',
  'klant_verplicht',
  'een lege klant wordt geweigerd'
);

select throws_ok(
  format(
    'select public.bewaar_werkbon(%L, %s, %L, %L, %s, %L)',
    current_setting('test.rechten'), 1, 'Klant', '', 1.234, ''
  ),
  '22023',
  'uren_ongeldig',
  'uren met drie decimalen worden geweigerd'
);

select is(
  (select versie from public.werkbonnen where id = current_setting('test.rechten')::uuid),
  1,
  'een geweigerde ongeldige opslag laat de versie op 1'
);

select * from finish();
rollback;
