begin;
select plan(18);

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
-- twee:      cccccccc-0000-4000-8000-000000000001 (monteur A, planner B)
-- bedrijf A: 11111111-1111-4111-8111-111111111111
-- bedrijf B: 22222222-2222-4222-8222-222222222222

-- 1. De functie is afgeschermd en heeft een vaste lege search_path.
select ok(
  (select prosecdef from pg_proc where oid = 'public.maak_werkbon_met_id(uuid, uuid, text, text)'::regprocedure),
  'maak_werkbon_met_id is security definer'
);

select ok(
  (select proconfig @> array['search_path=""']::text[]
   from pg_proc where oid = 'public.maak_werkbon_met_id(uuid, uuid, text, text)'::regprocedure),
  'maak_werkbon_met_id heeft search_path op een lege waarde'
);

select ok(
  has_function_privilege('authenticated', 'public.maak_werkbon_met_id(uuid, uuid, text, text)', 'execute'),
  'authenticated heeft execute-recht op maak_werkbon_met_id'
);

select ok(
  not has_function_privilege('anon', 'public.maak_werkbon_met_id(uuid, uuid, text, text)', 'execute'),
  'anon heeft geen execute-recht op maak_werkbon_met_id'
);

select pg_temp.als_anon();
select throws_ok(
  $q$select public.maak_werkbon_met_id(
    'dddddddd-0000-4000-8000-000000000001',
    '11111111-1111-4111-8111-111111111111',
    'Anon offline bon',
    ''
  )$q$,
  '42501',
  null,
  'anon kan maak_werkbon_met_id niet aanroepen'
);
reset role;

-- 2. Eerste aanroep maakt de bon met het gekozen id.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select is(
  public.maak_werkbon_met_id(
    'dddddddd-0000-4000-8000-000000000001',
    '11111111-1111-4111-8111-111111111111',
    '  Offline klant  ',
    'Werkzaamheden zonder verbinding.'
  ),
  'dddddddd-0000-4000-8000-000000000001'::uuid,
  'eerste aanroep geeft het vaste id terug'
);

select is(
  (select count(*) from public.werkbonnen where id = 'dddddddd-0000-4000-8000-000000000001'),
  1::bigint,
  'de bon staat precies één keer in de tabel'
);

-- 3. Dezelfde aanroep nog een keer (retry na een verloren antwoord) maakt niets nieuws aan.
select is(
  public.maak_werkbon_met_id(
    'dddddddd-0000-4000-8000-000000000001',
    '11111111-1111-4111-8111-111111111111',
    '  Offline klant  ',
    'Werkzaamheden zonder verbinding.'
  ),
  'dddddddd-0000-4000-8000-000000000001'::uuid,
  'tweede aanroep geeft hetzelfde id terug'
);

select is(
  (select count(*) from public.werkbonnen where id = 'dddddddd-0000-4000-8000-000000000001'),
  1::bigint,
  'twee keer versturen levert nog steeds één bon op'
);

select is(
  (select klant from public.werkbonnen where id = 'dddddddd-0000-4000-8000-000000000001'),
  'Offline klant',
  'de klantnaam is getrimd opgeslagen'
);

select is(
  (select omschrijving from public.werkbonnen where id = 'dddddddd-0000-4000-8000-000000000001'),
  'Werkzaamheden zonder verbinding.',
  'de omschrijving is opgeslagen'
);

select is(
  (select status::text from public.werkbonnen where id = 'dddddddd-0000-4000-8000-000000000001'),
  'concept',
  'de bon start als concept'
);

-- 4. Een bestaand id mag niet door iemand anders of in een ander bedrijf worden gebruikt.
reset role;
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  $q$select public.maak_werkbon_met_id(
    'dddddddd-0000-4000-8000-000000000001',
    '11111111-1111-4111-8111-111111111111',
    'Planner probeert hetzelfde id',
    ''
  )$q$,
  '23505',
  null,
  'planner A kan het id van monteur A niet overnemen'
);

reset role;
select pg_temp.als('bbbbbbbb-0000-4000-8000-000000000001');
select throws_ok(
  $q$select public.maak_werkbon_met_id(
    'dddddddd-0000-4000-8000-000000000001',
    '22222222-2222-4222-8222-222222222222',
    'Monteur B probeert hetzelfde id',
    ''
  )$q$,
  '23505',
  null,
  'monteur B kan het id van monteur A niet overnemen'
);

reset role;
select pg_temp.als('cccccccc-0000-4000-8000-000000000001');
select throws_ok(
  $q$select public.maak_werkbon_met_id(
    'dddddddd-0000-4000-8000-000000000001',
    '22222222-2222-4222-8222-222222222222',
    'Zelfde gebruiker, ander bedrijf',
    ''
  )$q$,
  '23505',
  null,
  'hetzelfde id kan niet in een tweede bedrijf worden gebruikt'
);

-- 5. Validatie en bestaande RPC blijven werken.
select throws_ok(
  $q$select public.maak_werkbon_met_id(
    'dddddddd-0000-4000-8000-000000000002',
    '11111111-1111-4111-8111-111111111111',
    '   ',
    ''
  )$q$,
  '22023',
  null,
  'een lege klant wordt geweigerd'
);

select throws_ok(
  $q$select public.maak_werkbon_met_id(
    null,
    '11111111-1111-4111-8111-111111111111',
    'Zonder id',
    ''
  )$q$,
  '22023',
  null,
  'een ontbrekend id wordt geweigerd'
);

select lives_ok(
  $q$select public.maak_werkbon(
    '11111111-1111-4111-8111-111111111111',
    'Bestaande RPC blijft werken',
    ''
  )$q$,
  'de bestaande maak_werkbon blijft werken'
);

select * from finish();
rollback;
