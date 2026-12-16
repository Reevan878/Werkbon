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
-- eigenaar A: aaaaaaaa-0000-4000-8000-000000000003
-- planner B: bbbbbbbb-0000-4000-8000-000000000002
-- twee: monteur in A, planner in B

-- 1. De functie is afgeschermd en heeft een vaste lege search_path.
select ok(
  (select prosecdef from pg_proc where oid = 'public.werkbon_status_tellingen(uuid)'::regprocedure),
  'werkbon_status_tellingen is security definer'
);

select ok(
  (select proconfig @> array['search_path=""']::text[]
   from pg_proc where oid = 'public.werkbon_status_tellingen(uuid)'::regprocedure),
  'werkbon_status_tellingen heeft search_path op een lege waarde'
);

select ok(
  not has_function_privilege('anon', 'public.werkbon_status_tellingen(uuid)', 'execute'),
  'anon heeft geen execute-recht op werkbon_status_tellingen'
);

select ok(
  has_function_privilege('authenticated', 'public.werkbon_status_tellingen(uuid)', 'execute'),
  'authenticated heeft execute-recht op werkbon_status_tellingen'
);

select pg_temp.als_anon();
select throws_ok(
  $q$select * from public.werkbon_status_tellingen('11111111-1111-4111-8111-111111111111')$q$,
  '42501',
  null,
  'anon kan werkbon_status_tellingen niet aanroepen'
);
reset role;

-- 2. Monteur A ziet alleen de tellingen van de eigen 85 bonnen.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select is(
  (select sum(aantal)::bigint from public.werkbon_status_tellingen('11111111-1111-4111-8111-111111111111')),
  85::bigint,
  'monteur A krijgt via de functie de telling van zijn eigen 85 bonnen'
);
select set_eq(
  $$select status::text, aantal::bigint from public.werkbon_status_tellingen('11111111-1111-4111-8111-111111111111')$$,
  $$select status::text, count(*) from public.werkbonnen where bedrijf_id = '11111111-1111-4111-8111-111111111111' group by status$$,
  'monteur A: de functietellingen zijn gelijk aan wat RLS hem toont'
);
select is(
  (select count(*) from public.werkbon_status_tellingen('22222222-2222-4222-8222-222222222222')),
  0::bigint,
  'monteur A krijgt geen tellingen van bedrijf B'
);
select is(
  (select count(*) from public.werkbon_status_tellingen('99999999-9999-4999-8999-999999999999')),
  0::bigint,
  'monteur A krijgt geen tellingen van een onbekend bedrijf'
);

-- 3. Planner A ziet alle 100 bonnen van A en niets van B.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select set_eq(
  $$select status::text, aantal::bigint from public.werkbon_status_tellingen('11111111-1111-4111-8111-111111111111')$$,
  $$select status::text, count(*) from public.werkbonnen where bedrijf_id = '11111111-1111-4111-8111-111111111111' group by status$$,
  'planner A: de functietellingen zijn gelijk aan wat RLS hem toont'
);
select is(
  (select count(*) from public.werkbon_status_tellingen('22222222-2222-4222-8222-222222222222')),
  0::bigint,
  'planner A krijgt geen tellingen van bedrijf B'
);
select is(
  (select count(*) from public.werkbon_status_tellingen(null)),
  0::bigint,
  'planner A krijgt geen tellingen zonder bedrijf'
);

-- 4. Eigenaar A en planner B zien alle bonnen van hun eigen bedrijf.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000003');
select is(
  (select sum(aantal)::bigint from public.werkbon_status_tellingen('11111111-1111-4111-8111-111111111111')),
  (select count(*) from public.werkbonnen where bedrijf_id = '11111111-1111-4111-8111-111111111111'),
  'eigenaar A: de functietelling telt alle bonnen van A'
);

select pg_temp.als('bbbbbbbb-0000-4000-8000-000000000002');
select is(
  (select sum(aantal)::bigint from public.werkbon_status_tellingen('22222222-2222-4222-8222-222222222222')),
  (select count(*) from public.werkbonnen where bedrijf_id = '22222222-2222-4222-8222-222222222222'),
  'planner B: de functietelling telt alle bonnen van B'
);

-- 5. Twee heeft per bedrijf een andere rol: monteur in A, planner in B.
select pg_temp.als('cccccccc-0000-4000-8000-000000000001');
select is(
  (select sum(aantal)::bigint from public.werkbon_status_tellingen('11111111-1111-4111-8111-111111111111')),
  10::bigint,
  'twee ziet in A alleen de telling van de eigen 10 bonnen'
);
select is(
  (select sum(aantal)::bigint from public.werkbon_status_tellingen('22222222-2222-4222-8222-222222222222')),
  100::bigint,
  'twee ziet in B de telling van alle 100 bonnen als planner'
);

-- 6. Een ingetrokken lidmaatschap telt direct niet meer mee.
reset role;
update public.lidmaatschappen
set actief = false
where bedrijf_id = '11111111-1111-4111-8111-111111111111'
  and user_id = 'aaaaaaaa-0000-4000-8000-000000000002';

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select is(
  (select count(*) from public.werkbon_status_tellingen('11111111-1111-4111-8111-111111111111')),
  0::bigint,
  'planner A zonder actief lidmaatschap krijgt geen tellingen'
);

reset role;
update public.lidmaatschappen
set actief = true
where bedrijf_id = '11111111-1111-4111-8111-111111111111'
  and user_id = 'aaaaaaaa-0000-4000-8000-000000000002';

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select is(
  (select sum(aantal)::bigint from public.werkbon_status_tellingen('11111111-1111-4111-8111-111111111111')),
  100::bigint,
  'planner A ziet na heractiveren weer alle 100 bonnen'
);

select * from finish();
rollback;
