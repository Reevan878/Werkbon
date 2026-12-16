begin;
select plan(93);

-- Hulpjes: als een gebruiker handelen en een bon in een bestaande status klaarzetten.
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

create function pg_temp.maak_bon_in_status(p_doel public.werkbon_status, p_label text)
returns uuid
language plpgsql
as $$
declare
  v_id uuid;
begin
  execute 'set local role authenticated';
  perform set_config(
    'request.jwt.claims',
    jsonb_build_object('sub', 'aaaaaaaa-0000-4000-8000-000000000001', 'role', 'authenticated')::text,
    true
  );
  v_id := public.maak_werkbon(
    '11111111-1111-4111-8111-111111111111',
    'Test ' || p_label || ' ' || left(gen_random_uuid()::text, 8),
    ''
  );

  if p_doel <> 'concept' then
    perform public.dien_werkbon_in(v_id);
  end if;

  if p_doel in ('goedgekeurd', 'afgewezen', 'gefactureerd') then
    perform set_config(
      'request.jwt.claims',
      jsonb_build_object('sub', 'aaaaaaaa-0000-4000-8000-000000000002', 'role', 'authenticated')::text,
      true
    );
    if p_doel = 'afgewezen' then
      perform public.beoordeel_werkbon(v_id, false, 'Testafwijzing');
    else
      perform public.beoordeel_werkbon(v_id, true, null);
    end if;
  end if;

  if p_doel = 'gefactureerd' then
    perform public.factureer_werkbon(v_id);
  end if;

  execute 'reset role';
  return v_id;
end;
$$;

-- ============================================================================
-- 1. Alle 8 toegestane overgangen.
-- ============================================================================

-- concept -> ingediend (monteur, auteur)
select set_config('test.bon', pg_temp.maak_bon_in_status('concept', 'concept naar ingediend')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select lives_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.bon')),
  'toegestaan: concept → ingediend'
);
reset role;
select is(
  (select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'ingediend',
  'status na concept → ingediend is ingediend'
);

-- ingediend -> goedgekeurd (planner)
select set_config('test.bon', pg_temp.maak_bon_in_status('ingediend', 'ingediend naar goedgekeurd')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select lives_ok(
  format('select public.beoordeel_werkbon(%L, true, null)', current_setting('test.bon')),
  'toegestaan: ingediend → goedgekeurd'
);
reset role;
select is(
  (select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'goedgekeurd',
  'status na ingediend → goedgekeurd is goedgekeurd'
);

-- ingediend -> afgewezen (planner, met reden)
select set_config('test.bon', pg_temp.maak_bon_in_status('ingediend', 'ingediend naar afgewezen')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select lives_ok(
  format('select public.beoordeel_werkbon(%L, false, %L)', current_setting('test.bon'), 'Niet compleet'),
  'toegestaan: ingediend → afgewezen'
);
reset role;
select is(
  (select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'afgewezen',
  'status na ingediend → afgewezen is afgewezen'
);

-- ingediend -> concept (planner, met reden)
select set_config('test.bon', pg_temp.maak_bon_in_status('ingediend', 'ingediend naar concept')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select lives_ok(
  format('select public.zet_werkbon_terug(%L, %L)', current_setting('test.bon'), 'Aanvulling nodig'),
  'toegestaan: ingediend → concept'
);
reset role;
select is(
  (select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'concept',
  'status na ingediend → concept is concept'
);

-- goedgekeurd -> gefactureerd (planner)
select set_config('test.bon', pg_temp.maak_bon_in_status('goedgekeurd', 'goedgekeurd naar gefactureerd')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select lives_ok(
  format('select public.factureer_werkbon(%L)', current_setting('test.bon')),
  'toegestaan: goedgekeurd → gefactureerd'
);
reset role;
select is(
  (select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'gefactureerd',
  'status na goedgekeurd → gefactureerd is gefactureerd'
);

-- goedgekeurd -> concept (planner, met reden)
select set_config('test.bon', pg_temp.maak_bon_in_status('goedgekeurd', 'goedgekeurd naar concept')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select lives_ok(
  format('select public.zet_werkbon_terug(%L, %L)', current_setting('test.bon'), 'Toch aanpassen'),
  'toegestaan: goedgekeurd → concept'
);
reset role;
select is(
  (select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'concept',
  'status na goedgekeurd → concept is concept'
);

-- afgewezen -> ingediend (monteur, auteur)
select set_config('test.bon', pg_temp.maak_bon_in_status('afgewezen', 'afgewezen naar ingediend')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select lives_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.bon')),
  'toegestaan: afgewezen → ingediend'
);
reset role;
select is(
  (select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'ingediend',
  'status na afgewezen → ingediend is ingediend'
);

-- afgewezen -> concept (planner, met reden)
select set_config('test.bon', pg_temp.maak_bon_in_status('afgewezen', 'afgewezen naar concept')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select lives_ok(
  format('select public.zet_werkbon_terug(%L, %L)', current_setting('test.bon'), 'Opnieuw beginnen'),
  'toegestaan: afgewezen → concept'
);
reset role;
select is(
  (select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'concept',
  'status na afgewezen → concept is concept'
);

-- ============================================================================
-- 2. Alle 17 verboden overgangen. De aanroeper is bevoegd voor de actie; alleen
--    de overgang zelf wordt geweigerd en de status blijft ongewijzigd.
-- ============================================================================

-- concept -> concept
select set_config('test.bon', pg_temp.maak_bon_in_status('concept', 'verboden concept naar concept')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.zet_werkbon_terug(%L, %L)', current_setting('test.bon'), 'Terug'),
  'P0001', 'ongeldige_status', 'verboden: concept → concept'
);
reset role;
select is((select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid), 'concept', 'status blijft concept na concept → concept');

-- concept -> goedgekeurd
select set_config('test.bon', pg_temp.maak_bon_in_status('concept', 'verboden concept naar goedgekeurd')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.beoordeel_werkbon(%L, true, null)', current_setting('test.bon')),
  'P0001', 'ongeldige_status', 'verboden: concept → goedgekeurd'
);
reset role;
select is((select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid), 'concept', 'status blijft concept na concept → goedgekeurd');

-- concept -> afgewezen
select set_config('test.bon', pg_temp.maak_bon_in_status('concept', 'verboden concept naar afgewezen')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.beoordeel_werkbon(%L, false, %L)', current_setting('test.bon'), 'Reden'),
  'P0001', 'ongeldige_status', 'verboden: concept → afgewezen'
);
reset role;
select is((select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid), 'concept', 'status blijft concept na concept → afgewezen');

-- concept -> gefactureerd (en geen logregel)
select set_config('test.bon', pg_temp.maak_bon_in_status('concept', 'verboden concept naar gefactureerd')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.factureer_werkbon(%L)', current_setting('test.bon')),
  'P0001', 'ongeldige_status', 'verboden: concept → gefactureerd'
);
reset role;
select is((select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid), 'concept', 'status blijft concept na concept → gefactureerd');
select is(
  (select count(*) from public.werkbon_overgangen where werkbon_id = current_setting('test.bon')::uuid),
  0::bigint,
  'geweigerde overgang concept → gefactureerd schrijft geen logregel'
);

-- ingediend -> ingediend
select set_config('test.bon', pg_temp.maak_bon_in_status('ingediend', 'verboden ingediend naar ingediend')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select throws_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.bon')),
  'P0001', 'ongeldige_status', 'verboden: ingediend → ingediend'
);
reset role;
select is((select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid), 'ingediend', 'status blijft ingediend na ingediend → ingediend');

-- ingediend -> gefactureerd
select set_config('test.bon', pg_temp.maak_bon_in_status('ingediend', 'verboden ingediend naar gefactureerd')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.factureer_werkbon(%L)', current_setting('test.bon')),
  'P0001', 'ongeldige_status', 'verboden: ingediend → gefactureerd'
);
reset role;
select is((select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid), 'ingediend', 'status blijft ingediend na ingediend → gefactureerd');

-- goedgekeurd -> ingediend
select set_config('test.bon', pg_temp.maak_bon_in_status('goedgekeurd', 'verboden goedgekeurd naar ingediend')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select throws_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.bon')),
  'P0001', 'ongeldige_status', 'verboden: goedgekeurd → ingediend'
);
reset role;
select is((select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid), 'goedgekeurd', 'status blijft goedgekeurd na goedgekeurd → ingediend');

-- goedgekeurd -> goedgekeurd
select set_config('test.bon', pg_temp.maak_bon_in_status('goedgekeurd', 'verboden goedgekeurd naar goedgekeurd')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.beoordeel_werkbon(%L, true, null)', current_setting('test.bon')),
  'P0001', 'ongeldige_status', 'verboden: goedgekeurd → goedgekeurd'
);
reset role;
select is((select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid), 'goedgekeurd', 'status blijft goedgekeurd na goedgekeurd → goedgekeurd');

-- goedgekeurd -> afgewezen
select set_config('test.bon', pg_temp.maak_bon_in_status('goedgekeurd', 'verboden goedgekeurd naar afgewezen')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.beoordeel_werkbon(%L, false, %L)', current_setting('test.bon'), 'Reden'),
  'P0001', 'ongeldige_status', 'verboden: goedgekeurd → afgewezen'
);
reset role;
select is((select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid), 'goedgekeurd', 'status blijft goedgekeurd na goedgekeurd → afgewezen');

-- afgewezen -> goedgekeurd
select set_config('test.bon', pg_temp.maak_bon_in_status('afgewezen', 'verboden afgewezen naar goedgekeurd')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.beoordeel_werkbon(%L, true, null)', current_setting('test.bon')),
  'P0001', 'ongeldige_status', 'verboden: afgewezen → goedgekeurd'
);
reset role;
select is((select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid), 'afgewezen', 'status blijft afgewezen na afgewezen → goedgekeurd');

-- afgewezen -> afgewezen
select set_config('test.bon', pg_temp.maak_bon_in_status('afgewezen', 'verboden afgewezen naar afgewezen')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.beoordeel_werkbon(%L, false, %L)', current_setting('test.bon'), 'Reden'),
  'P0001', 'ongeldige_status', 'verboden: afgewezen → afgewezen'
);
reset role;
select is((select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid), 'afgewezen', 'status blijft afgewezen na afgewezen → afgewezen');

-- afgewezen -> gefactureerd
select set_config('test.bon', pg_temp.maak_bon_in_status('afgewezen', 'verboden afgewezen naar gefactureerd')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.factureer_werkbon(%L)', current_setting('test.bon')),
  'P0001', 'ongeldige_status', 'verboden: afgewezen → gefactureerd'
);
reset role;
select is((select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid), 'afgewezen', 'status blijft afgewezen na afgewezen → gefactureerd');

-- gefactureerd -> ingediend
select set_config('test.bon', pg_temp.maak_bon_in_status('gefactureerd', 'verboden gefactureerd naar ingediend')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select throws_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.bon')),
  'P0001', 'ongeldige_status', 'verboden: gefactureerd → ingediend'
);
reset role;
select is((select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid), 'gefactureerd', 'status blijft gefactureerd na gefactureerd → ingediend');

-- gefactureerd -> goedgekeurd
select set_config('test.bon', pg_temp.maak_bon_in_status('gefactureerd', 'verboden gefactureerd naar goedgekeurd')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.beoordeel_werkbon(%L, true, null)', current_setting('test.bon')),
  'P0001', 'ongeldige_status', 'verboden: gefactureerd → goedgekeurd'
);
reset role;
select is((select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid), 'gefactureerd', 'status blijft gefactureerd na gefactureerd → goedgekeurd');

-- gefactureerd -> afgewezen
select set_config('test.bon', pg_temp.maak_bon_in_status('gefactureerd', 'verboden gefactureerd naar afgewezen')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.beoordeel_werkbon(%L, false, %L)', current_setting('test.bon'), 'Reden'),
  'P0001', 'ongeldige_status', 'verboden: gefactureerd → afgewezen'
);
reset role;
select is((select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid), 'gefactureerd', 'status blijft gefactureerd na gefactureerd → afgewezen');

-- gefactureerd -> concept
select set_config('test.bon', pg_temp.maak_bon_in_status('gefactureerd', 'verboden gefactureerd naar concept')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.zet_werkbon_terug(%L, %L)', current_setting('test.bon'), 'Terug'),
  'P0001', 'ongeldige_status', 'verboden: gefactureerd → concept'
);
reset role;
select is((select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid), 'gefactureerd', 'status blijft gefactureerd na gefactureerd → concept');

-- gefactureerd -> gefactureerd
select set_config('test.bon', pg_temp.maak_bon_in_status('gefactureerd', 'verboden gefactureerd naar gefactureerd')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.factureer_werkbon(%L)', current_setting('test.bon')),
  'P0001', 'ongeldige_status', 'verboden: gefactureerd → gefactureerd'
);
reset role;
select is((select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid), 'gefactureerd', 'status blijft gefactureerd na gefactureerd → gefactureerd');

-- ============================================================================
-- 3. Rollen, eigenaar en verplichte reden bij terugzetten.
-- ============================================================================

select set_config('test.bon', pg_temp.maak_bon_in_status('ingediend', 'rol monteur keuren')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select throws_ok(
  format('select public.beoordeel_werkbon(%L, true, null)', current_setting('test.bon')),
  '42501', 'niet_toegestaan', 'monteur kan eigen ingediende bon niet goedkeuren'
);
reset role;

select set_config('test.bon', pg_temp.maak_bon_in_status('goedgekeurd', 'rol monteur factureren')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select throws_ok(
  format('select public.factureer_werkbon(%L)', current_setting('test.bon')),
  '42501', 'niet_toegestaan', 'monteur kan goedgekeurde bon niet factureren'
);
reset role;

select set_config('test.bon', pg_temp.maak_bon_in_status('ingediend', 'rol monteur terugzetten')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select throws_ok(
  format('select public.zet_werkbon_terug(%L, %L)', current_setting('test.bon'), 'Eigen poging'),
  '42501', 'niet_toegestaan', 'monteur kan eigen ingediende bon niet terugzetten'
);
reset role;

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('update public.werkbonnen set status = %L where id = %L', 'gefactureerd', current_setting('test.bon')),
  '42501', null, 'planner kan status niet direct via de tabel wijzigen'
);
reset role;

select set_config('test.bon', pg_temp.maak_bon_in_status('goedgekeurd', 'eigenaar factureert')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000003');
select lives_ok(
  format('select public.factureer_werkbon(%L)', current_setting('test.bon')),
  'eigenaar mag een goedgekeurde bon factureren'
);
reset role;
select is(
  (select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'gefactureerd',
  'status na factureren door eigenaar is gefactureerd'
);

-- Terugzetten zonder reden (null).
select set_config('test.bon', pg_temp.maak_bon_in_status('ingediend', 'terugzetten zonder reden null')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.zet_werkbon_terug(%L, null)', current_setting('test.bon')),
  '22023', 'reden_verplicht', 'terugzetten zonder reden (null) wordt geweigerd'
);
reset role;
select is(
  (select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'ingediend',
  'status blijft ingediend na terugzetten zonder reden'
);

-- Terugzetten met alleen spaties.
select set_config('test.bon', pg_temp.maak_bon_in_status('ingediend', 'terugzetten zonder reden spaties')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.zet_werkbon_terug(%L, %L)', current_setting('test.bon'), '   '),
  '22023', 'reden_verplicht', 'terugzetten met alleen spaties als reden wordt geweigerd'
);
reset role;
select is(
  (select status::text from public.werkbonnen where id = current_setting('test.bon')::uuid),
  'ingediend',
  'status blijft ingediend na terugzetten met lege reden'
);

-- Terugzetten met een te lange reden.
select set_config('test.bon', pg_temp.maak_bon_in_status('ingediend', 'terugzetten te lange reden')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format('select public.zet_werkbon_terug(%L, %L)', current_setting('test.bon'), repeat('x', 1001)),
  '22023', 'reden_te_lang', 'terugzetten met een reden van 1001 tekens wordt geweigerd'
);
reset role;

-- ============================================================================
-- 4. Uren en materiaal: bewerkbaar in concept, vergrendeld na ingediend,
--    weer bewerkbaar na terugzetten naar concept.
-- ============================================================================

select set_config('test.lockbon', pg_temp.maak_bon_in_status('concept', 'uren en materiaal')::text, true);

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
with u as (
  update public.werkbonnen
  set uren = 2.5, materiaal = 'Kabel'
  where id = current_setting('test.lockbon')::uuid
  returning 1
)
select is((select count(*) from u), 1::bigint, 'monteur past uren en materiaal aan in concept');

select is(
  (select uren from public.werkbonnen where id = current_setting('test.lockbon')::uuid),
  2.50::numeric,
  'uren zijn opgeslagen in concept'
);
select is(
  (select materiaal from public.werkbonnen where id = current_setting('test.lockbon')::uuid),
  'Kabel',
  'materiaal is opgeslagen in concept'
);

select lives_ok(
  format('select public.dien_werkbon_in(%L)', current_setting('test.lockbon')),
  'monteur levert bon met uren en materiaal in'
);

with u as (
  update public.werkbonnen
  set uren = 9, materiaal = 'Gewijzigd'
  where id = current_setting('test.lockbon')::uuid
  returning 1
)
select is((select count(*) from u), 0::bigint, 'monteur kan uren en materiaal niet wijzigen na ingediend');

select ok(
  (select uren = 2.50 and materiaal = 'Kabel' from public.werkbonnen where id = current_setting('test.lockbon')::uuid),
  'uren en materiaal zijn ongewijzigd na geweigerde wijziging'
);
reset role;

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select lives_ok(
  format('select public.zet_werkbon_terug(%L, %L)', current_setting('test.lockbon'), 'Opnieuw invullen'),
  'planner zet ingediende bon met reden terug naar concept'
);
reset role;

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
with u as (
  update public.werkbonnen
  set uren = 4, materiaal = 'Kabel + goot'
  where id = current_setting('test.lockbon')::uuid
  returning 1
)
select is((select count(*) from u), 1::bigint, 'monteur kan uren en materiaal weer wijzigen na terugzetten naar concept');

select ok(
  (select uren = 4.00 and materiaal = 'Kabel + goot' from public.werkbonnen where id = current_setting('test.lockbon')::uuid),
  'nieuwe uren en materiaal zijn opgeslagen na terugzetten'
);
reset role;

-- ============================================================================
-- 5. Logregels: inhoud, geschiedenis bij terugzetten, onveranderlijkheid en RLS.
-- ============================================================================

-- 5a. Wie, wanneer, van en naar bij inleveren, goedkeuren en factureren.
select set_config('test.logbon', pg_temp.maak_bon_in_status('concept', 'log wie wanneer')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select public.dien_werkbon_in(current_setting('test.logbon')::uuid);
reset role;
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select public.beoordeel_werkbon(current_setting('test.logbon')::uuid, true, null);
select public.factureer_werkbon(current_setting('test.logbon')::uuid);
reset role;

select is(
  (select count(*) from public.werkbon_overgangen where werkbon_id = current_setting('test.logbon')::uuid),
  3::bigint,
  'drie overgangen gelogd voor concept → ingediend → goedgekeurd → gefactureerd'
);
select results_eq(
  format(
    'select van::text, naar::text from public.werkbon_overgangen where werkbon_id = %L order by id',
    current_setting('test.logbon')
  ),
  $$values ('concept', 'ingediend'), ('ingediend', 'goedgekeurd'), ('goedgekeurd', 'gefactureerd')$$,
  'log bevat van en naar in de juiste volgorde'
);
select is(
  (select door from public.werkbon_overgangen
   where werkbon_id = current_setting('test.logbon')::uuid and naar = 'goedgekeurd'),
  'aaaaaaaa-0000-4000-8000-000000000002'::uuid,
  'goedkeuring: wie is vastgelegd in het log'
);
select ok(
  (select op is not null from public.werkbon_overgangen
   where werkbon_id = current_setting('test.logbon')::uuid and naar = 'goedgekeurd'),
  'goedkeuring: wanneer is vastgelegd in het log'
);
select is(
  (select door from public.werkbon_overgangen
   where werkbon_id = current_setting('test.logbon')::uuid and naar = 'gefactureerd'),
  'aaaaaaaa-0000-4000-8000-000000000002'::uuid,
  'facturering: wie is vastgelegd in het log'
);

-- 5b. Terugzetten legt reden en actor vast, maakt keurvelden leeg en bewaart eerdere goedkeuring.
select set_config('test.resetbon', pg_temp.maak_bon_in_status('goedgekeurd', 'log terugzetten')::text, true);
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select public.zet_werkbon_terug(current_setting('test.resetbon')::uuid, 'Nog niet akkoord');
reset role;

select results_eq(
  format(
    'select van::text, naar::text, door, reden from public.werkbon_overgangen where werkbon_id = %L order by id desc limit 1',
    current_setting('test.resetbon')
  ),
  format($$values ('goedgekeurd', 'concept', %L::uuid, 'Nog niet akkoord')$$, 'aaaaaaaa-0000-4000-8000-000000000002'),
  'terugzetten: van, naar, wie en reden staan in het log'
);
select ok(
  (select ingediend_door is null
      and ingediend_op is null
      and beoordeeld_door is null
      and beoordeeld_op is null
      and afwijzingsreden is null
   from public.werkbonnen where id = current_setting('test.resetbon')::uuid),
  'terugzetten maakt keurvelden leeg op de bon'
);
select is(
  (select count(*) from public.werkbon_overgangen
   where werkbon_id = current_setting('test.resetbon')::uuid and naar = 'goedgekeurd'),
  1::bigint,
  'eerdere goedkeuring blijft in het log staan na terugzetten'
);

-- 5c. De applicatierollen mogen de log niet schrijven, wijzigen, verwijderen of legen.
select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select throws_ok(
  format(
    'insert into public.werkbon_overgangen (bedrijf_id, werkbon_id, van, naar, door) values (%L, %L, %L, %L, %L)',
    '11111111-1111-4111-8111-111111111111', current_setting('test.logbon'), 'concept', 'ingediend',
    'aaaaaaaa-0000-4000-8000-000000000002'
  ),
  '42501', null, 'planner kan geen logregel invoegen via de API'
);
select throws_ok(
  format('update public.werkbon_overgangen set reden = %L where werkbon_id = %L', 'Aangepast', current_setting('test.logbon')),
  '42501', null, 'planner kan een logregel niet wijzigen via de API'
);
select throws_ok(
  format('delete from public.werkbon_overgangen where werkbon_id = %L', current_setting('test.logbon')),
  '42501', null, 'planner kan een logregel niet verwijderen via de API'
);
select throws_ok(
  'truncate table public.werkbon_overgangen',
  '42501', null, 'planner kan de logtabel niet legen via de API'
);
reset role;

-- Zelfs de tabelbeheerder wordt door de triggers tegen wijzigen, verwijderen en legen gestopt.
select throws_ok(
  format('update public.werkbon_overgangen set reden = %L where werkbon_id = %L', 'Aangepast', current_setting('test.logbon')),
  'P0001', 'log_onveranderlijk', 'logregel wijzigen wordt ook op databaseniveau geweigerd'
);
select throws_ok(
  format('delete from public.werkbon_overgangen where werkbon_id = %L', current_setting('test.logbon')),
  'P0001', 'log_onveranderlijk', 'logregel verwijderen wordt ook op databaseniveau geweigerd'
);
select throws_ok(
  'truncate table public.werkbon_overgangen',
  'P0001', 'log_onveranderlijk', 'logtabel legen wordt ook op databaseniveau geweigerd'
);
select is(
  (select count(*) from public.werkbon_overgangen where werkbon_id = current_setting('test.logbon')::uuid),
  3::bigint,
  'de logregels zijn na alle pogingen nog intact'
);

-- 5d. Zichtbaarheid van de log via RLS.
select pg_temp.als('cccccccc-0000-4000-8000-000000000001');
select set_config('test.tessa_bon', public.maak_werkbon(
  '11111111-1111-4111-8111-111111111111', 'Tessa logbon', ''
)::text, true);
select public.dien_werkbon_in(current_setting('test.tessa_bon')::uuid);
reset role;

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000001');
select is(
  (select count(*) from public.werkbon_overgangen where werkbon_id = current_setting('test.logbon')::uuid),
  3::bigint,
  'monteur ziet het log van zijn eigen bon'
);
select is(
  (select count(*) from public.werkbon_overgangen where werkbon_id = current_setting('test.tessa_bon')::uuid),
  0::bigint,
  'monteur ziet het log van de bon van een collega niet'
);
reset role;

select pg_temp.als('aaaaaaaa-0000-4000-8000-000000000002');
select is(
  (select count(*) from public.werkbon_overgangen where werkbon_id = current_setting('test.tessa_bon')::uuid),
  1::bigint,
  'planner ziet het log van een bon van een collega in het eigen bedrijf'
);
select is(
  (select count(*) from public.werkbon_overgangen where werkbon_id = current_setting('test.logbon')::uuid),
  3::bigint,
  'planner ziet het log van iedere bon in het eigen bedrijf'
);
reset role;

select pg_temp.als('bbbbbbbb-0000-4000-8000-000000000002');
select is(
  (select count(*) from public.werkbon_overgangen where werkbon_id = current_setting('test.tessa_bon')::uuid),
  0::bigint,
  'planner B ziet het log van bedrijf A niet'
);
reset role;

select pg_temp.als_anon();
select is((select count(*) from public.werkbon_overgangen), 0::bigint, 'anon ziet 0 logregels');
reset role;

select * from finish();
rollback;
