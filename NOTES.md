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
