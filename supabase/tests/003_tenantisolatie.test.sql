begin;
select plan(12);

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

select set_config('test.b_bon', (
  select id::text from public.werkbonnen
  where bedrijf_id = '22222222-2222-4222-8222-222222222222'
  order by klant
  limit 1
), true);

select set_config('test.b_klant', (
  select klant from public.werkbonnen
  where id = current_setting('test.b_bon')::uuid
), true);

select set_config('test.b_aantal', (
  select count(*)::text from public.werkbonnen
  where bedrijf_id = '22222222-2222-4222-8222-222222222222'
), true);

-- Eigenaar A is de sterkste rol in A en mag dus zeker niet bij B.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000003');

select is((
  select count(*) from public.werkbonnen
  where bedrijf_id = '22222222-2222-4222-8222-222222222222'
), 0::bigint, 'eigenaar A leest geen enkele bon van B');

select is((
  select count(*) from public.werkbonnen
  where id = current_setting('test.b_bon')::uuid
), 0::bigint, 'eigenaar A leest de bon van B niet via het UUID');

select throws_ok(
  format(
    'select public.maak_werkbon(%L, %L, %L)',
    '22222222-2222-4222-8222-222222222222', 'Cross-tenant', ''
  ),
  '42501', 'niet_toegestaan',
  'eigenaar A maakt geen bon met het bedrijf_id van B'
);

select throws_ok(
  format(
    'insert into public.werkbonnen (bedrijf_id, klant, aangemaakt_door) values (%L, %L, %L)',
    '22222222-2222-4222-8222-222222222222', 'Cross-tenant', 'aaaaaaaa-0000-4000-8000-000000000003'
  ),
  '42501', null,
  'eigenaar A voegt niet direct een bon in B in'
);

with u as (
  update public.werkbonnen set klant = 'Gekaapt door A'
  where id = current_setting('test.b_bon')::uuid
  returning 1
)
select is((select count(*) from u), 0::bigint, 'eigenaar A wijzigt geen bon van B');

select throws_ok(
  format('delete from public.werkbonnen where id = %L', current_setting('test.b_bon')),
  '42501', null,
  'eigenaar A verwijdert geen bon van B'
);

reset role;

select is((
  select count(*) from public.werkbonnen
  where bedrijf_id = '22222222-2222-4222-8222-222222222222'
), current_setting('test.b_aantal')::bigint, 'het aantal bonnen van B is ongewijzigd');

select is((
  select klant from public.werkbonnen
  where id = current_setting('test.b_bon')::uuid
), current_setting('test.b_klant'), 'de klant van de bon van B is ongewijzigd');

-- Niet ingelogd: elke tabel geeft een lege resultatenset, geen fout.
select pg_temp.als_anon();

select is((select count(*) from public.bedrijven), 0::bigint, 'anon krijgt 0 rijen uit bedrijven');
select is((select count(*) from public.profielen), 0::bigint, 'anon krijgt 0 rijen uit profielen');
select is((select count(*) from public.lidmaatschappen), 0::bigint, 'anon krijgt 0 rijen uit lidmaatschappen');
select is((select count(*) from public.werkbonnen), 0::bigint, 'anon krijgt 0 rijen uit werkbonnen');

select * from finish();
rollback;
