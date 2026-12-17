# Klanten: besluiten en terugdraaien

## Scope

Deze stap raakt alleen de database:

- drie losse migraties: toevoegen, vullen, verplicht maken;
- de oude kolom `werkbonnen.klant` blijft bestaan en blijft de tekst die de huidige UI en RPC's gebruiken;
- de UI en de RPC-handtekeningen worden in deze stap niet omgezet naar `klant_id`;
- de seed blijft ongewijzigd.

## Besluiten over klantnamen

### Normaliseren en samenvoegen

Een klantnaam wordt als volgt genormaliseerd:

1. trimmen;
2. omzetten naar kleine letters;
3. reeksen spaties samenvoegen tot één spatie;
4. punten verwijderen;
5. nogmaals trimmen.

Daarna geldt: binnen één bedrijf is elke unieke genormaliseerde naam één klant.

- `Jansen BV` en `jansen b.v.` worden allebei `jansen bv` en zijn dus **dezelfde klant binnen hetzelfde bedrijf**.
- `Jansen` blijft een aparte klant. Er worden geen rechtsvormen (BV, NV, VOF) gestript.
- Er is geen fuzzy matching, geen spellingscorrectie en geen samenvoegen op gedeelde woorden.
- Dezelfde naam bij bedrijf A en bedrijf B blijft altijd twee aparte klanten. Uniekheid en opzoeking gaan altijd via `(bedrijf_id, genormaliseerde_naam)`.

### Weergavenaam

Als meerdere schrijfwijzen naar dezelfde genormaliseerde naam gaan, wordt de **meest voorkomende schrijfwijze** bewaard. Bij een gelijke frequentie wint de alfabetisch eerste schrijfwijze. De gekozen schrijfwijze is deterministisch en hangt niet af van de volgorde van rijen.

### Lege namen

- Een lege naam, alleen spaties, of een naam die na normaliseren leeg is (bijvoorbeeld `...`) is ongeldig.
- Er wordt geen klant `Onbekend` aangemaakt en er wordt niets stil overgeslagen.
- De vulmigratie controleert vooraf of zulke bonnen bestaan en stopt met een fout als dat zo is. De bestaande check op `werkbonnen.klant` maakt dat in de seed onmogelijk; verwacht aantal is 0.

### Bestaande schrijfwijze blijft werken

De huidige app en de bestaande tests schrijven alleen `werkbonnen.klant`. Daarom vult een trigger bij insert en bij wijziging van `klant` of `bedrijf_id` automatisch `klant_id`:

- de trigger normaliseert de tekst;
- maakt de klant aan binnen hetzelfde bedrijf als die nog niet bestaat, of kiest de bestaande klant;
- zet `klant_id` op de bon.

Gevolg: wie via de oude tekstkolom een nieuwe naam typt, krijgt automatisch een nieuwe klant. Een bestaande klantnaam wijzigen via de oude tekstkolom maakt een nieuwe klant en laat de oude klant staan; het is geen hernoemactie. Dat is bewust tijdelijk zolang de UI nog tekst schrijft.

## Toegang

- RLS staat aan op `public.klanten`.
- `anon` krijgt, net als bij de bestaande tabellen, `select` zonder policy: altijd 0 rijen.
- In deze stap krijgt `authenticated` geen leesrecht op `klanten`; de klantenlijst in de UI volgt later.
- Schrijven gebeurt alleen via de `security definer`-triggerfunctie. De app krijgt geen insert-, update- of delete-recht op `klanten`.

## Terugdraaien

Draai altijd terug in omgekeerde volgorde: eerst 010, dan 009, dan 008. Geen van de drie raakt de oude kolom `werkbonnen.klant` aan.

### 010 — verplicht maken terugdraaien

```sql
alter table public.werkbonnen
  alter column klant_id drop not null;
```

Effect: `klant_id` mag weer leeg zijn. Bonnen, klanten en koppelingen blijven staan.

### 009 — vullen terugdraaien

Alleen uitvoeren nadat 010 is teruggedraaid, zodat `klant_id` weer leeg mag zijn.

```sql
-- Voorkom dat de bestaande trigger bijgewerkt_op aanpast; de bonnen zelf blijven ongewijzigd.
alter table public.werkbonnen disable trigger werkbon_bijgewerkt_op;

update public.werkbonnen
set klant_id = null
where klant_id is not null;

alter table public.werkbonnen enable trigger werkbon_bijgewerkt_op;

delete from public.klanten;
```

Effect: alle klantrijen en alle `klant_id`-koppelingen zijn weg; de 200 bonnen en de oude kolom `klant` blijven ongewijzigd. Let op: dit wist ook koppelingen van bonnen die na de migratie zijn toegevoegd. De oude tekstkolom blijft de bron om opnieuw te vullen.

### 008 — toevoegen terugdraaien

Alleen uitvoeren nadat 010 en 009 zijn teruggedraaid.

```sql
drop trigger if exists werkbon_klant_koppelen on public.werkbonnen;
drop function if exists public.koppel_klant_aan_werkbon();

alter table public.werkbonnen
  drop constraint if exists werkbon_klant_binnen_bedrijf;

alter table public.werkbonnen
  drop column if exists klant_id;

drop table if exists public.klanten;
drop function if exists public.normaliseer_klantnaam(text);
```

Effect: de tabel `klanten`, de kolom `klant_id`, de samengestelde FK, de trigger, de normaliseerfunctie en de RLS-instellingen van `klanten` zijn weg. De oude kolom `werkbonnen.klant` en alle bonnen blijven bestaan.

### Uitgevoerde controle

De drie stappen hierboven zijn één keer na elkaar uitgevoerd op de lokale database, in de volgorde 010 → 009 → 008, met `ON_ERROR_STOP=1`. Daarna is de database met `npx supabase db reset` teruggezet naar de eindstand met alle drie de migraties.

- Vooraf: 200 bonnen, 200 klanten, md5 van alle `(id, klant)`-paren `775260c28602d34fe0e421954dc0a76d`.
- Na 010: `klant_id` is nullable; 200 bonnen en 200 klanten staan er nog.
- Na 009: 0 klanten, 200 bonnen met `klant_id = null`, oude klanttekst en md5 ongewijzigd.
- Na 008: `klanten`, `klant_id`, de FK, trigger en beide functies bestaan niet meer; 200 bonnen, oude klanttekst en md5 ongewijzigd.

### Hele stap terugdraaien in Git

De beginsituatie vóór deze stap is commit `7d7d91f1e5833fa7a6f2f5a334e3b7f0667fabaa`. Al het werk staat in één commit op de branch `stap-05-opzetten` en is niet naar `main` gepusht. Terug naar de situatie vóór deze stap:

```bash
git reset --hard 7d7d91f1e5833fa7a6f2f5a334e3b7f0667fabaa
```

De oplevercommit is op te vragen met `git rev-parse HEAD`.
