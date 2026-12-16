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
