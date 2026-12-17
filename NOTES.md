# Notities — snel blijven bij 50.000 bonnen

Datum: 2026-12-16

## Meetmethode

- **Omgeving:** lokale Supabase (`127.0.0.1:56322`) en lokale Astro-devserver van deze branch. Poort 4321 was in gebruik door een andere werkmap; daarom is de nulmeting gedaan op poort 4324 vanuit een aparte, schone werkmap op dezelfde HEAD, en de nameting op poort 4323 vanuit deze werkmap.
- **Data:** 200 seedbonnen plus 49.900 tijdelijke extra bonnen in bedrijf A (samen 50.000); bedrijf B blijft op 100. Na de bulkinsert is `ANALYZE public.werkbonnen` uitgevoerd zodat autovacuum de meting niet vertekent. De extra bonnen worden na het bewijs verwijderd met `npx supabase db reset`.
- **Gebruiker:** ingelogd als `planner-a@werkbon.test` (planner van bedrijf A, ziet alle bonnen van A).
- **Browser-meting:** Playwright Chromium, 1440×1000, naar `/bonnen` (nulmeting op `http://127.0.0.1:4324`, nameting op `http://127.0.0.1:4323`). Eén warme aanvraag vooraf, daarna vijf keer `page.goto` met `waitUntil: 'load'`. Per run vastgelegd: TTFB (`responseStart - requestStart`), `DOMContentLoaded`, laadtijd, responsgrootte, aantal zichtbare tabelrijen en de getoonde statistiek “Totaal”. De mediaan van de vijf TTFB-waarden is de hoofdwaarde voor de grens van 300 ms.
- **Databasemeting:** `EXPLAIN (ANALYZE, BUFFERS, VERBOSE)` in een transactie met `set local role authenticated` en de JWT-claim van planner A, zodat RLS precies zo werkt als in de app. De query is dezelfde select als de lijst: `select * from public.werkbonnen where bedrijf_id = … order by aangemaakt_op desc limit 1000`.
- **Bestanden:** ruwe browseruitvoer in `docs/bewijs/22-nulmeting-http.txt`, queryplan in `docs/bewijs/22-nulmeting-explain.txt`, screenshot in `docs/bewijs/22-nulmeting-lijst.png`.

## Nulmeting (vóór paginering)

- **Browser:** TTFB-mediaan **112,2 ms** (5 runs: 118,7 / 112,2 / 93,4 / 92,3 / 122,2 ms). `DOMContentLoaded`-mediaan 242,6 ms (287,6 / 206,7 / 237,3 / 242,6 / 275,4 ms).
- **Respons:** 509.984 bytes, 1.000 tabelrijen in de DOM en statistiek “Totaal” = **1.000**. De lijst toont dus maar 1.000 van de 50.000 bonnen, omdat de query op `.limit(1000)` staat en statusfilters en tellingen daarna in de app gebeuren.
- **Databasequery:** `Execution Time: 11,003 ms`, `Planning Time: 0,466 ms`. Het plan gebruikt de bestaande index `werkbonnen_bedrijf_idx` (Index Scan op `bedrijf_id` en aflopend op `aangemaakt_op`), leest 1.000 rijen en filtert daarna de RLS-policy per rij.
- **Conclusie:** de laadtijd lijkt al onder 300 ms te zitten, maar alleen omdat de pagina stopt bij 1.000 rijen en de rest stil weglaat. De winst zit in volledige, gepagineerde gegevens zonder 1.000 rijen per keer te renderen.

## Nameting (na paginering en tellingen-RPC)

Eerste poging zonder RPC: de paginaquery was 1,183 ms, maar de vijf losse `count`-queries deden elk ongeveer 350 ms. De TTFB-mediaan was daardoor 764,8 ms (5 runs: 785,4 / 927,6 / 764,8 / 757,3 / 764,3 ms). Een index op `(bedrijf_id, status)` of met `INCLUDE (aangemaakt_door)` hielp niet: in een teruggedraaide transactie bleef de tellende query 327–330 ms doen, omdat de RLS-policy per rij bleef draaien. Daarom zijn de tellingen verplaatst naar `public.werkbon_status_tellingen(bedrijf_id)`, die de rol één keer per aanroep controleert en daarna één aggregate-query doet. De paginaquery en alle policies zijn ongewijzigd gebleven.

| Meting | Vóór | Na (zonder RPC) | Na (met RPC) |
|---|---:|---:|---:|
| TTFB-mediaan | 112,2 ms | 764,8 ms | **34,3 ms** |
| `DOMContentLoaded`-mediaan | 242,6 ms | 780,6 ms | **46,3 ms** |
| Responsgrootte | 509.984 bytes | 36.834 bytes | 36.834 bytes |
| Getoonde rijen | 1.000 (onvolledig) | 25 | 25 |
| Getoond totaal | 1.000 van 50.000 | 50.000 van 50.000 | 50.000 van 50.000 |

- **Browser nameting (met RPC):** TTFB 5 runs: 33,8 / 33,7 / 35,9 / 33,6 / 34,3 ms. `DOMContentLoaded`: 47,6 / 43,7 / 50,2 / 46,3 / 44,0 ms. Elke run toont 25 rijen, “Totaal” 50.000 en “Pagina 1 van 2000 · 50000 bonnen”.
- **Databasequery pagina:** `Execution Time: 1,183 ms`, `Planning Time: 0,730 ms`; 25 rijen, 393 buffers.
- **Databasequery tellingen-RPC:** `Function Scan` met `Execution Time: 13,775 ms`, `Planning Time: 0,044 ms` als planner A (5 statusrijen, 2.207 buffers). Als monteur A: 4,271 ms, omdat alleen de eigen rijen worden geteld.
- **Geen index toegevoegd:** de bestaande index volstaat voor de paginaquery en de tellingen-RPC doet één aggregate-scan zonder per-rij RLS-functie. Een extra index zou hier niets opleveren.
- **Bestanden nameting:** `docs/bewijs/23-nameting-http.txt`, `docs/bewijs/23-nameting-explain.txt` (tussenmeting met vijf counts en indexproeven), `docs/bewijs/23-nameting-explain-rpc.txt` (queryplan met RPC) en `docs/bewijs/23-nameting-lijst.png`.

### EXPLAIN ANALYZE in eigen woorden

**Vóór (`.limit(1000)`):** het plan is `Limit → Index Scan using werkbonnen_bedrijf_idx`. De index zoekt alle rijen van bedrijf A en levert ze al op `aangemaakt_op` aflopend. De `Limit` stopt na 1.000 rijen, waardoor de query maar 11 ms kost en 3.300 buffers raakt. Bij elke bekeken rij wordt wel de RLS-filter gecontroleerd. Het probleem zit dus niet in de query, maar in wat de app ermee doet: 1.000 brede rijen ophalen en renderen, en de overige 49.000 stil weglaten.

**Na, paginaquery:** het plan is `Limit → Incremental Sort → Index Scan using werkbonnen_bedrijf_idx`. De index levert de rijen op datum; de `Incremental Sort` sorteert alleen gelijke datums nog op `id`, zodat de paginering stabiel is. De `Limit` stopt nu na 25 rijen: 1,18 ms en 393 buffers. De RLS-filter draait nog steeds per bekeken rij, maar dat zijn er nu maar 26 in plaats van 1.000.

**Tussenmeting, vijf losse tellingen:** één `count`-query was een `Aggregate → Seq Scan on werkbonnen`. De `Seq Scan` moest alle 50.000 rijen bekijken en per rij de RLS-policy uitvoeren, die op zijn beurt `heeft_rol` aanriep. Dat kostte ongeveer 350 ms per telling; vijf tellingen tegelijk maakten er samen 765 ms van. De indexproeven veranderden daar niets aan: ook via een index bleef de per-rij RLS-controle de tijd bepalen.

**Na, tellingen-RPC:** het plan is een `Function Scan` op `werkbon_status_tellingen`. Binnen de functie wordt de rol één keer gecontroleerd; daarna telt één aggregate-query de 50.000 rijen in ongeveer 14 ms. De rechten worden nog steeds per aanroep uit `lidmaatschappen` gelezen en de paginaquery blijft onder de bestaande RLS-policy vallen.

## Controle en bewijs

- **Op 50.000 bonnen:** dev-server op `http://127.0.0.1:4323` gestart en gecontroleerd (`GET /login` → HTTP 200). Screenshot van de volledige lijst met 25 rijen en “Pagina 1 van 2000 · 50000 bonnen”: `docs/bewijs/24-paginering-50k.png`.
- **Database terug naar seed:** `npx supabase db reset` (verwijdert de tijdelijke 49.900 meetbonnen; 2 bedrijven, 200 bonnen).
- **pgTAP:** `npm run test:db` → 7 bestanden, **322 tests**, `Result: PASS`. Inclusief de bestaande toegangsmatrix, tenantisolatie en rechtenmatrix en het nieuwe `007_werkbon_tellingen.test.sql` met 18 asserties (anon geen execute, monteur alleen eigen, planner/eigenaar eigen bedrijf, twee met wisselende rol per bedrijf, ingetrokken lidmaatschap).
- **Typecontrole en build:** `npm run check` en `npm run build` → 0 fouten, 0 waarschuwingen, 0 hints; build compleet.
- **E2E:** `npx playwright test` (bestaande config, tests ongewijzigd) → **17 passed**, 0 failed. Daarna opnieuw `npx supabase db reset` en `npm run test:db` → opnieuw 322 tests groen; de lokale database staat weer op de schone seed.
- **Niet aangepast:** bestaande tests, policies, grants en migraties. De nieuwe RPC heeft alleen execute-recht voor `authenticated` en leest de rol per aanroep.

# Notities — CI-pipeline

Datum: 2026-12-16

## Groene pipeline

- **Workflow:** `.github/workflows/ci.yml`, drie losse jobs: `controle`, `database` en `e2e`.
- **Groene run:** [run #1](https://github.com/Reevan878/Werkbon/actions/runs/49800625186) op commit `cb466ef`, poging 1.
- **Doorlooptijd:** 3m 52s (van 12:50:16 tot 12:54:08 UTC), onder de 10 minuten.
- **Uitslag:** alle drie de jobs geslaagd; geen retries en geen overgeslagen stappen.
  - `controle`: 36s — `npm ci`, `npm run check`, `npm run build`.
  - `database`: 184s — pgTAP: 6 bestanden, 304 tests, `PASS`.
  - `e2e`: 228s — Playwright: 17 tests, `17 passed`.
- **Sleutels:** de workflow gebruikt geen sleutels. De lokale anon-key wordt per run uit `supabase status -o env` in een gitignored `.env` gezet, gecontroleerd op precies twee regels en daarna verwijderd.
- **Dev server:** `npm run dev -- --host 127.0.0.1 --port 4321` gestart; `/login` gaf HTTP 200.
- **Screenshots:** [dev server](docs/bewijs/17-dev-server.png) en [groene pipeline](docs/bewijs/18-pipeline-groen.png).

## Mergeblokkade

- **Repo publiek:** GitHub Free ondersteunt branch protection niet op een privérepo; de repo is daarom publiek gemaakt.
- **`main` beschermd:** verplichte statuschecks `controle`, `database` en `e2e`, strict (branch moet up-to-date zijn), `enforce_admins` aan, geen force pushes en geen deletions.
- **Alleen via pull request:** `main` accepteert geen directe pushes; een PR heeft geen verplichte approvals nodig.

## Bewijs: expres rode pipeline

- **Proofbranch:** `bewijs/rode-policy`, commit `24c2bf9`, met één extra migratie `supabase/migrations/202612160012_bewust_kapot.sql`.
- **Expres kapot:** de policy `werkbonnen_anon_leest_alles` geeft `anon` met `using (true)` leesrecht op alle `werkbonnen`. Dat is bewust onveilig en mag niet gemerged worden.
- **Rode run:** [run #2](https://github.com/Reevan878/Werkbon/actions/runs/49802554756), status `failure`, doorlooptijd 2m 46s, poging 1.
  - `controle`: geslaagd, 29s.
  - `database`: gefaald, 2m 19s. pgTAP: 304 tests, `Failed test 4: "anon krijgt 0 rijen uit werkbonnen"`, `Result: FAIL`.
  - `e2e`: gefaald, 2m 43s.
- **Merge geblokkeerd:** [PR #2](https://github.com/Reevan878/Werkbon/pull/2) staat open als ready for review en is niet gemerged. GitHub API: `mergeable: MERGEABLE` (geen conflict), `mergeStateStatus: BLOCKED`, `statusCheckRollup.state: FAILURE`; verplichte checks zijn `controle`, `database` en `e2e` met `enforce_admins` aan.
- **Screenshots:** [rode pipeline](docs/bewijs/19-pipeline-rood.png), [PR met rode checks](docs/bewijs/20-pull-request-rood.png) en [merge geblokkeerd](docs/bewijs/21-merge-geblokkeerd.png). De laatste is een samenvatting van de merge-status uit de GitHub API; de officiële run- en PR-links hierboven zijn leidend.
- **Niet mergen:** de proofbranch en PR #2 blijven bewust open staan als bewijs.

## Terugdraaien

- **Opgeleverd werk:** commit `4257043` (`42570436647c6e743fbb1004f0ca0a12eafd7dae`) bevat de workflow, `NOTES.md` en alle screenshots. De commit daarna voegt alleen deze terugdraai-notitie toe.
- **Terug naar de situatie vóór deze CI-stap:** `git reset --hard 7c6330f`.
- **Terug naar het opgeleverde werk:** `git reset --hard 4257043`.

# Notities — klantenlijst

Datum: 2026-12-16

## Nulmeting vóór de migraties

De lokale database stond vóór deze stap op 206 bonnen (bedrijf A: 106, B: 100) door testresten. Daarom is eerst `npx supabase db reset` uitgevoerd. Hieronder staat de schone seedstand die als nulmeting dient.

| Moment | Bonnen | Bonnen zonder klant | Klanten bedrijf A | Klanten bedrijf B |
|---|---:|---:|---:|---:|
| Voor (na reset, oude kolom `klant`) | 200 | 0 | 100 | 100 |

- **Bonnen zonder klant:** vóór de migraties = `klant is null` of `length(trim(klant)) = 0`. De kolom is `not null` met een trim-check, dus dit is 0.
- **Klanten per bedrijf:** vóór de migraties = aantal verschillende niet-lege waarden in `werkbonnen.klant` binnen dat bedrijf. Elke seedbon heeft een uniek achtervoegsel (bijvoorbeeld `Bakkerij De Vries A-001`), daarom zijn het 100 per bedrijf.

## Na de migraties

| Moment | Bonnen | Bonnen zonder klant | Klanten bedrijf A | Klanten bedrijf B |
|---|---:|---:|---:|---:|
| Voor (na reset, oude kolom `klant`) | 200 | 0 | 100 | 100 |
| Na vullen (`klanten` gevuld, `klant_id` gekoppeld) | 200 | 0 | 100 | 100 |
| Na verplicht maken (`klant_id not null`) | 200 | 0 | 100 | 100 |

- **Na vullen:** `bonnen zonder klant` = `klant_id is null`; dat is 0. Alle 200 bonnen zijn gekoppeld aan 200 klantrijen (100 per bedrijf). De 100 klanten per bedrijf zijn gelijk aan de 100 verschillende klantteksten per bedrijf, omdat de seed elke bon een unieke klanttekst geeft.
- **Na verplicht maken:** dezelfde aantallen; `klant_id` is `not null` en de oude kolom `klant` is ongewijzigd gebleven.

### Gecontroleerd in een transactie die is teruggedraaid

- `Jansen BV` en `jansen b.v.` in bedrijf A leveren samen één klant met genormaliseerde naam `jansen bv`.
- Dezelfde `Jansen BV` in bedrijf B levert een tweede, aparte klant. Totaal over beide bedrijven: 2 klanten met `jansen bv`, één per bedrijf.
- Een bon met klantnaam `...` wordt geweigerd met `klant_verplicht` (SQLSTATE `22023`); er ontstaat geen lege klant.
- Een bon van bedrijf A koppelen aan een klant van bedrijf B wordt geweigerd door de samengestelde FK `werkbon_klant_binnen_bedrijf`.
- `anon` leest 0 rijen uit `klanten`; `authenticated` heeft in deze stap geen leesrecht op `klanten`.
- Na de rollback zijn de aantallen ongewijzigd: 200 bonnen, 200 klanten, 0 bonnen zonder `klant_id`.

# Notities — foto's en private opslag

Datum: 2026-12-16

## Besluiten

- **Private bucket:** `werkbon-fotos`, `public = false`, limiet 5 MiB (5.242.880 bytes), alleen `image/jpeg` en `image/png`.
- **Pad in de database, geen URL:** `werkbon_fotos.pad` is `bedrijf_id/werkbon_id/foto-id.jpg|png`. De database genereert en controleert het pad. De app slaat geen signed of publieke URL op.
- **Servercontrole op bytes:** de uploadroute leest de werkelijke bytes en controleert magic bytes en lengte. Bestandsnaam en `Content-Type`-label van de browser bepalen het type niet. De bucketlimiet blijft als tweede slot.
- **Bekijken via sessie en RLS:** de app-route `/bonnen/[id]/fotos/[fotoId]` controleert de sessie en haalt de bytes met de sessie van de gebruiker uit Storage. Er is geen service-role key en geen signed URL.
- **Rechten:** foto's toevoegen en verwijderen mag alleen de auteur van een `concept`- of `afgewezen` bon. Bekijken volgt de bestaande bonrechten (monteur eigen bonnen; planner/eigenaar eigen bedrijf).
- **Verwijderregel:** `werkbon_fotos` heeft `on delete restrict` naar `werkbonnen`. Een bon met foto's kan niet worden verwijderd. De auteur verwijdert een foto via de app; die actie verwijdert eerst het Storage-object en daarna de metadata.
- **Geen signed URL's en geen tekenfunctionaliteit:** tekenen op de telefoon is nog niet gebouwd en vraagt om een apart ontwerp met een eenmalige klantlink of token.

## Bewijs

- **pgTAP:** 304 asserties in 6 bestanden groen na `npx supabase db reset`. Nieuw: `supabase/tests/006_werkbon_fotos.test.sql` met 30 asserties voor bucket, RLS, paden, validatie en verwijderregel.
- **Playwright E2E:** 17 tests groen, waarvan 5 nieuwe fototests in `tests/e2e/fotos.spec.ts` en `tests/e2e/fotos-ui.spec.ts`.
- **Negatieve controle:** 3 tests falen expres, waaronder `tests/negatief/foto-toegang-negatief.spec.ts`. Die test bewijst eerst dat Storage-RLS de download van B weigert en faalt daarna op de verwachting dat B de bytes toch kreeg.
- **Controles:** `npm run check` (0 fouten), `npm run build` en de vier screenshots in `docs/bewijs/13` tot en met `16`.
- **Reset nodig:** na E2E- en negatieve tests kloppen de seedtellingen niet meer voor pgTAP. Daarom eerst `npx supabase db reset` en dan `npm test`.

# Notities — wekelijkse export

Datum: 2026-12-16

## Besluiten

- **Alleen eigenaar:** de exportknop en de serverroute zijn alleen voor een actieve eigenaar. De Edge Function `export-week` controleert zelf het bearer-token via Supabase Auth en daarna het actieve lidmaatschap met rol `eigenaar` voor het gevraagde bedrijf. Monteur, planner en een eigenaar van een ander bedrijf krijgen `403`; zonder of met een ongeldig token `401`.
- **Week en bestand:** de lopende kalenderweek maandag 00:00 tot volgende maandag 00:00 in `Europe/Amsterdam`, geselecteerd op `beoordeeld_op` en alleen zolang de status `goedgekeurd` is. Het bestand is één UTF-8 CSV met puntkomma's en de kolommen `bon_id`, `klant`, `omschrijving`, `uren`, `materiaal`, `goedgekeurd_op`. Tekstwaarden die met `=`, `+`, `-`, `@`, tab of CR beginnen krijgen een apostrof als tekstmarkering. Bij nul kandidaten volgt `409` en geen leeg bestand.
- **Eén transactie:** `public.exporteer_week(p_actor, p_bedrijf_id, p_nu default now())` is `security definer`, heeft `search_path = ''` en is alleen uitvoerbaar door `service_role`. De functie vergrendelt eerst de bedrijfsrij en daarna de kandidaten, bouwt de CSV en roept de bestaande overgangsregels aan. Daardoor wordt elke bon in dezelfde transactie `gefactureerd` met de bestaande logtrigger en de gecontroleerde actor. Elke fout draait alles terug.
- **Geen dubbele export:** de bedrijfsvergrendeling serialiseert gelijktijdige aanvragen. De eerste krijgt `200` met CSV, de wachtende aanvraag ziet daarna geen kandidaten en krijgt `409`. De knop gaat bovendien direct op vergrendeld en stuurt de gebruiker pas na afloop van de aanvraag opnieuw.
- **Sleutelgrens:** de service-role-key wordt alleen gelezen uit de secrets van de Edge Function (`SUPABASE_URL` en `SUPABASE_SERVICE_ROLE_KEY`). De app gebruikt alleen de anon-key en het sessietoken; de serverroute `/api/exporteer-week` stuurt dat token mee aan de functie. Er staat geen service-role-key in `src`, `.env.example` of de workflow.
- **Ruling — leesrecht voor de rolcontrole:** de migraties gaven `service_role` geen tabelrecht op `lidmaatschappen`, waardoor de functie bij de eigen rolcontrole `403` van PostgREST kreeg. In de nieuwe migratie is daarom alleen `select` op `public.lidmaatschappen` aan `service_role` toegevoegd. Geen bestaande rol, RLS-policy, grant of bestaande RPC is gewijzigd. Kosten als dit niet nodig blijkt: één extra leesrecht voor de toch al beheerrol `service_role`, die alleen in de functiesecret staat.
- **Grens van mislukken:** falen tijdens de transactie betekent nul gefactureerde bonnen. Gaat de verbinding pas na de commit stuk, dan zijn de bonnen wel gefactureerd; dat kan een HTTP-download niet terugdraaien. De UI zegt daarom na een onbekende fout alleen dat de export niet is afgerond en dat de status gecontroleerd moet worden.
- **Geen extra's:** geen exportgeschiedenis, herdownload van een eerdere batch, e-mail, PDF of datumkiezer. Bestaande tests, RLS, policies en RPC's zijn niet aangepast. `tsconfig.json` sluit `supabase/functions` uit van de Astro-typecontrole, omdat die Deno-code is.

## Bewijs

- **pgTAP:** na `npx supabase db reset` en `npx supabase test db` → 8 bestanden, **351 tests**, `Result: PASS`. Nieuw is `supabase/tests/008_weekexport.test.sql` met 29 asserties: rechten, weigering van monteur/planner/eigenaar B, weekgrenzen in CET en over de zomertijdovergang, CSV-quoting, neutraliseren van spreadsheetformules (`=`, `+`, `@`), status en log, tweede export leeg, en rollback halverwege met een tijdelijke testtrigger (tweede bon faalt; beide blijven `goedgekeurd`, geen log).
- **Reviewfix:** de frisse reviewer vond één Important-punt: spreadsheetformule-injectie via tekstvelden. Eerst faalde de nieuwe test op alle drie de velden; daarna is de neutralisatie in de export-RPC toegevoegd en werd de test groen.
- **Export-API en -UI:** `npm run test:export` start de functie zelf en draait 4 Node-tests plus 2 Playwright-tests. Groen: ongeldig token `401`; monteur, planner en eigenaar B op A `403`; eigenaar B exporteert alleen B; twee gelijktijdige aanvragen geven één `200` en één `409` zonder dubbele CSV-regels en met één overgangslog per bon; de knop downloadt één keer, zet de bonnen op `gefactureerd` en een tweede klik geeft een melding zonder download; planner en monteur zien geen knop en krijgen `403` van de serverroute; de service-role-key staat alleen in de functie.
- **Volledige suite:** vanuit schone seed `npm test` → exit 0: pgTAP 351/351 groen, bestaande Playwright-suite 17/17 groen, export 4/4 API-tests en 2/2 UI-tests groen.
- **Expres rood:** `npm run test:negatief` → exit 1 met precies 4 bewust falende tests. Nieuw is `tests/negatief/export-week-negatief.spec.ts`: de planner roept `exporteer_week` rechtstreeks aan; eerst wordt bewezen dat de database met `42501` weigert en de bon `goedgekeurd` blijft, daarna faalt de test bewust op de verwachting dat de bon toch `gefactureerd` is. De drie bestaande negatieve controles falen ook nog steeds om hun eigen bewezen reden.
- **Controle en build:** `npm run check` → 0 fouten, 0 waarschuwingen, 0 hints; `npm run build` → compleet.
- **Dev server:** `astro dev --host 127.0.0.1 --port 4325` gestart; `GET /login` gaf HTTP 200. De UI-tests draaien tegen een eigen dev server op poort 4320 met de functie ernaast.
- **Screenshots:** [knop voor weekexport](docs/bewijs/25-weekexport-knop.png) en [geëxporteerde bonnen op gefactureerd](docs/bewijs/26-weekexport-gefactureerd.png).

## Terugdraaien

- **Vóór deze stap:** commit `4890a3d4488c2d967cdb61dfd58797796e360cd3`.
- **Opgeleverd werk:** één nieuwe commit op branch `stap-09-opzetten`, niet naar `main` gepusht. De hash is op te vragen met `git rev-parse HEAD`.
- **Terug naar vóór deze stap:** `git reset --hard 4890a3d`.

# Notities — offline werkbonnen

Datum: 2026-12-17

## Besluiten

- **Lokale wachtrij:** IndexedDB (`werkbon-offline`, store `wachtrij`), per gebruiker en bedrijf. Elke bon krijgt vooraf een UUID van de browser. Sluiten en heropenen verliest de wachtrij niet.
- **Precies één keer:** de nieuwe `security definer`-RPC `maak_werkbon_met_id(p_id, p_bedrijf_id, p_klant, p_omschrijving)` maakt de bon met het vaste client-id. Bestaat het id al voor dezelfde gebruiker en hetzelfde bedrijf, dan geeft de RPC het bestaande id terug; een ander bedrijf of andere gebruiker krijgt `23505`. Alleen `authenticated` mag uitvoeren. Bestaande RPC's, policies, grants en migraties zijn ongewijzigd.
- **Versturen:** `nieuw.astro` slaat eerst lokaal op en probeert daarna te versturen via `POST /api/werkbonnen`. Die route gebruikt de sessie-Supabase en roept `maak_werkbon_met_id` aan; er is geen service-role key en geen tweede backend. Een bon verdwijnt pas uit de wachtrij na een geslaagde `200`. Netwerkfout, 5xx of 401 laat hem staan; een permanente 4xx toont een melding en blijft zichtbaar. De teller telt alle wachtende bonnen van de actieve gebruiker/het actieve bedrijf.
- **Status “Nog niet verstuurd”:** lokale weergave, geen nieuwe database-enum en niet opgeteld bij de serverstatistieken. De bon staat bovenaan de lijst bij “Alle” en in de offline-shell; de zijbalk toont op elke ingelogde pagina “Nog te versturen: N”.
- **Offline openen:** eigen kleine service worker `public/offline-sw.js` cachet alleen `/offline` (statische shell zonder serverdata). Offline navigaties krijgen die shell; de shell leest de IndexedDB-wachtrij en probeert bij `online` opnieuw te versturen. De laatst actieve gebruiker/bedrijf staat lokaal voor de shell en wordt bij uitloggen gewist. Geen sync-library gebruikt.
- **Fout tijdens eerste antwoord:** als de server de bon al opsloeg maar de response verloren ging, blijft de bon in de wachtrij. De volgende poging gebruikt hetzelfde id en levert geen tweede bon op.

## Bewijs

- **pgTAP:** na `npx supabase db reset` en `npx supabase test db` → 9 bestanden, **369 tests**, `Result: PASS`. Nieuw is `supabase/tests/009_werkbon_lokaal_id.test.sql` met 18 asserties: rechten, eerste aanroep, tweede aanroep met hetzelfde id (één rij), id-botsing met andere gebruiker/bedrijf, validatie en bestaande `maak_werkbon`.
- **Playwright E2E:** `npm test` → 19 passed. Nieuw zijn twee tests in `tests/e2e/offline.spec.ts`: offline bon opslaan, badge “Nog niet verstuurd” en teller zien, app sluiten/heropenen offline, daarna verbinden en precies één bon op de server; en een verloren antwoord na een geslaagde eerste poging met daarna opnieuw versturen en nog steeds één bon. Bestaande 17 tests zijn ongewijzigd en groen.
- **Export:** dezelfde `npm test` run: 4 API-tests en 2 UI-tests groen.
- **Expres rood:** `npm run test:negatief` → **5 failed**, waarvan nieuw `tests/negatief/offline-dubbel-negatief.spec.ts`. Die bewijst eerst dat twee keer versturen met hetzelfde id één bon oplevert en faalt daarna bewust op de verwachting dat er twee zijn (`Expected: 2, Received: 1`). De vier bestaande negatieve controles falen nog steeds om hun eigen bewezen reden.
- **Controle en build:** `npm run check` → 0 fouten, 0 waarschuwingen, 0 hints; `npm run build` → compleet.
- **Dev server:** `npm run dev -- --host 127.0.0.1 --port 4326` gestart; `GET /login` gaf HTTP 200.
- **Screenshots:** [offline bon nog niet verstuurd](docs/bewijs/27-offline-nog-niet-verstuurd.png) en [na synchronisatie](docs/bewijs/28-offline-gesynchroniseerd.png).
- **Database terug naar seed:** na de testruns `npx supabase db reset` uitgevoerd; de lokale database staat weer op de schone seed (2 bedrijven, 200 bonnen).

## Terugdraaien

- **Vóór deze stap:** commit `7c8db26`.
- **Opgeleverd werk:** één nieuwe commit op branch `stap-10-opzetten`, niet naar `main` gepusht. De hash is op te vragen met `git rev-parse HEAD`.
- **Terug naar vóór deze stap:** `git reset --hard 7c8db26`.

# Notities — conflictregel bij opslaan

Datum: 2026-12-17

## Besluiten

- **Regel vóór het bouwen vastgelegd:** `docs/conflicten.md` beschrijft in gewone taal dat de app de basisversie meestuurt en dat de server alleen opslaat als de gebruiker de auteur is, de bon nog `concept` of `afgewezen` is en de versie nog klopt. Bij een conflict wint de server en krijgt de gebruiker een melding. De regel is goedgekeurd voordat de database en app werden aangepast.
- **Versie op de bon:** de nieuwe migratie voegt `werkbonnen.versie` toe (start op 1). Een trigger verhoogt de versie bij iedere wijziging op de bon, ook bij statuswijzigingen via de bestaande RPC's. Daardoor maakt elke serverwijziging een oude appversie ongeldig.
- **Beveiligde opslag:** de nieuwe `security definer`-RPC `bewaar_werkbon(p_id, p_versie, p_klant, p_omschrijving, p_uren, p_materiaal)` vergrendelt de bon, controleert auteur, actieve rol, status en basisversie en werkt daarna alleen klant, omschrijving, uren en materiaal bij. Bij een conflict of een ingediende/goedgekeurde/gefactureerde bon volgt `conflict` (SQLSTATE `P0001`) zonder wijziging van de bon, status of het overgangslog. De RPC is alleen uitvoerbaar door `authenticated`; `anon` niet.
- **Bestaande rechten en gedrag:** bestaande status-RPC's, het overgangslog, RLS-policies, grants, sleutels, migraties, seed en bestaande tests zijn niet gewijzigd. De bestaande directe update blijft bestaan voor de oude tests en bestaande functionaliteit, maar de app gebruikt die route niet meer. Een handmatige database-aanroep buiten de app valt daardoor buiten de versiecontrole; op een ingediende bon blijft ook die route door RLS geblokkeerd.
- **App:** `bonnen/[id].astro` stuurt de verborgen `versie` mee en roept `bewaar_werkbon` aan. Bij een conflict toont de pagina een melding, blijft de serverstand zichtbaar, worden de niet-opgeslagen velden apart getoond en verdwijnt de bewerkvorm tot de bon opnieuw geladen is. Zo kan dezelfde oude invoer niet nog eens worden opgeslagen.
- **Geen extra's:** geen volledige offline bewerkingswachtrij voor bestaande bonnen, geen betaalmethode om een conflict te negeren en geen wijziging van de statusregels. De planner wordt niet geblokkeerd als de monteur offline is; het conflict wordt bij opslaan ontdekt.

## Bewijs

- **pgTAP:** na `npx supabase db reset` en `npx supabase test db` → 10 bestanden, **415 tests**, `Result: PASS`. Nieuw is `supabase/tests/010_werkbon_conflict.test.sql` met 46 asserties: afscherming, auteur en rol, juiste basisversie, oude versie, statuswijzigingen, ingediend/goedgekeurd/gefactureerd vergrendeld, ongewijzigde status en historie bij conflict, ongeldige invoer en versienummer.
- **Playwright E2E:** `npx playwright test` → **22 passed, 0 failed**. Nieuw is `tests/e2e/conflicten.spec.ts` met de drie scenario's: alleen app gewijzigd (opslaan lukt, versie 2), alleen server gewijzigd (ingediende bon niet overschreven, melding) en allebei gewijzigd (melding, serverstand blijft, niet-opgeslagen invoer apart, geen bewerkvorm tot herladen).
- **Expres rood:** `npx playwright test --config=playwright.negatief.config.ts` → **6 failed**, precies de bedoelde negatieve controles. Nieuw is `tests/negatief/conflict-negatief.spec.ts`: de database weigert een oude app die een ingediende bon probeert te overschrijven met `P0001`/`conflict`; de bon blijft `ingediend` met de oorspronkelijke omschrijving en versie 2. Daarna faalt de test bewust op de verwachting dat de oude tekst toch is opgeslagen.
- **Controle en build:** `npm run check` → 0 fouten, 0 waarschuwingen, 0 hints; `npm run build` → compleet.
- **Devserver en screenshots:** devserver gestart op `http://127.0.0.1:4321`; de conflictpagina's zijn geladen en vastgelegd in [conflict bij ingediende bon](docs/bewijs/29-conflict-ingediend.png) en [conflict bij beide gewijzigd](docs/bewijs/30-conflict-allebei.png).
- **Database terug naar seed:** na de testruns en screenshots is `npx supabase db reset` uitgevoerd; de lokale database staat weer op de schone seed (2 bedrijven, 200 bonnen). De lokale `.env` is gitignored en hoort niet bij de oplevering.

## Terugdraaien

- **Vóór deze stap:** commit `b13a26f1d50ed2379ceb0a062254c0e00a94deac`.
- **Opgeleverd werk:** één nieuwe commit op branch `stap-11-opzetten`, niet naar `main` gepusht. De hash is op te vragen met `git rev-parse HEAD`.
- **Terug naar vóór deze stap:** `git reset --hard b13a26f1d50ed2379ceb0a062254c0e00a94deac`.
- **Terug naar het opgeleverde werk:** `git reset --hard <hash van de oplevercommit>`, op te vragen met `git log -1 --format=%H`.

# Notities — aanval, bewijs en oplevering

Datum: 2026-12-17

## Besluiten

- **Aanvaller:** een tweede agent kreeg alleen de app-URL, de publieke anon-key en het account van monteur B. Geen service-role-key, geen database- of bestandstoegang. Hij deed 16 getelde kernpogingen; het rapport `docs/aanvalsrapport.md` bevat per poging het commando en het antwoord. Ik heb de antwoorden gelezen en de kernpogingen zelf herhaald.
- **Uitkomst:** geen onbevoegde gegevens gelezen of gewijzigd. De enige geslaagde vondst was broncode via `?raw` op de dev-server; productiepreview gaf `303`, dus dev-specifiek en zonder geheimen. Export en Storage waren lokaal niet functioneel testbaar (`503` / geen bucketobjecten) en staan als open controlepunten.
- **Bewijsbranch:** `bewijs/aanvaller-werkt` vanaf `47a8030`, commit `7bacce8`, gepusht en niet gemerged. Eén extra migratie `202612170099_bewijs_open_policy.sql` opent `werkbonnen` voor `authenticated` met `using (true)`. Dezelfde aanvaller kreeg daarna 100 rijen van bedrijf A; na terugschakelen en reset weer 0.
- **Test-first fix:** `tests/e2e/beveiliging-devserver.spec.ts` faalde eerst (`Expected: 404, Received: 200`). Daarna blokkeert de Vite-plugin `blokkeerRuweBron` in `astro.config.mjs` (alleen `apply: 'serve'`) verzoeken met `raw` met een `404`. Bestaande rechten, sleutels, migraties en tests zijn niet gewijzigd.
- **README:** bij de eerste schone test bond `npm run dev` alleen aan `::1`, terwijl de README `127.0.0.1` noemde. De opdracht staat nu op `npm run dev -- --host 127.0.0.1 --port 4321`; testaantallen en de zes negatieve controles zijn bijgewerkt. Tweede schone meting: **43 seconden** tot ingelogde `/bonnen`.
- **Demo:** `docs/demo-10-minuten.md` bevat de tijdlijn en de tabel “wat de begeleider kiest → waar je kijkt”.
- **Geen extra's:** geen refactor, nieuwe feature of extra hardening buiten de bevestigde vondst. De bewijsbranch wordt nooit gemerged.

## Bewijs

- **Aanvalsrapport:** `docs/aanvalsrapport.md`; ruwe bewijzen `docs/bewijs/32-bewijs-aanvaller.txt` en `docs/bewijs/32-devserver-rood-groen.txt`.
- **Onboarding:** `docs/bewijs/33-onboarding.txt` en `docs/bewijs/33-onboarding-ingelogd.png` (43 seconden, vanaf schone clone met Supabase gestopt).
- **Eindcontrole:** `docs/bewijs/34-eindcontrole.txt`: `npm test` groen met pgTAP **415/415**, Playwright **23/23**, export **4 API-tests + 2 UI-tests**; `npm run check` en `npm run build` groen.
- **Expres rood:** `docs/bewijs/34-negatief-expres.txt`: `npm run test:negatief` → **6 failed**, precies de bewuste negatieve controles.
- **Dev-server:** `docs/bewijs/34-devserver.txt`: `GET /login` en ingelogde `GET /bonnen` → `200`; `GET /src/pages/team.astro?raw` → `404`.
- **Database:** na de testruns teruggezet met `npx supabase db reset`; de lokale database staat op de schone seed (2 bedrijven, 200 bonnen).

## Merge request

- **PR #3:** [Aanval, bewijs en dev-serverfix voor Werkbon](https://github.com/Reevan878/Werkbon/pull/3), branch `stap-12-opzetten` → `main`, status **open** en **niet gemerged**.
- De bewijsbranch `bewijs/aanvaller-werkt` staat apart op `origin` en wordt niet in de PR gemerged.

## Terugdraaien

- **Vóór deze stap:** commit `3064d5e` (README en onboardingbewijs).
- **Opgeleverd werk:** commits `195c107` (aanvalsrapport), `b1587f3` (bewijsbranch-bewijs), `fdb8c30` (dev-serverfix), `73ee1b8` en `3064d5e` (README/onboarding), `e35dd52` (demo en eindcontrole), plus de commit met deze notitie. De laatste hash is op te vragen met `git rev-parse HEAD`.
- **Terug naar vóór deze stap:** `git reset --hard 3064d5e`.
- **Terug naar vóór de hele oplevering (stap 12):** `git reset --hard 47a8030`.
- **Terug naar het opgeleverde werk:** `git reset --hard <hash van de oplevercommit>`, op te vragen met `git log -1 --format=%H`.
