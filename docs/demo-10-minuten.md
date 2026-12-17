# Demo — 10 minuten

Datum: 2026-12-17

## Vooraf

- Gebruik de lokale omgeving: Supabase lokaal en de app op `http://127.0.0.1:4321`.
- Zet eerst de database op de schone seed: `npx supabase db reset`.
- Start de dev-server: `npm run dev -- --host 127.0.0.1 --port 4321`.
- Houd deze bestanden bij de hand:
  - `docs/aanvalsrapport.md`
  - `docs/bewijs/32-bewijs-aanvaller.txt`
  - `docs/bewijs/32-devserver-rood-groen.txt`
  - `docs/bewijs/33-onboarding.txt`
  - `docs/bewijs/34-negatief-expres.txt`
  - `docs/bewijs/34-eindcontrole.txt`
  - `docs/bewijs/34-devserver.txt`

## Tijdlijn

### 0:00–1:00 — Doel en grens

Vertel: een tweede agent kreeg alleen de app-URL, de publieke anon-key en het account van monteur B (`monteur-b@werkbon.test`). Geen service-role-key, geen database-toegang, geen andere accounts. De database met RLS is de grens; de UI is dat niet.

### 1:00–3:00 — Het aanvalsrapport

Open `docs/aanvalsrapport.md`.

- Laat **poging 6** zien: monteur B vraagt bonnen van bedrijf A op en krijgt `Content-Range: */0` en `[]`.
- Laat **poging 10** of **11** zien: `403 niet_toegestaan`.
- Laat **poging 16** zien: de dev-server gaf met `?raw` ruwe broncode. Benoem direct de nuance: dev-only, geen geheimen, productiepreview gaf `303`.
- Noem de beperkingen: de export-Edge-Function was niet gestart (`503`) en er waren geen Storage-objecten, dus die twee zijn niet functioneel getest.

### 3:00–5:00 — Bewijs dat de aanvaller werkt

Op de aparte branch `bewijs/aanvaller-werkt` (vanaf `47a8030`, commit `7bacce8`, gepusht, niet gemerged) staat één extra policy:

```bash
git show bewijs/aanvaller-werkt:supabase/migrations/202612170099_bewijs_open_policy.sql
```

Die opent `werkbonnen` voor `authenticated` met `using (true)`. Dezelfde aanvaller herhaalde zijn cross-bedrijf-poging en kreeg `HTTP 206`, `Content-Range: 0-2/100`, met rijen als `Restaurant Zout A-100`. De ruwe uitvoer staat in `docs/bewijs/32-bewijs-aanvaller.txt`.

Sluit af met: na terugschakelen naar de werkbranch en `npx supabase db reset` gaf dezelfde query weer `[]`. De bewijspolicy staat niet in het echte werk.

### 5:00–7:00 — Test-first fix

Open `tests/e2e/beveiliging-devserver.spec.ts`, `astro.config.mjs` en `docs/bewijs/32-devserver-rood-groen.txt`.

- **Rood:** de nieuwe test verwacht `404` op `/src/pages/team.astro?raw`, maar kreeg `200` (broncode zichtbaar).
- **Fix:** de Vite-plugin `blokkeerRuweBron` in `astro.config.mjs` draait alleen met `apply: 'serve'` en geeft verzoeken met `raw` een `404`.
- **Groen:** de nieuwe test slaagt; `npm test` geeft pgTAP 415/415, Playwright 23/23, export 4 API- en 2 UI-tests. `npm run check` en `npm run build` zijn groen.

### 7:00–8:00 — Live app en onboarding

- Laat `/login` zien en log in als monteur B; open `/bonnen` (bedrijf Beta, rol Monteur).
- Toon in de dev-tools of via `curl` dat `/src/pages/team.astro?raw` nu `404` geeft.
- Open `README.md` en `docs/bewijs/33-onboarding.txt`: vanaf een schone clone met Supabase gestopt was de app in **43 seconden** ingelogd te openen. De eerste README-test vond één fout (`npm run dev` luisterde alleen op `::1`); de README gebruikt nu `npm run dev -- --host 127.0.0.1 --port 4321`.

### 8:00–10:00 — Begeleider kiest een fout

De begeleider wijst zelf een fout of vraag aan. Zoek die niet op in de app maar in het spoor hieronder; laat het bijbehorende bestand en commando zien.

| Wat de begeleider kiest | Waar je kijkt |
|---|---|
| Een poging uit het aanvalsrapport, bijvoorbeeld “laat poging 5 zien” | `docs/aanvalsrapport.md` → kop `Poging 5` → commando, antwoord en verdict. |
| “Bewijs dat de aanvaller echt werkt” | Branch `bewijs/aanvaller-werkt`, commit `7bacce8`, migratie `202612170099_bewijs_open_policy.sql`; uitvoer in `docs/bewijs/32-bewijs-aanvaller.txt`. |
| “Laat de dev-serverfout zien” | Test `tests/e2e/beveiliging-devserver.spec.ts` (rood: `Expected 404, Received 200`), fix in `astro.config.mjs` (`blokkeerRuweBron`), bewijs in `docs/bewijs/32-devserver-rood-groen.txt`. |
| “Waarom faalt die negatieve test?” | `tests/negatief/` en `playwright.negatief.config.ts`; de test faalt expres omdat de database/Storage de actie weigert. Bewijs: `docs/bewijs/34-negatief-expres.txt`. |
| “Waarom duurde onboarding langer dan verwacht?” | `README.md` → Snel starten; eerste meting en README-fix staan in `docs/bewijs/33-onboarding.txt`. |
| “Waar zit de RLS voor monteur B?” | `supabase/migrations/202612160003_rls.sql` (policy `werkbonnen_select`) en de bijbehorende pgTAP-tests in `supabase/tests/001_toegangsmatrix.test.sql` en `003_tenantisolatie.test.sql`. |
| “Controleer de hele suite nog eens” | `npx supabase db reset && npm test`; verwachte samenvatting staat in `docs/bewijs/34-eindcontrole.txt`. |
| “Is de fix echt actief?” | `curl -i http://127.0.0.1:4321/src/pages/team.astro?raw` → `404`; dev-serverbewijs in `docs/bewijs/34-devserver.txt`. |
| “Wat is er niet getest?” | `docs/aanvalsrapport.md` → `Niet meegerekend: omgevingsbeperkingen` (export en Storage). |

## Afronding

- De pull request naar `main` staat open en is **niet gemerged**.
- De bewijsbranch `bewijs/aanvaller-werkt` is gepusht en wordt **niet gemerged**.
- De lokale database staat na de demo weer op seed met `npx supabase db reset`.
- Terugdraaien van de hele oplevering: zie `NOTES.md` (terug naar `47a8030`).
