# WerkBon

WerkBon is een lokale webapplicatie voor bedrijven waar monteurs werkbonnen invullen en planners ze goedkeuren. Meerdere bedrijven kunnen dezelfde installatie gebruiken en zien elkaars bonnen, leden en profielen niet.

- **Monteur:** maakt eigen werkbonnen, bewerkt eigen concepten en afgewezen bonnen (inclusief uren, materiaal en foto's) en levert ze in.
- **Planner:** ziet alle werkbonnen van het eigen bedrijf, keurt ingediende bonnen goed of wijst ze met een reden af, factureert goedgekeurde bonnen en kan een bon met een reden terugzetten naar concept.
- **Eigenaar:** ziet en beoordeelt alle bonnen van het eigen bedrijf, kan factureren en terugzetten, en beheert de leden en hun rollen.
- **Niet ingelogd:** heeft geen toegang tot gegevens of functies.

Foto's horen bij een werkbon en staan in een private bucket. Alleen het pad staat in de database; bekijken loopt via de sessie en RLS van de gebruiker.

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
npm run dev -- --host 127.0.0.1 --port 4321   # http://127.0.0.1:4321
```

Voor de wekelijkse export start je in een tweede terminal de Edge Function. Die krijgt de service-role-key automatisch als functiesecret en gebruikt hem nergens anders:

```bash
npx supabase functions serve export-week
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

Elke cel heeft een vaste code. Dezelfde codes staan in de testbeschrijvingen, zodat je de matrix en de tests naast elkaar kunt leggen.

| Rol | Lezen | Bon aanmaken | Inhoud bewerken | Inleveren | Goedkeuren / afwijzen | Leden beheren |
|---|---|---|---|---|---|---|
| Niet ingelogd | `0` rijen op elke tabel via de API; schrijf-RPC’s geven `42501` (`ANON-LEZEN`) | Nee (`ANON-AANMAKEN`) | Nee (`ANON-BEWERKEN`) | Nee (`ANON-INLEVEREN`) | Nee (`ANON-KEUREN`) | Nee (`ANON-LEDEN`) |
| Monteur | Eigen bonnen in het eigen bedrijf (`MON-LEZEN`) | Ja, via `maak_werkbon` (`MON-AANMAKEN`) | Eigen concept of afgewezen bon (`klant`, `omschrijving`, `uren`, `materiaal`) (`MON-BEWERKEN`) | Eigen concept of afgewezen bon (`MON-INLEVEREN`) | Nee (`MON-KEUREN`) | Nee (`MON-LEDEN`) |
| Planner | Alle bonnen van het eigen bedrijf (`PLAN-LEZEN`) | Ja, via `maak_werkbon` (`PLAN-AANMAKEN`) | Alleen eigen concept of afgewezen bon (`klant`, `omschrijving`, `uren`, `materiaal`) (`PLAN-BEWERKEN`) | Alleen eigen concept of afgewezen bon (`PLAN-INLEVEREN`) | Ja, ook een eigen ingediende bon (`PLAN-KEUREN`) | Nee (`PLAN-LEDEN`) |
| Eigenaar | Alle bonnen van het eigen bedrijf (`EIG-LEZEN`) | Ja, via `maak_werkbon` (`EIG-AANMAKEN`) | Alleen eigen concept of afgewezen bon (`klant`, `omschrijving`, `uren`, `materiaal`) (`EIG-BEWERKEN`) | Alleen eigen concept of afgewezen bon (`EIG-INLEVEREN`) | Ja (`EIG-KEUREN`) | Ja, via `voeg_lid_toe` en `wijzig_lid` (`EIG-LEDEN`) |

### Tests per matrixcel

| Cel | Verwachting | Testbewijs |
|---|---|---|
| `ANON-LEZEN` | 0 rijen op elke tabel | `003_tenantisolatie.test.sql`: “anon krijgt 0 rijen uit bedrijven/profielen/lidmaatschappen/werkbonnen” |
| `ANON-AANMAKEN` | Geen bon aanmaken | `001_toegangsmatrix.test.sql`: “anon kan geen werkbon aanmaken” |
| `ANON-BEWERKEN` | Geen boninhoud bewerken | `004_rechtenmatrix.test.sql`: `[ANON-BEWERKEN] anon kan geen boninhoud bewerken` |
| `ANON-INLEVEREN` | Geen bon inleveren | `004_rechtenmatrix.test.sql`: `[ANON-INLEVEREN] anon kan geen bon inleveren` |
| `ANON-KEUREN` | Niet beoordelen | `001_toegangsmatrix.test.sql`: “anon kan niet beoordelen” |
| `ANON-LEDEN` | Geen leden beheren | `004_rechtenmatrix.test.sql`: alle vier asserties met `[ANON-LEDEN]` (RPC’s, direct invoegen en direct wijzigen) |
| `MON-LEZEN` | Alleen eigen bonnen in het eigen bedrijf | `001_toegangsmatrix.test.sql`: “monteur A ziet alleen zijn eigen 85 bonnen”, “monteur A ziet geen bon van iemand anders”, “monteur A ziet geen bonnen van B” |
| `MON-AANMAKEN` | Bon aanmaken via `maak_werkbon` | `001_toegangsmatrix.test.sql`: “nieuwe bon start als concept”, “klant wordt getrimd”, “omschrijving blijft bewaard” |
| `MON-BEWERKEN` | Eigen concept of afgewezen bon bewerken; andere statussen en bonnen niet | `001_toegangsmatrix.test.sql`: “monteur A mag klant van eigen concept wijzigen”, “wijziging is opgeslagen”, “monteur A kan ingediende bon niet wijzigen”, “monteur A kan bon van collega niet wijzigen”; `002_werkbonflow.test.sql`: “monteur past eigen concept aan”, “monteur past afgewezen bon aan”, “monteur kan goedgekeurde bon niet meer wijzigen” |
| `MON-INLEVEREN` | Eigen concept of afgewezen bon inleveren; bon van collega niet | `001_toegangsmatrix.test.sql`: “monteur A kan eigen concept inleveren”, “monteur A kan bon van collega niet inleveren”; `002_werkbonflow.test.sql`: “monteur levert concept in”, “monteur dient afgewezen bon opnieuw in”, “een ingediende bon kan niet nogmaals worden ingediend” |
| `MON-KEUREN` | Niet goedkeuren of afwijzen | `001_toegangsmatrix.test.sql`: “monteur A kan eigen bon niet goedkeuren” |
| `MON-LEDEN` | Geen leden beheren; eigen rol niet wijzigen | `001_toegangsmatrix.test.sql`: “monteur A kan geen lid toevoegen”, “monteur A kan geen lid wijzigen”, “monteur A kan lidmaatschap niet direct wijzigen/invoegen/verwijderen”; `004_rechtenmatrix.test.sql`: alle vier asserties met `[MON-LEDEN]` |
| `PLAN-LEZEN` | Alle bonnen van het eigen bedrijf; geen bonnen van B | `001_toegangsmatrix.test.sql`: “planner A ziet alle 100 seedbonnen plus de zojuist aangemaakte bon van A”, “planner A ziet geen bonnen van B”, “UUID van B levert planner A geen rij op”; `001_toegangsmatrix.test.sql`: “Tessa ziet in B alle 100 seedbonnen als planner” |
| `PLAN-AANMAKEN` | Bon aanmaken via `maak_werkbon` | `004_rechtenmatrix.test.sql`: `[PLAN-AANMAKEN] planner A maakt een eigen bon aan` |
| `PLAN-BEWERKEN` | Alleen eigen concept of afgewezen bon bewerken | `001_toegangsmatrix.test.sql`: “planner A kan inhoud van andermans bon niet wijzigen”; `004_rechtenmatrix.test.sql`: alle vier asserties met `[PLAN-BEWERKEN]` |
| `PLAN-INLEVEREN` | Alleen eigen concept of afgewezen bon inleveren | `001_toegangsmatrix.test.sql`: “Tessa kan in B een bon inleveren”; `004_rechtenmatrix.test.sql`: alle vijf asserties met `[PLAN-INLEVEREN]` |
| `PLAN-KEUREN` | Goedkeuren en afwijzen, ook eigen ingediende bon | `001_toegangsmatrix.test.sql`: “planner A keurt een ingediende bon goed”, “planner A wijst een ingediende bon af met reden”, “Tessa kan in B haar eigen ingediende bon goedkeuren als planner”, “planner A kan bon in B niet keuren via UUID”; `004_rechtenmatrix.test.sql`: `[PLAN-KEUREN] planner A wijst de bon van eigenaar A af` |
| `PLAN-LEDEN` | Geen leden beheren; geen lid van B worden of maken | `001_toegangsmatrix.test.sql`: “planner A kan geen lid toevoegen”, “planner A kan geen lid wijzigen”; `004_rechtenmatrix.test.sql`: alle zeven asserties met `[PLAN-LEDEN]` |
| `EIG-LEZEN` | Alle bonnen van het eigen bedrijf; geen bonnen van B | `001_toegangsmatrix.test.sql`: “eigenaar A ziet alle 100 seedbonnen plus de nieuw aangemaakte bon van A”; `003_tenantisolatie.test.sql`: “eigenaar A leest geen enkele bon van B”, “eigenaar A leest de bon van B niet via het UUID” |
| `EIG-AANMAKEN` | Bon aanmaken via `maak_werkbon` | `004_rechtenmatrix.test.sql`: `[EIG-AANMAKEN] eigenaar A maakt een eigen bon aan` |
| `EIG-BEWERKEN` | Alleen eigen concept of afgewezen bon bewerken | `004_rechtenmatrix.test.sql`: alle vijf asserties met `[EIG-BEWERKEN]` |
| `EIG-INLEVEREN` | Alleen eigen concept of afgewezen bon inleveren | `004_rechtenmatrix.test.sql`: alle vier asserties met `[EIG-INLEVEREN]` |
| `EIG-KEUREN` | Goedkeuren en afwijzen | `001_toegangsmatrix.test.sql`: “eigenaar A keurt een ingediende bon goed”; `004_rechtenmatrix.test.sql`: `[EIG-KEUREN]` (twee asserties) |
| `EIG-LEDEN` | Leden toevoegen en wijzigen via de RPC’s; direct schrijven niet | `001_toegangsmatrix.test.sql`: “eigenaar A voegt monteur B toe aan A”, “eigenaar A wijzigt en deactiveert een lid”, de laatste-eigenaar-tests, “eigenaar A kan geen lid van B wijzigen”, “eigenaar A kan geen leden aan B toevoegen”; `004_rechtenmatrix.test.sql`: beide asserties met `[EIG-LEDEN]` |

Aanvullend:

- De rolwaarde is een enum met precies drie vaste waarden. Een ongeldige of lege rol wordt door de database geweigerd; `004_rechtenmatrix.test.sql` bewijst dit met de drie asserties met prefix `[ROL]`.
- Policies lezen rollen via `public.heeft_rol(...)`. Die functie is `security definer` en leest `lidmaatschappen`, zodat een policy op `lidmaatschappen` zichzelf niet opnieuw aanroept. De lees-tests onder elke rol in `001_toegangsmatrix.test.sql` en `004_rechtenmatrix.test.sql` slagen zonder recursie.
- Niemand kan werkbonnen verwijderen; daarvoor is geen recht en geen policy.
- Een planner of eigenaar kan geen inhoud van andermans bon wijzigen, alleen beoordelen.
- De eigenaar mag ook goedkeuren. De planner is de dagelijkse rol; de eigenaar heeft dezelfde bevoegdheid plus ledenbeheer.
- Een planner of eigenaar mag een eigen ingediende bon goedkeuren. Er is geen verplichte tweede beoordelaar; dat past bij kleine teams met één planner.
- Een bon doorloopt `concept` → `ingediend` → `goedgekeurd` → `gefactureerd`, of vanaf `ingediend` naar `afgewezen`. Een afgewezen bon kan worden aangepast en opnieuw ingediend. `gefactureerd` is eindstatus.
- Planner en eigenaar kunnen een bon vanuit `ingediend`, `goedgekeurd` of `afgewezen` met een verplichte reden terugzetten naar `concept`; de monteur kan hem dan weer aanpassen. De reden en eerdere goedkeuringen blijven in het log staan.
- Uren en materiaal zijn bewerkbaar zolang de bon `concept` of `afgewezen` is. Vanaf `ingediend` vergrendelt de bestaande RLS-policy `werkbonnen_update_eigen_concept` deze velden.
- Foto's bekijken volgt de bonrechten: de monteur ziet foto's van eigen bonnen, planner en eigenaar zien alle foto's van het eigen bedrijf. Foto's toevoegen en verwijderen mag alleen de auteur van een `concept`- of `afgewezen` bon.
- Elke statuswijziging wordt in dezelfde transactie vastgelegd in `werkbon_overgangen` (van, naar, wie, wanneer en reden). De log is voor applicatierollen alleen leesbaar en niet te wijzigen, verwijderen of legen.
- De laatste actieve eigenaar van een bedrijf kan niet worden gedegradeerd of gedeactiveerd.

## Datamodel en `bedrijf_id`

| Tabel | Heeft `bedrijf_id`? | Uitleg |
|---|---|---|
| `public.bedrijven` | Nee | `id` is zelf de tenant-sleutel. Een extra `bedrijf_id` zou naar zichzelf wijzen. |
| `public.profielen` | Nee | Een profiel is één globale login. Dezelfde persoon kan bij meerdere bedrijven horen; een vaste `bedrijf_id` zou dat onmogelijk maken. |
| `public.lidmaatschappen` | Ja | Koppelt een profiel aan een bedrijf met een rol en `actief`. |
| `public.werkbonnen` | Ja | Elke bon hoort bij precies één bedrijf. |
| `public.werkbon_overgangen` | Ja | Onveranderlijk log van statusovergangen per bon; zichtbaar voor planner/eigenaar en voor de monteur bij eigen bonnen. |
| `public.werkbon_fotos` | Ja | Metadata per foto: het pad in de private bucket, type, grootte, uploader en tijdstip. Geen tijdelijke of publieke URL. |
| `auth.users` | Nee | Beheert Supabase Auth zelf; hier staan geen bedrijfsgegevens. De profieltabel en trigger koppelen een login aan een profiel. |

`werkbonnen` heeft samengestelde foreign keys naar `lidmaatschappen (bedrijf_id, user_id)` voor de auteur, indiener en beoordelaar. Daardoor kan zelfs een beheerder geen bon opslaan met een auteur of keurder uit een ander bedrijf.

## Zes wat-als-vragen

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

6. **Wat als iemand uit bedrijf B het pad van een foto van A kent of raadt?**
   De bucket is privaat en Storage-RLS koppelt elk object aan een zichtbare rij in `werkbon_fotos` en aan de rechten op de bon. B krijgt via de app-route `404`, via de publieke bucket-URL geen toegang en via de Storage API met eigen sessie een fout. De app gebruikt geen signed URL's en slaat er geen op in de database.

## Wekelijkse export

Een actieve eigenaar ziet op `/bonnen` één knop: **Goedgekeurde bonnen van deze week exporteren**. De knop downloadt één CSV (UTF-8, puntkomma, kolommen `bon_id`, `klant`, `omschrijving`, `uren`, `materiaal`, `goedgekeurd_op`) met alle bonnen van het eigen bedrijf die in de lopende kalenderweek (maandag 00:00 tot volgende maandag 00:00, `Europe/Amsterdam`) zijn goedgekeurd op `beoordeeld_op` en nog op `goedgekeurd` staan. Tekstvelden die met `=`, `+`, `-`, `@`, een tab of carriage return beginnen, krijgen een apostrof ervoor zodat spreadsheets ze niet als formule uitvoeren.

- De database-RPC `exporteer_week` vergrendelt het bedrijf en de kandidaten, bouwt de CSV en zet elke bon in dezelfde transactie op `gefactureerd`, met de bestaande overgangslog. Een fout halverwege draait alles terug.
- Twee gelijktijdige aanvragen leveren precies één `200` met bestand en één `409` zonder bonnen op. Een latere export in dezelfde week slaat gefactureerde bonnen over.
- De Edge Function `export-week` is de enige plek met de service-role-key. Hij controleert zelf het bearer-token en het actieve eigenaarslidmaatschap van het gevraagde bedrijf; monteur, planner en een eigenaar van een ander bedrijf krijgen `403`.
- De app gebruikt alleen de anon-key en het sessietoken van de gebruiker via de serverroute `/api/exporteer-week`. Er is geen exportgeschiedenis: het bestand wordt één keer geleverd.

## Beveiliging in het kort

- RLS staat aan op alle domeintabellen: `bedrijven`, `profielen`, `lidmaatschappen`, `werkbonnen`, `werkbon_overgangen` en `werkbon_fotos`. `anon` heeft alleen SELECT-rechten en geen policies, dus krijgt altijd 0 rijen; `authenticated` krijgt alleen de specifieke rechten uit de matrix.
- Schrijfacties lopen via `security definer`-functies met `set search_path = ''`; `public` en `anon` mogen ze niet uitvoeren.
- De app gebruikt alleen de anon-key en de sessie van de ingelogde gebruiker. De service-role-key staat alleen in de secrets van de Edge Function `export-week`; de functie controleert zelf het token en het actieve eigenaarslidmaatschap. De export-RPC is alleen voor `service_role` uitvoerbaar en controleert actor en bedrijf ook zelf.
- Publieke registratie staat uit. `voeg_lid_toe` accepteert alleen accounts met een bevestigd e-mailadres; `auth.users` is de bron van waarheid en wijzigingen in het login-e-mailadres worden via een trigger naar `profielen` doorgezet.
- Sessiecookies zijn `HttpOnly` en `SameSite=Lax`.
- POST-verzoeken van een andere origin worden geweigerd met `403`, zowel door Astro als door een expliciete controle in de middleware.
- De laatste eigenaar wordt onder een rijvergrendeling op alle actieve eigenaren beschermd, zodat twee gelijktijdige degradaties niet samen het bedrijf zonder eigenaar achterlaten. Zowel `wijzig_lid` als `voeg_lid_toe` voor bestaande leden gebruikt die controle.
- Lengtebeperkingen voor klant, omschrijving, afwijzingsreden en namen staan ook in de database, niet alleen in het formulier.
- Foto's staan in de private bucket `werkbon-fotos` met bucketlimiet 5 MiB en alleen `image/jpeg` en `image/png`. De uploadroute controleert daarnaast de echte bytes (magic bytes en werkelijke lengte), niet de bestandsnaam of het `Content-Type`-label van de browser.
- Het fotopad wordt door de database bepaald als `bedrijf_id/werkbon_id/foto-id.jpg|png`; de app slaat alleen dat pad en metadata op. Weergeven gebeurt via de beveiligde serverroute met de sessie van de gebruiker, zonder signed URL en zonder service-role key.
- Een werkbon met foto's kan niet worden verwijderd (`on delete restrict`). De auteur kan een foto alleen verwijderen zolang de bon `concept` of `afgewezen` is; die route verwijdert eerst het Storage-object en daarna de metadata.
- Een eigenaar blijft het profiel van een gedeactiveerd lid zien om dat lid later te kunnen heractiveren; gewone leden zien alleen actieve leden van gedeelde bedrijven.

## Tests en bewijs

```bash
npx supabase test db       # pgTAP: 415 asserties voor toegangsmatrix, werkbonflow, tenantisolatie, rechtenmatrix, statusovergangen, foto's, tellingen, weekexport, offline en conflict
npm run test:e2e           # Playwright: 23 tests voor UI-flow, statusflow, multi-bedrijf, tenantisolatie, team, CSRF, foto's, offline, conflict en dev-serverbeveiliging
npm run test:export        # weekexport: 4 HTTP-tests + 2 Playwright-UI-tests; start de Edge Function zelf
npm run test:negatief      # hoort te falen: bewuste negatieve controles
npm run check              # TypeScript/Astro-controle
npm run build              # productiebuild
```

`npm test` draait achter elkaar `test:db`, `test:e2e` en `test:export`.

Het aanvalsrapport staat in [docs/aanvalsrapport.md](docs/aanvalsrapport.md); de demo van tien minuten staat in [docs/demo-10-minuten.md](docs/demo-10-minuten.md). De nieuwe test `tests/e2e/beveiliging-devserver.spec.ts` controleert dat de dev-server geen ruwe broncode via `?raw` geeft; de rode en groene run staan in [docs/bewijs/32-devserver-rood-groen.txt](docs/bewijs/32-devserver-rood-groen.txt).

De negatieve controles in `tests/negatief/` laten zien dat de database en Storage ongeoorloofde acties echt weigeren. Zes tests falen daarom bewust: `negatieve-controle.spec.ts` (monteur keurt eigen bon goed via de API), `statusovergang-negatief.spec.ts` (planner factureert een concept direct), `foto-toegang-negatief.spec.ts` (planner B opent de foto van monteur A via het exacte Storage-pad), `export-week-negatief.spec.ts` (planner roept de service-role-only export-RPC aan), `conflict-negatief.spec.ts` (een oude app overschrijft een ingediende bon) en `offline-dubbel-negatief.spec.ts` (twee keer versturen geeft geen tweede bon). De normale suites draaien alleen `tests/e2e` en `tests/export`; de negatieve tests staan in een aparte Playwright-configuratie en worden nooit overgeslagen.

Let op: E2E- en negatieve tests laten testdata achter. Draai daarom vóór een schone pgTAP-run eerst `npx supabase db reset`.

### Screenshots

- [Inloggen](docs/bewijs/01-inloggen.png)
- [Monteur: eigen werkbonnen](docs/bewijs/02-monteur-lijst.png)
- [Monteur: concept met bewerk- en inleveractie](docs/bewijs/03-monteur-concept.png)
- [Planner: bon beoordelen](docs/bewijs/04-planner-beoordeel.png)
- [Planner: goedgekeurde bon](docs/bewijs/05-planner-goedgekeurd.png)
- [Twee bedrijven: Tessa als planner in bedrijf B](docs/bewijs/06-twee-bedrijven-b.png)
- [Eigenaar: team en rollen](docs/bewijs/07-eigenaar-team.png)
- [Geen toegang tot bon van bedrijf B](docs/bewijs/08-geen-toegang-tot-bon-b.png)
- [Monteur: ingediend, uren en materiaal vergrendeld](docs/bewijs/09-monteur-ingediend-vergrendeld.png)
- [Planner: terugzetten met reden](docs/bewijs/10-planner-terugzetten-reden.png)
- [Historie met eerdere goedkeuring en reden](docs/bewijs/11-historie-overgangen.png)
- [Planner: gefactureerd en definitief](docs/bewijs/12-gefactureerd-definitief.png)
- [Monteur: foto toegevoegd op de bon](docs/bewijs/13-fotos-bon.png)
- [Planner B: foto van A geweigerd via de exacte route](docs/bewijs/14-foto-geweigerd-b.png)
- [Monteur: serverfout bij een foto groter dan 5 MB](docs/bewijs/15-foto-validatie.png)
- [Monteur: foto verwijderd, lege fotosectie](docs/bewijs/16-foto-verwijderd.png)
- [Eigenaar: knop voor weekexport](docs/bewijs/25-weekexport-knop.png)
- [Eigenaar: geëxporteerde bonnen staan op gefactureerd](docs/bewijs/26-weekexport-gefactureerd.png)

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
- **Overgangslog is append-only voor de applicatie.** `anon` en `authenticated` kunnen de log alleen lezen via RLS; wijzigen, verwijderen en legen worden door rechten en triggers geweigerd. Tabelbeheer en de seed kunnen tijdens onderhoud of een reset om die triggers heen. Bestaande seedbonnen hebben geen historie; het log start bij de eerste overgang na de migratie.
- **Foto's zijn privé en vergrendelen met de bon.** Een foto toevoegen of verwijderen kan alleen de auteur van een `concept`- of `afgewezen` bon; na inleveren blijven de foto's staan en zijn ze alleen te bekijken volgens de bonrechten. Een bon met foto's kan niet worden verwijderd (`on delete restrict`); eerst moet de auteur de foto's verwijderen, wat het Storage-object en de metadata opruimt. Er worden geen signed URL's gebruikt of opgeslagen.
- **Fotolimiet en bestandscontrole.** Maximaal 5 MiB per foto en alleen JPEG/PNG op basis van magic bytes. De bucketlimiet is een tweede slot op de deur; de serverroute weigert te grote of verkeerde bestanden al daarvoor. Foto's worden niet bewerkt; EXIF-gegevens blijven behouden.
- **Weekexport is een eenmalige levering.** De export markeert alle bonnen in het bestand in dezelfde databasetransactie als `gefactureerd`. Daarom bestaat er geen exportgeschiedenis of herdownload: een volgende export bevat die bonnen nooit meer. Mislukt de transactie, dan is niets gefactureerd. Gaat pas na de commit de verbinding stuk, dan zijn de bonnen wel gefactureerd; dat kan een HTTP-download niet terugdraaien. De grens van de week staat vast op `Europe/Amsterdam` en op `beoordeeld_op`.
- **Tekenfunctionaliteit is nog niet gebouwd.** De klant laten tekenen op de telefoon vraagt om een apart ontwerp met een eenmalige klantlink of token, omdat `anon` bewust nergens toegang toe heeft.

## Terugdraaien

Het werk staat in één commit op de branch `stap-06-opzetten` en is niet naar `main` gepusht. Terug naar de situatie vóór deze stap:

```bash
git reset --hard 2d50966
```

De oplevercommit is op te vragen met `git rev-parse HEAD`.
