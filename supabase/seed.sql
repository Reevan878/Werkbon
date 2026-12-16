-- Lokale demo-data: 2 bedrijven, 200 werkbonnen en 7 demo-accounts.
-- Wachtwoord van alle demo-accounts: Werkbon!2026

begin;

insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
  confirmation_token, recovery_token, email_change_token_new, email_change
)
values
  ('00000000-0000-0000-0000-000000000000', 'aaaaaaaa-0000-4000-8000-000000000001', 'authenticated', 'authenticated',
   'monteur-a@werkbon.test', extensions.crypt('Werkbon!2026', extensions.gen_salt('bf')), now(),
   '{"provider":"email","providers":["email"]}', '{"naam":"Mo Monteur (A)"}', now(), now(), '', '', '', ''),
  ('00000000-0000-0000-0000-000000000000', 'aaaaaaaa-0000-4000-8000-000000000002', 'authenticated', 'authenticated',
   'planner-a@werkbon.test', extensions.crypt('Werkbon!2026', extensions.gen_salt('bf')), now(),
   '{"provider":"email","providers":["email"]}', '{"naam":"Pia Planner (A)"}', now(), now(), '', '', '', ''),
  ('00000000-0000-0000-0000-000000000000', 'aaaaaaaa-0000-4000-8000-000000000003', 'authenticated', 'authenticated',
   'eigenaar-a@werkbon.test', extensions.crypt('Werkbon!2026', extensions.gen_salt('bf')), now(),
   '{"provider":"email","providers":["email"]}', '{"naam":"Eva Eigenaar (A)"}', now(), now(), '', '', '', ''),
  ('00000000-0000-0000-0000-000000000000', 'bbbbbbbb-0000-4000-8000-000000000001', 'authenticated', 'authenticated',
   'monteur-b@werkbon.test', extensions.crypt('Werkbon!2026', extensions.gen_salt('bf')), now(),
   '{"provider":"email","providers":["email"]}', '{"naam":"Milo Monteur (B)"}', now(), now(), '', '', '', ''),
  ('00000000-0000-0000-0000-000000000000', 'bbbbbbbb-0000-4000-8000-000000000002', 'authenticated', 'authenticated',
   'planner-b@werkbon.test', extensions.crypt('Werkbon!2026', extensions.gen_salt('bf')), now(),
   '{"provider":"email","providers":["email"]}', '{"naam":"Puck Planner (B)"}', now(), now(), '', '', '', ''),
  ('00000000-0000-0000-0000-000000000000', 'bbbbbbbb-0000-4000-8000-000000000003', 'authenticated', 'authenticated',
   'eigenaar-b@werkbon.test', extensions.crypt('Werkbon!2026', extensions.gen_salt('bf')), now(),
   '{"provider":"email","providers":["email"]}', '{"naam":"Bram Eigenaar (B)"}', now(), now(), '', '', '', ''),
  ('00000000-0000-0000-0000-000000000000', 'cccccccc-0000-4000-8000-000000000001', 'authenticated', 'authenticated',
   'twee@werkbon.test', extensions.crypt('Werkbon!2026', extensions.gen_salt('bf')), now(),
   '{"provider":"email","providers":["email"]}', '{"naam":"Tessa Twee-bedrijven"}', now(), now(), '', '', '', '')
on conflict (id) do nothing;

insert into auth.identities (id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
select
  gen_random_uuid(),
  u.id,
  u.id::text,
  jsonb_build_object('sub', u.id::text, 'email', u.email, 'email_verified', true),
  'email',
  now(), now(), now()
from auth.users u
where u.email like '%@werkbon.test'
on conflict do nothing;

insert into public.bedrijven (id, naam)
values
  ('11111111-1111-4111-8111-111111111111', 'Bouwbedrijf Alpha'),
  ('22222222-2222-4222-8222-222222222222', 'Installatiebedrijf Beta')
on conflict (id) do update set naam = excluded.naam;

insert into public.profielen (id, naam, email)
select
  u.id,
  coalesce(nullif(u.raw_user_meta_data ->> 'naam', ''), split_part(u.email, '@', 1)),
  u.email
from auth.users u
where u.email like '%@werkbon.test'
on conflict (id) do update set naam = excluded.naam, email = excluded.email;

insert into public.lidmaatschappen (bedrijf_id, user_id, rol, actief)
values
  ('11111111-1111-4111-8111-111111111111', 'aaaaaaaa-0000-4000-8000-000000000001', 'monteur', true),
  ('11111111-1111-4111-8111-111111111111', 'aaaaaaaa-0000-4000-8000-000000000002', 'planner', true),
  ('11111111-1111-4111-8111-111111111111', 'aaaaaaaa-0000-4000-8000-000000000003', 'eigenaar', true),
  ('11111111-1111-4111-8111-111111111111', 'cccccccc-0000-4000-8000-000000000001', 'monteur', true),
  ('22222222-2222-4222-8222-222222222222', 'bbbbbbbb-0000-4000-8000-000000000001', 'monteur', true),
  ('22222222-2222-4222-8222-222222222222', 'bbbbbbbb-0000-4000-8000-000000000002', 'planner', true),
  ('22222222-2222-4222-8222-222222222222', 'bbbbbbbb-0000-4000-8000-000000000003', 'eigenaar', true),
  ('22222222-2222-4222-8222-222222222222', 'cccccccc-0000-4000-8000-000000000001', 'planner', true)
on conflict (bedrijf_id, user_id) do update set rol = excluded.rol, actief = excluded.actief;

-- De overgangslog is voor de applicatie onveranderlijk. De seed ruimt als beheerder
-- alleen de demo-historie op, zodat de demo-bonnen opnieuw kunnen worden opgebouwd.
alter table public.werkbon_overgangen disable trigger user;
delete from public.werkbon_overgangen
where bedrijf_id in ('11111111-1111-4111-8111-111111111111', '22222222-2222-4222-8222-222222222222');
alter table public.werkbon_overgangen enable trigger user;

delete from public.werkbonnen
where bedrijf_id in ('11111111-1111-4111-8111-111111111111', '22222222-2222-4222-8222-222222222222');

-- Verwijder leden die niet in de seed thuishoren, zodat opnieuw seeden een schone basis geeft.
delete from public.lidmaatschappen
where bedrijf_id in ('11111111-1111-4111-8111-111111111111', '22222222-2222-4222-8222-222222222222')
  and (bedrijf_id, user_id) not in (
    ('11111111-1111-4111-8111-111111111111', 'aaaaaaaa-0000-4000-8000-000000000001'),
    ('11111111-1111-4111-8111-111111111111', 'aaaaaaaa-0000-4000-8000-000000000002'),
    ('11111111-1111-4111-8111-111111111111', 'aaaaaaaa-0000-4000-8000-000000000003'),
    ('11111111-1111-4111-8111-111111111111', 'cccccccc-0000-4000-8000-000000000001'),
    ('22222222-2222-4222-8222-222222222222', 'bbbbbbbb-0000-4000-8000-000000000001'),
    ('22222222-2222-4222-8222-222222222222', 'bbbbbbbb-0000-4000-8000-000000000002'),
    ('22222222-2222-4222-8222-222222222222', 'bbbbbbbb-0000-4000-8000-000000000003'),
    ('22222222-2222-4222-8222-222222222222', 'cccccccc-0000-4000-8000-000000000001')
  );

with basis as (
  select
    i,
    '11111111-1111-4111-8111-111111111111'::uuid as bedrijf_id,
    'A' as code,
    case
      when i % 10 = 0 then 'cccccccc-0000-4000-8000-000000000001'::uuid
      when i % 20 = 5 then 'aaaaaaaa-0000-4000-8000-000000000002'::uuid
      else 'aaaaaaaa-0000-4000-8000-000000000001'::uuid
    end as auteur,
    'aaaaaaaa-0000-4000-8000-000000000002'::uuid as beoordelaar,
    (array['Bakkerij De Vries', 'Loodgietersbedrijf Jansen', 'Kapsalon Mila', 'Restaurant Zout', 'Bloemenwinkel Roos', 'Kantoorpand Noord', 'Sportschool Fit', 'Woning familie Smit'])[1 + ((i - 1) % 8)] as klantnaam
  from generate_series(1, 100) i
  union all
  select
    i,
    '22222222-2222-4222-8222-222222222222'::uuid,
    'B',
    'bbbbbbbb-0000-4000-8000-000000000001'::uuid,
    'bbbbbbbb-0000-4000-8000-000000000002'::uuid,
    (array['Hotel Zeezicht', 'Drukkerij Pagina', 'Woning familie Bos', 'Supermarkt Centrum', 'Kliniek Vitaal', 'Kinderdagverblijf De Bij', 'Bouwmarkt Hallo', 'Kapsalon Luxe'])[1 + ((i - 1) % 8)]
  from generate_series(1, 100) i
),
gegevens as (
  select
    basis.*,
    (case
      when i % 10 in (0, 1) then 'concept'
      when i % 10 in (2, 3, 4) then 'ingediend'
      when i % 10 in (5, 6, 7) then 'goedgekeurd'
      else 'afgewezen'
    end)::public.werkbon_status as status,
    now() - ((110 - i) || ' days')::interval as aangemaakt_op
  from basis
)
insert into public.werkbonnen (
  bedrijf_id, klant, omschrijving, status, aangemaakt_door,
  ingediend_door, ingediend_op, beoordeeld_door, beoordeeld_op, afwijzingsreden,
  aangemaakt_op, bijgewerkt_op
)
select
  bedrijf_id,
  klantnaam || ' ' || code || '-' || lpad(i::text, 3, '0'),
  'Werkzaamheden volgens opdracht ' || code || '-' || lpad(i::text, 3, '0') || '.',
  status,
  auteur,
  case when status in ('ingediend', 'goedgekeurd', 'afgewezen') then auteur end,
  case when status in ('ingediend', 'goedgekeurd', 'afgewezen') then aangemaakt_op + interval '1 hour' end,
  case when status in ('goedgekeurd', 'afgewezen') then beoordelaar end,
  case when status in ('goedgekeurd', 'afgewezen') then aangemaakt_op + interval '1 day' end,
  case when status = 'afgewezen' then 'Niet akkoord: graag aanvullen en opnieuw indienen.' end,
  aangemaakt_op,
  case when status in ('goedgekeurd', 'afgewezen') then aangemaakt_op + interval '1 day' else aangemaakt_op end
from gegevens;

commit;
