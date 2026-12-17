begin;
select plan(29);

-- Vaste accounts en bedrijven uit de seed.
-- eigenaar A: aaaaaaaa-0000-4000-8000-000000000003
-- eigenaar B: bbbbbbbb-0000-4000-8000-000000000003
-- monteur A:  aaaaaaaa-0000-4000-8000-000000000001
-- planner A:  aaaaaaaa-0000-4000-8000-000000000002
-- bedrijf A:  11111111-1111-4111-8111-111111111111
-- bedrijf B:  22222222-2222-4222-8222-222222222222

create function pg_temp.maak_bon(
  p_bedrijf uuid,
  p_klant text,
  p_beoordeeld_op timestamptz default null,
  p_status public.werkbon_status default 'goedgekeurd'
) returns uuid
language plpgsql as $$
declare
  v_auteur uuid;
  v_keurder uuid;
  v_id uuid;
begin
  if p_bedrijf = '11111111-1111-4111-8111-111111111111' then
    v_auteur := 'aaaaaaaa-0000-4000-8000-000000000001';
    v_keurder := 'aaaaaaaa-0000-4000-8000-000000000002';
  else
    v_auteur := 'bbbbbbbb-0000-4000-8000-000000000001';
    v_keurder := 'bbbbbbbb-0000-4000-8000-000000000002';
  end if;

  insert into public.werkbonnen (
    bedrijf_id, klant, omschrijving, status, aangemaakt_door,
    ingediend_door, ingediend_op, beoordeeld_door, beoordeeld_op
  )
  values (
    p_bedrijf,
    p_klant,
    'Testbon voor weekexport.',
    p_status,
    v_auteur,
    case when p_status <> 'concept' then v_auteur end,
    case when p_status <> 'concept' then p_beoordeeld_op - interval '1 hour' end,
    case when p_status = 'goedgekeurd' then v_keurder end,
    case when p_status = 'goedgekeurd' then p_beoordeeld_op end
  )
  returning id into v_id;

  return v_id;
end $$;

create function pg_temp.als_service_role() returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('request.jwt.claim.sub', '', true);
  execute 'set local role service_role';
end $$;

-- 1. De functie is alleen voor service_role en heeft een vaste lege search_path.
select ok(
  (select prosecdef from pg_proc where oid = 'public.exporteer_week(uuid, uuid, timestamptz)'::regprocedure),
  'exporteer_week is security definer'
);

select ok(
  (select proconfig @> array['search_path=""']::text[]
   from pg_proc where oid = 'public.exporteer_week(uuid, uuid, timestamptz)'::regprocedure),
  'exporteer_week heeft search_path op een lege waarde'
);

select ok(
  has_function_privilege('service_role', 'public.exporteer_week(uuid, uuid, timestamptz)', 'execute'),
  'service_role heeft execute-recht op exporteer_week'
);

select ok(
  not has_function_privilege('authenticated', 'public.exporteer_week(uuid, uuid, timestamptz)', 'execute'),
  'authenticated heeft geen execute-recht op exporteer_week'
);

select ok(
  not has_function_privilege('anon', 'public.exporteer_week(uuid, uuid, timestamptz)', 'execute'),
  'anon heeft geen execute-recht op exporteer_week'
);

-- 2. Ook met het service-role-kanaal weigert de functie een verkeerde actor of bedrijf.
select pg_temp.als_service_role();
select throws_ok(
  $q$select public.exporteer_week(
    'aaaaaaaa-0000-4000-8000-000000000001',
    '11111111-1111-4111-8111-111111111111',
    '2026-12-16 11:00:00+00'::timestamptz
  )$q$,
  '42501',
  null,
  'monteur A kan niet exporteren, ook niet via service_role'
);
reset role;

select pg_temp.als_service_role();
select throws_ok(
  $q$select public.exporteer_week(
    'aaaaaaaa-0000-4000-8000-000000000002',
    '11111111-1111-4111-8111-111111111111',
    '2026-12-16 11:00:00+00'::timestamptz
  )$q$,
  '42501',
  null,
  'planner A kan niet exporteren, ook niet via service_role'
);
reset role;

select pg_temp.als_service_role();
select throws_ok(
  $q$select public.exporteer_week(
    'bbbbbbbb-0000-4000-8000-000000000003',
    '11111111-1111-4111-8111-111111111111',
    '2026-12-16 11:00:00+00'::timestamptz
  )$q$,
  '42501',
  null,
  'eigenaar B kan bedrijf A niet exporteren, ook niet via service_role'
);
reset role;

-- 3. Testbonnen rond de week van maandag 14 december 2026 (CET, UTC+1).
select pg_temp.maak_bon('11111111-1111-4111-8111-111111111111', 'Week maandag', '2026-12-13 23:00:00+00');
select pg_temp.maak_bon('11111111-1111-4111-8111-111111111111', 'Week zondag; "bijzonder"', '2026-12-20 22:59:59+00');
select pg_temp.maak_bon('11111111-1111-4111-8111-111111111111', 'Vorige week', '2026-12-13 22:59:59+00');
select pg_temp.maak_bon('11111111-1111-4111-8111-111111111111', 'Volgende week', '2026-12-20 23:00:00+00');
select pg_temp.maak_bon('11111111-1111-4111-8111-111111111111', 'Nog ingediend', '2026-12-16 10:00:00+00', 'ingediend');
select pg_temp.maak_bon('22222222-2222-4222-8222-222222222222', 'Bedrijf B deze week', '2026-12-16 10:00:00+00');

create temp table export_uitkomst as
select null::jsonb as resultaat;
grant select, update on export_uitkomst to service_role;

select pg_temp.als_service_role();
update export_uitkomst
set resultaat = public.exporteer_week(
  'aaaaaaaa-0000-4000-8000-000000000003',
  '11111111-1111-4111-8111-111111111111',
  '2026-12-16 11:00:00+00'::timestamptz
);
reset role;

select is(
  (select resultaat ->> 'uitkomst' from export_uitkomst),
  'geexporteerd',
  'eerste export van eigenaar A in de huidige week levert een bestand op'
);

select is(
  (select (resultaat ->> 'aantal')::int from export_uitkomst),
  2,
  'alleen de twee goedgekeurde bonnen binnen de week van A gaan mee'
);

select ok(
  (select resultaat ->> 'inhoud' from export_uitkomst) like '%"Week zondag; ""bijzonder"""%',
  'CSV zet puntkomma en dubbele aanhalingstekens correct tussen aanhalingstekens'
);

select is(
  (select status::text from public.werkbonnen where klant = 'Week maandag'),
  'gefactureerd',
  'bon van maandag 00:00 staat na export op gefactureerd'
);

select is(
  (select status::text from public.werkbonnen where klant = 'Week zondag; "bijzonder"'),
  'gefactureerd',
  'bon van zondag 23:59:59 staat na export op gefactureerd'
);

select is(
  (select status::text from public.werkbonnen where klant = 'Vorige week'),
  'goedgekeurd',
  'bon van vorige week blijft goedgekeurd'
);

select is(
  (select status::text from public.werkbonnen where klant = 'Volgende week'),
  'goedgekeurd',
  'bon van volgende week blijft goedgekeurd'
);

select is(
  (select status::text from public.werkbonnen where klant = 'Nog ingediend'),
  'ingediend',
  'ingediende bon blijft ingediend'
);

select is(
  (select status::text from public.werkbonnen where klant = 'Bedrijf B deze week'),
  'goedgekeurd',
  'goedgekeurde bon van bedrijf B blijft goedgekeurd bij export van A'
);

select is(
  (select count(*) from public.werkbon_overgangen o
   join public.werkbonnen w on w.id = o.werkbon_id
   where w.klant in ('Week maandag', 'Week zondag; "bijzonder"')
     and o.van = 'goedgekeurd' and o.naar = 'gefactureerd'
     and o.door = 'aaaaaaaa-0000-4000-8000-000000000003'),
  2::bigint,
  'elke geexporteerde bon heeft een overgangslog met de eigenaar als actor'
);

select pg_temp.als_service_role();
select is(
  public.exporteer_week(
    'aaaaaaaa-0000-4000-8000-000000000003',
    '11111111-1111-4111-8111-111111111111',
    '2026-12-16 11:00:00+00'::timestamptz
  ) ->> 'uitkomst',
  'leeg',
  'tweede export in dezelfde week levert geen bestand meer op'
);
reset role;

-- 4. Eigenaar B exporteert alleen B en krijgt nooit een bon van A mee.
select pg_temp.als_service_role();
select ok(
  (public.exporteer_week(
    'bbbbbbbb-0000-4000-8000-000000000003',
    '22222222-2222-4222-8222-222222222222',
    '2026-12-16 11:00:00+00'::timestamptz
  ) ->> 'inhoud') like '%Bedrijf B deze week%',
  'eigenaar B krijgt zijn eigen goedgekeurde bon van deze week'
);
reset role;

select pg_temp.als_service_role();
select ok(
  (public.exporteer_week(
    'bbbbbbbb-0000-4000-8000-000000000003',
    '22222222-2222-4222-8222-222222222222',
    '2026-12-16 11:00:00+00'::timestamptz
  ) ->> 'inhoud') is null,
  'een tweede export van B in dezelfde week levert niets op'
);
reset role;

select is(
  (select status::text from public.werkbonnen where klant = 'Volgende week'),
  'goedgekeurd',
  'export van B laat bonnen van A ongemoeid'
);

-- 5. De weekgrens volgt Europe/Amsterdam, ook over de zomertijdovergang.
select pg_temp.als_service_role();
select is(
  (
    select extract(epoch from (
      (r ->> 'week_eind')::timestamptz - (r ->> 'week_start')::timestamptz
    ))::bigint
    from (
      select public.exporteer_week(
        'aaaaaaaa-0000-4000-8000-000000000003',
        '11111111-1111-4111-8111-111111111111',
        '2030-10-23 10:00:00+00'::timestamptz
      ) as r
    ) s
  ),
  608400::bigint,
  'de week van de zomertijdovergang duurt 169 uur in plaats van 168'
);
reset role;

-- 6. Spreadsheetformules in tekstvelden worden als tekst geneutraliseerd.
select pg_temp.maak_bon('11111111-1111-4111-8111-111111111111', '=SOM(A1;A2)', '2031-01-06 10:00:00+00');
update public.werkbonnen
set omschrijving = '+formule', materiaal = '@cmd'
where klant = '=SOM(A1;A2)';

create temp table formule_uitkomst as
select null::jsonb as resultaat;
grant select, update on formule_uitkomst to service_role;

select pg_temp.als_service_role();
update formule_uitkomst
set resultaat = public.exporteer_week(
  'aaaaaaaa-0000-4000-8000-000000000003',
  '11111111-1111-4111-8111-111111111111',
  '2031-01-07 10:00:00+00'::timestamptz
);
reset role;

select ok(
  strpos(
    (select resultaat ->> 'inhoud' from formule_uitkomst),
    $csv$"'=SOM(A1;A2)"$csv$
  ) > 0,
  'CSV neutraliseert een klant die met = begint'
);

select ok(
  strpos(
    (select resultaat ->> 'inhoud' from formule_uitkomst),
    $csv$"'+formule"$csv$
  ) > 0,
  'CSV neutraliseert een omschrijving die met + begint'
);

select ok(
  strpos(
    (select resultaat ->> 'inhoud' from formule_uitkomst),
    $csv$"'@cmd"$csv$
  ) > 0,
  'CSV neutraliseert materiaal dat met @ begint'
);

-- 7. Mislukt de export halverwege, dan draait de hele transactie terug.
select pg_temp.maak_bon('11111111-1111-4111-8111-111111111111', 'Rollback eerste', '2026-12-16 09:00:00+00');
select pg_temp.maak_bon('11111111-1111-4111-8111-111111111111', 'Rollback tweede', '2026-12-16 09:30:00+00');

create function pg_temp.faal_bij_tweede_bon() returns trigger
language plpgsql as $$
begin
  if new.klant = 'Rollback tweede' then
    raise exception 'test_rollback' using errcode = 'P0001';
  end if;
  return new;
end $$;

create trigger test_faal_bij_tweede_bon
  before update of status on public.werkbonnen
  for each row execute function pg_temp.faal_bij_tweede_bon();

select pg_temp.als_service_role();
select throws_ok(
  $q$select public.exporteer_week(
    'aaaaaaaa-0000-4000-8000-000000000003',
    '11111111-1111-4111-8111-111111111111',
    '2026-12-16 11:00:00+00'::timestamptz
  )$q$,
  'P0001',
  'test_rollback',
  'een fout op de tweede bon laat de export falen'
);
reset role;

drop trigger test_faal_bij_tweede_bon on public.werkbonnen;
drop function pg_temp.faal_bij_tweede_bon();

select is(
  (select count(*) from public.werkbonnen
   where klant in ('Rollback eerste', 'Rollback tweede') and status = 'goedgekeurd'),
  2::bigint,
  'na een mislukte export staan beide bonnen nog op goedgekeurd'
);

select is(
  (select count(*) from public.werkbon_overgangen o
   join public.werkbonnen w on w.id = o.werkbon_id
   where w.klant in ('Rollback eerste', 'Rollback tweede')),
  0::bigint,
  'na een mislukte export is er geen overgangslog voor de rollbackbonnen'
);

select * from finish();
rollback;
