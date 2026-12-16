# WerkBon

WerkBon is een lokale webapplicatie voor bedrijven waar monteurs werkbonnen invullen en planners ze goedkeuren. Meerdere bedrijven kunnen dezelfde installatie gebruiken en zien elkaars bonnen, leden en profielen niet.

- **Monteur:** maakt eigen werkbonnen, bewerkt eigen concepten en afgewezen bonnen en levert ze in.
- **Planner:** ziet alle werkbonnen van het eigen bedrijf en keurt ingediende bonnen goed of wijst ze met een reden af.
- **Eigenaar:** ziet en beoordeelt alle bonnen van het eigen bedrijf en beheert de leden en hun rollen.
- **Niet ingelogd:** heeft geen toegang tot gegevens of functies.

De applicatie gebruikt Astro met server-rendering en Supabase lokaal (PostgreSQL, Auth en PostgREST). Beveiliging zit in de database met Row Level Security; de interface is geen beveiligingsgrens.

## Snel starten

Vereisten: Node.js 24+, npm en Docker.

```bash
npm install
npx supabase start
```

De lokale Supabase-poorten staan in `supabase/config.jsonc` op `563xx` in plaats van de standaard `543xx`, zodat een draaiend Supabase-project op de standaardpoorten niet wordt overschreven.

Vul daarna `.env` met de lokale URL en anon-key:

```bash
cp .env.example .env
npx supabase status -o env
```

Neem `ANON_KEY` over als `PUBLIC_SUPABASE_ANON_KEY` in `.env`. `PUBLIC_SUPABASE_URL` staat al op `http://127.0.0.1:56321`.

```bash
npx supabase db reset   # migraties + seed: 2 bedrijven, 200 werkbonnen, 7 demo-accounts
npm run dev             # http://127.0.0.1:4321
```

### Demo-accounts

Wachtwoord van alle accounts: `Werkbon!2026`

| Account | Bedrijf A | Bedrijf B |
|---|---|---|
| `monteur-a@werkbon.test` | monteur | — |
| `planner-a@werkbon.test` | planner | — |
| `eigenaar-a@werkbon.test` | eigenaar | — |
| `monteur-b@werkbon.test` | — | monteur |
| `planner-b@werkbon.test` | — | planner |
| `eigenaar-b@werkbon.test` | — | eigenaar |
| `twee@werkbon.test` | monteur | planner |

Deze accounts zijn uitsluitend bedoeld voor lokaal gebruik en staan in `supabase/seed.sql`.

## Toegangsmatrix

| Rol | Lezen | Bon aanmaken | Inhoud bewerken | Inleveren | Goedkeuren / afwijzen | Leden beheren |
|---|---|---|---|---|---|---|
| Niet ingelogd | `0` rijen op elke tabel via de API; schrijf-RPC’s geven `42501` | Nee | Nee | Nee | Nee | Nee |
| Monteur | Eigen bonnen in het eigen bedrijf | Ja, via `maak_werkbon` | Eigen concept of afgewezen bon (`klant`, `omschrijving`) | Eigen concept of afgewezen bon | Nee | Nee |
| Planner | Alle bonnen van het eigen bedrijf | Ja, via `maak_werkbon` | Alleen eigen concept of afgewezen bon | Alleen eigen concept of afgewezen bon | Ja, ook een eigen ingediende bon | Nee |
| Eigenaar | Alle bonnen van het eigen bedrijf | Ja, via `maak_werkbon` | Alleen eigen concept of afgewezen bon | Alleen eigen concept of afgewezen bon | Ja | Ja, via `voeg_lid_toe` en `wijzig_lid` |

Aanvullend:

- Niemand kan werkbonnen verwijderen; daarvoor is geen recht en geen policy.
- Een planner of eigenaar kan geen inhoud van andermans bon wijzigen, alleen beoordelen.
- De eigenaar mag ook goedkeuren. De planner is de dagelijkse rol; de eigenaar heeft dezelfde bevoegdheid plus ledenbeheer.
- Een planner of eigenaar mag een eigen ingediende bon goedkeuren. Er is geen verplichte tweede beoordelaar; dat past bij kleine teams met één planner.
- Een bon doorloopt `concept` → `ingediend` → `goedgekeurd` of `afgewezen`. Een afgewezen bon kan worden aangepast en opnieuw ingediend. Goedgekeurd en afgewezen zijn daarna vergrendeld.
- De laatste actieve eigenaar van een bedrijf kan niet worden gedegradeerd of gedeactiveerd.

## Datamodel en `bedrijf_id`

| Tabel | Heeft `bedrijf_id`? | Uitleg |
|---|---|---|
| `public.bedrijven` | Nee | `id` is zelf de tenant-sleutel. Een extra `bedrijf_id` zou naar zichzelf wijzen. |
| `public.profielen` | Nee | Een profiel is één globale login. Dezelfde persoon kan bij meerdere bedrijven horen; een vaste `bedrijf_id` zou dat onmogelijk maken. |
| `public.lidmaatschappen` | Ja | Koppelt een profiel aan een bedrijf met een rol en `actief`. |
| `public.werkbonnen` | Ja | Elke bon hoort bij precies één bedrijf. |
| `auth.users` | Nee | Beheert Supabase Auth zelf; hier staan geen bedrijfsgegevens. De profieltabel en trigger koppelen een login aan een profiel. |

`werkbonnen` heeft samengestelde foreign keys naar `lidmaatschappen (bedrijf_id, user_id)` voor de auteur, indiener en beoordelaar. Daardoor kan zelfs een beheerder geen bon opslaan met een auteur of keurder uit een ander bedrijf.

## Vijf wat-als-vragen

1. **Wat als iemand bij twee bedrijven werkt?**
   Er is één rij in `lidmaatschappen` per bedrijf, met per bedrijf een eigen rol. `twee@werkbon.test` is monteur in A en planner in B. In A ziet die persoon alleen de eigen 10 bonnen; in B alle 100 bonnen. De cookie `werkbon_bedrijf` kiest welk bedrijf de interface toont, maar de rol en toegang worden per query uit `lidmaatschappen` gehaald. Een bon van bedrijf A kan niet met de rol in B worden goedgekeurd.

2. **Wat als een lidmaatschap wordt ingetrokken terwijl iemand is ingelogd?**
   De eigenaar zet het lid op `actief = false`; er wordt niets verwijderd, zodat historie blijft kloppen. Elke policy en RPC controleert `actief` op het moment van de query. De volgende aanvraag ziet geen bonnen of rechten meer van dat bedrijf. Een andere bedrijfsrol van dezelfde persoon blijft werken. De actieve-bedrijfcookie wordt bij de volgende aanvraag gevalideerd tegen de nog actieve lidmaatschappen.

3. **Wat als een monteur via de API `bedrijf_id`, `status` of `beoordeeld_door` probeert te wijzigen?**
   De `authenticated` rol heeft alleen column-rechten op `klant` en `omschrijving` van `werkbonnen`. Een directe wijziging van status, bedrijf of keurder geeft `42501`. Statusovergangen lopen via `dien_werkbon_in` en `beoordeel_werkbon`, die lidmaatschap, auteur, huidige status en rol controleren. Een monteur die `beoordeel_werkbon` aanroept krijgt `niet_toegestaan`. Een poging een bon in een ander bedrijf te maken of te verplaatsen wordt ook door de RLS-controle en de samengestelde foreign keys geweigerd.

4. **Wat als een planner uit bedrijf A het UUID raadt van een bon uit bedrijf B?**
   RLS filtert de rij weg: een `select` op dat UUID levert 0 rijen. `beoordeel_werkbon` en `dien_werkbon_in` geven dezelfde fout `niet_toegestaan` als bij een onbekend UUID, zodat het bestaan niet lekt. De planner kan ook geen lid van B toevoegen of wijzigen.

5. **Wat als iemand niet is ingelogd of de sessie is verlopen?**
   De middleware stuurt de browser naar `/login`. De rol `anon` mag alleen lezen, maar RLS heeft geen enkele anon-policy, dus directe tabelqueries geven 0 rijen. Schrijf-RPC’s en `public` mogen niets uitvoeren; die eindigen in `42501`. Een verlopen toegangstoken wordt via de refresh-token vernieuwd of de gebruiker moet opnieuw inloggen.

## Beveiliging in het kort

- RLS staat aan op alle vier de tabellen. `anon` heeft alleen SELECT-rechten en geen policies, dus krijgt altijd 0 rijen; `authenticated` krijgt alleen de specifieke rechten uit de matrix.
- Schrijfacties lopen via `security definer`-functies met `set search_path = ''`; `public` en `anon` mogen ze niet uitvoeren.
- De app gebruikt alleen de anon-key en de sessie van de ingelogde gebruiker. De service-role-key wordt niet in de applicatie gebruikt; alleen Supabase zelf en de seed hebben beheerrechten.
- Publieke registratie staat uit. `voeg_lid_toe` accepteert alleen accounts met een bevestigd e-mailadres; `auth.users` is de bron van waarheid en wijzigingen in het login-e-mailadres worden via een trigger naar `profielen` doorgezet.
- Sessiecookies zijn `HttpOnly` en `SameSite=Lax`.
- POST-verzoeken van een andere origin worden geweigerd met `403`, zowel door Astro als door een expliciete controle in de middleware.
- De laatste eigenaar wordt onder een rijvergrendeling op alle actieve eigenaren beschermd, zodat twee gelijktijdige degradaties niet samen het bedrijf zonder eigenaar achterlaten. Zowel `wijzig_lid` als `voeg_lid_toe` voor bestaande leden gebruikt die controle.
- Lengtebeperkingen voor klant, omschrijving, afwijzingsreden en namen staan ook in de database, niet alleen in het formulier.
- Een eigenaar blijft het profiel van een gedeactiveerd lid zien om dat lid later te kunnen heractiveren; gewone leden zien alleen actieve leden van gedeelde bedrijven.

## Tests en bewijs

```bash
npx supabase test db       # pgTAP: 136 asserties voor toegangsmatrix, werkbonflow en tenantisolatie
npm run test:e2e           # Playwright: 10 tests voor UI-flow, multi-bedrijf, tenantisolatie, team, CSRF
npm run test:negatief      # hoort te falen: bewuste negatieve controle (1 test)
npm run check              # TypeScript/Astro-controle
npm run build              # productiebuild
```

De negatieve controle in `tests/negatief/negatieve-controle.spec.ts` laat een monteur via de API zijn eigen ingediende bon goedkeuren en verwacht ten onrechte dat dat lukt. De database weigert met `niet_toegestaan`; daarom faalt precies deze test. Hij staat in een aparte Playwright-configuratie, wordt nooit overgeslagen en hoort niet in de groene suite. De normale suite draait alleen `tests/e2e`.

### Screenshots

- [Inloggen](docs/bewijs/01-inloggen.png)
- [Monteur: eigen werkbonnen](docs/bewijs/02-monteur-lijst.png)
- [Monteur: concept met bewerk- en inleveractie](docs/bewijs/03-monteur-concept.png)
- [Planner: bon beoordelen](docs/bewijs/04-planner-beoordeel.png)
- [Planner: goedgekeurde bon](docs/bewijs/05-planner-goedgekeurd.png)
- [Twee bedrijven: Tessa als planner in bedrijf B](docs/bewijs/06-twee-bedrijven-b.png)
- [Eigenaar: team en rollen](docs/bewijs/07-eigenaar-team.png)

## Ontwerpaanval

Een aparte reviewer heeft alleen aangevallen en geen ontwerp geschreven. Hij vond twaalf gaten. Elk gat heeft een besluit en, waar van toepassing, een fix met test.

| # | Gat | Besluit |
|---|---|---|
| 1 | Laatste eigenaar omzeilen via `voeg_lid_toe` (bestaand lid met andere rol upserten) | **Gefixt.** Bestaande leden lopen via `voeg_lid_toe` nu verplicht door `wijzig_lid`, inclusief de laatste-eigenaar-controle. pgTAP-test toegevoegd voor eigenaar naar monteur via lid toevoegen. |
| 2 | Pre-registratie: aanvaller maakt account op iemands e-mailadres en krijgt later toegang | **Gefixt.** Publieke registratie staat uit (`enable_signup: false`, gecontroleerd met een `signup`-aanroep die `422 signup_disabled` geeft). `voeg_lid_toe` matcht alleen op `auth.users` met een bevestigd e-mailadres. Tests toegevoegd voor onbevestigd (geweigerd) en bevestigd (toegestaan). Bij een hosted Supabase moet dezelfde Auth-instelling worden gezet. |
| 3 | Race condition op de laatste eigenaar bij gelijktijdige degradaties | **Gefixt.** `wijzig_lid` vergrendelt eerst alle actieve eigenaren van het bedrijf, in vaste volgorde, en telt daarna pas. Twee gelijktijdige degradaties kunnen zo niet beide slagen. Niet geautomatiseerd getest; wel functioneel getest en met de lock in de migratie geborgd. |
| 4 | E-mailenumeratie en `user_id`-lek via `voeg_lid_toe` | **Deels gefixt.** De RPC geeft geen UUID meer terug (`returns void`). Onbekend en onbevestigd e-mailadres geven dezelfde fout `lid_niet_toegevoegd`; de UI vertaalt die naar één algemene melding. Een eigenaar kan nog steeds merken dat een bevestigd account bestaat doordat toevoegen lukt. Volledige afscherming vereist een uitnodiging die de ontvanger accepteert; dat is als beperking vastgelegd. |
| 5 | `profielen.email` loopt uit de pas met `auth.users.email` | **Gefixt.** `auth.users` is de bron van waarheid. De trigger `auth_user_email_sync` werkt `profielen.email` bij; `voeg_lid_toe` zoekt op `auth.users.email`. Test toegevoegd voor e-mailwijziging, doorschrijven naar het profiel en toevoegen op het nieuwe adres. |
| 6 | Auth-account verwijderen wordt geblokkeerd door historische bon-FK's | **Niet gefixt; bewust.** Offboarding gebeurt met `actief = false`; bonnen blijven voor de administratie aan het lidmaatschap hangen. Hard verwijderen van accounts met historie is daarom geblokkeerd. Anonimiseren kan later als aparte bewaartermijn- en privacyfunctie. |
| 7 | Seed herstelt geen schone basis; E2E en negatieve controle vervuilen de database | **Gefixt voor de seed.** De seed verwijdert nu niet-seed-lidmaatschappen van de twee demo-bedrijven en herbouwt de 200 bonnen. `npx supabase db reset` blijft de schone start. De tests zelf ruimen niet alles op; daarom draait de oplevering een reset vóór de bewijsrun. |
| 8 | Negatieve controle bewijst niet dát de database weigert; groene suite mist de weigering | **Gefixt.** De negatieve test controleert eerst expliciet `code = 42501`, `message = niet_toegestaan` en status `ingediend`, en faalt daarna bewust op de verwachting dat de bon goedgekeurd is. De groene pgTAP-suite bevat al een test dat een monteur `beoordeel_werkbon` niet mag uitvoeren. |
| 9 | Testblindheid voor onder meer `voeg_lid_toe`, cross-company `wijzig_lid`, directe updates en profielzichtbaarheid | **Gefixt.** Tests toegevoegd voor: laatste eigenaar via lid toevoegen, `wijzig_lid` op een ander bedrijf, directe updates op andermans profiel en bedrijf, directe schrijfacties op lidmaatschappen, eigenaar ziet alle vier leden, monteur ziet inactief profiel niet, en e-mail-sync. Alleen de raceconditie is niet geautomatiseerd. |
| 10 | Geen serverlimieten op klant, omschrijving, reden en naam | **Gefixt.** Check-constraints in de database en lengtecontroles in de RPC's (`klant_te_lang`, `omschrijving_te_lang`, `reden_te_lang`), met Nederlandse foutmeldingen en pgTAP-tests. |
| 11 | Alle server-side logins delen één auth-rate-limit; rate-limitfout werd als verkeerd wachtwoord getoond | **Deels gefixt.** De loginpagina herkent een rate-limitfout en toont een aparte melding. Het gedeelde server-IP blijft een beperking van server-side inloggen; voor productie moeten de Auth-limieten worden verhoogd of de login worden verplaatst. Lokaal is dit geen blokkade. |
| 12 | Bonnenlijst en statistieken stilletjes afgekapt op 1000 rijen | **Niet gefixt; bewust.** Dit is een bekende schaalgrens en staat in de beperkingen. Bij de huidige seed (100 bonnen per bedrijf) speelt het niet. Paginering en server-side tellen zijn vervolgwerk. |

## Bewuste keuzes en beperkingen

- **Goedkeuren van eigen bon toegestaan.** De planner of eigenaar mag een eigen ingediende bon goedkeuren. Voor kleine teams met één planner is een tweede beoordelaar niet werkbaar; als vier-ogenprincipe nodig is, kan dit later als extra voorwaarde in `beoordeel_werkbon`.
- **Leden toevoegen gebeurt direct op e-mailadres.** Een eigenaar voegt een bestaand, bevestigd account toe; er is nog geen uitnodiging die de ontvanger moet accepteren. De toegevoegde gebruiker kan het lidmaatschap niet zelf weigeren, en een eigenaar kan aan een succesvolle toevoeging zien dat een bevestigd account bestaat. Volledige afscherming vraagt om een uitnodigingsflow met acceptatie.
- **Geen verwijderen of archiveren.** Bonnen en lidmaatschappen worden niet verwijderd; leden worden gedeactiveerd. Een auth-account met historische bonnen kan daarom niet hard worden verwijderd zolang die bonnen bestaan. Anonimiseren kan later als aparte bewaartermijnfunctie.
- **Lijst toont maximaal 1000 bonnen per bedrijf.** De seed heeft 100 bonnen per bedrijf. Voor grotere volumes is paginering of server-side tellen nodig; boven 1000 zijn totalen en oude bonnen in de UI niet volledig.
- **Publieke registratie staat uit.** Accounts worden lokaal geseed of via de Supabase-beheer-API aangemaakt; er is geen zelfregistratiepagina. Op een hosted Supabase-project moet `enable_signup` daar ook uit staan.
- **Server-side login deelt het IP voor auth-rate-limits.** Eén anonieme client kan daardoor de loginquota voor iedereen uitputten; de UI toont dan wel een aparte rate-limitmelding. Voor productie moeten de Auth-limieten worden verhoogd of de login worden verplaatst.

## Terugdraaien

Het werk staat als één checkpoint-commit op de branch `stap-01-opzetten`, gemarkeerd met de tag `checkpoint-werkbon`, en is niet naar `main` gepusht. Terug naar dat checkpoint:

```bash
git reset --hard checkpoint-werkbon
```

De tag staat alleen lokaal. De commit-hash staat in de oplevering en is op te vragen met `git rev-parse checkpoint-werkbon`.
