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
