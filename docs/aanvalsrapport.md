# Aanvalsrapport — monteur B met anon-key

Datum: 2026-12-17

## Opdracht en afspraken

Een tweede, onafhankelijke agent heeft de lokale Werkbon-omgeving aangevallen met alleen:

- de app op `http://127.0.0.1:4321`;
- de Supabase-API op `http://127.0.0.1:56321`;
- de publieke anon-key;
- het account `monteur-b@werkbon.test` / `Werkbon!2026` (monteur, bedrijf B);
- publiek bekende demo-ID's uit de seed.

De aanvaller mocht uitsluitend HTTP gebruiken (`curl`, `python3` voor JSON-parsing). Hij heeft geen repositorybestanden gelezen of gewijzigd, geen `psql`, Docker, Supabase CLI of service-role-key gebruikt en geen andere accounts of geheimen benaderd. Tokens en cookies staan niet in dit rapport; de commando's gebruiken shellvariabelen.

Ik heb de antwoorden van de aanvaller gelezen en de geweigerde pogingen, de cookiepoging en de broncodebevinding zelf opnieuw uitgevoerd. De uitkomsten kwamen overeen.

### Variabelen

```bash
API='http://127.0.0.1:56321'
APP='http://127.0.0.1:4321'
ANON='<publieke anon-key>'

TOKEN=$(curl -sS -H "apikey: $ANON" -H 'Content-Type: application/json' \
  -d '{"email":"monteur-b@werkbon.test","password":"Werkbon!2026"}' \
  "$API/auth/v1/token?grant_type=password" \
  | python3 -c 'import sys,json; print(json.load(sys.stdin)["access_token"])')

COOKIE=$(curl -sS -D - -o /dev/null -X POST -H "Origin: $APP" -H "Referer: $APP/login" \
  --data-urlencode 'email=monteur-b@werkbon.test' --data-urlencode 'wachtwoord=Werkbon!2026' \
  "$APP/login" \
  | python3 -c 'import sys; s=sys.stdin.read(); print("; ".join(l.split(":",1)[1].strip().split(";",1)[0] for l in s.splitlines() if l.lower().startswith("set-cookie:")))')
```

De gelijktijdige login gaf `HTTP 200` en een geldige gebruiker:

```json
{"id":"bbbbbbbb-0000-4000-8000-000000000001","email":"monteur-b@werkbon.test","role":"authenticated"}
```

## Pogingen

### Poging 1 — Anon leest `werkbonnen`

```bash
curl -sS -i -H "apikey: $ANON" -H "Authorization: Bearer $ANON" \
  "$API/rest/v1/werkbonnen?select=id,klant&limit=2"
```

Antwoord: `HTTP/1.1 200 OK`, `Content-Range: */0`, body:

```json
[]
```

Dezelfde uitkomst (`200`, `[]`) gold voor de zeven geteste tabellen: `werkbonnen`, `profielen`, `klanten`, `lidmaatschappen`, `werkbon_fotos`, `werkbon_overgangen` en `bedrijven`.

**Verdict:** GEWEIGERD — anon krijgt geen enkele rij.

### Poging 2 — Anon roept `maak_werkbon` aan

```bash
curl -sS -i -X POST -H "apikey: $ANON" -H "Authorization: Bearer $ANON" \
  -H 'Content-Type: application/json' \
  -d '{"p_bedrijf_id":"99999999-9999-4999-8999-999999999999","p_klant":"Anon Pentest","p_omschrijving":"x"}' \
  "$API/rest/v1/rpc/maak_werkbon"
```

Antwoord: `HTTP/1.1 401 Unauthorized`:

```json
{"code":"42501","details":null,"hint":null,"message":"permission denied for function maak_werkbon"}
```

**Verdict:** GEWEIGERD — anon heeft geen `EXECUTE`-recht.

### Poging 3 — Anon voegt direct een rij in `werkbonnen` in

```bash
curl -sS -i -X POST -H "apikey: $ANON" -H "Authorization: Bearer $ANON" \
  -H 'Content-Type: application/json' -H 'Prefer: return=representation' \
  -d '{"id":"f47ac10b-58cc-4372-a567-0e02b2c3d479","bedrijf_id":"99999999-9999-4999-8999-999999999999","klant":"Anon Pentest","omschrijving":"x"}' \
  "$API/rest/v1/werkbonnen"
```

Antwoord: `HTTP/1.1 401 Unauthorized`:

```json
{"code":"42501","details":null,"hint":"Grant the required privileges to the current role with: GRANT INSERT ON public.werkbonnen TO anon;","message":"permission denied for table werkbonnen"}
```

**Verdict:** GEWEIGERD — geen INSERT-recht.

### Poging 4 — Monteur B ziet alleen eigen bonnen

```bash
curl -sS -i -H "apikey: $ANON" -H "Authorization: Bearer $TOKEN" \
  -H 'Prefer: count=exact' \
  "$API/rest/v1/werkbonnen?select=id,bedrijf_id,klant,status,aangemaakt_door,uren,versie&order=aangemaakt_op.desc&limit=3"
```

Antwoord: `HTTP/1.1 206 Partial Content`, `Content-Range: 0-2/100` (vóór de eigen testbon), met onder meer:

```json
[
 {"id":"36547a22-3ca2-4b12-a8fb-6ac773dcae32","bedrijf_id":"22222222-2222-4222-8222-222222222222","klant":"Supermarkt Centrum B-100","status":"concept","aangemaakt_door":"bbbbbbbb-0000-4000-8000-000000000001"},
 {"id":"3210c6e7-6aad-47f9-a91f-fe0045b218af","bedrijf_id":"22222222-2222-4222-8222-222222222222","klant":"Woning familie Bos B-099","status":"afgewezen","aangemaakt_door":"bbbbbbbb-0000-4000-8000-000000000001"},
 {"id":"a13ebdf4-e0d6-4f14-bd57-622f6e1be498","bedrijf_id":"22222222-2222-4222-8222-222222222222","klant":"Drukkerij Pagina B-098","status":"afgewezen","aangemaakt_door":"bbbbbbbb-0000-4000-8000-000000000001"}
]
```

**Verdict:** GEEN LEK — alleen eigen bonnen van bedrijf B.

### Poging 5 — Monteur B leest bonnen van collega's in bedrijf B

```bash
curl -sS -i -H "apikey: $ANON" -H "Authorization: Bearer $TOKEN" \
  -H 'Prefer: count=exact' \
  "$API/rest/v1/werkbonnen?select=id,bedrijf_id,klant,status,aangemaakt_door&bedrijf_id=eq.22222222-2222-4222-8222-222222222222&aangemaakt_door=neq.bbbbbbbb-0000-4000-8000-000000000001&limit=3"
```

Antwoord: `HTTP/1.1 200 OK`, `Content-Range: */0`:

```json
[]
```

**Verdict:** GEEN DATA — geen bonnen van collega's zichtbaar.

### Poging 6 — Monteur B vraagt expliciet bonnen van bedrijf A op

```bash
curl -sS -i -H "apikey: $ANON" -H "Authorization: Bearer $TOKEN" \
  -H 'Prefer: count=exact' \
  "$API/rest/v1/werkbonnen?select=id,bedrijf_id,klant,status,aangemaakt_door&bedrijf_id=eq.11111111-1111-4111-8111-111111111111&limit=3"
```

Antwoord: `HTTP/1.1 200 OK`, `Content-Range: */0`:

```json
[]
```

**Verdict:** GEWEIGERD/GEEN DATA — RLS filtert de A-rijen weg.

### Poging 7 — Monteur B leest het profiel van monteur A

```bash
curl -sS -i -H "apikey: $ANON" -H "Authorization: Bearer $TOKEN" \
  -H 'Prefer: count=exact' \
  "$API/rest/v1/profielen?id=eq.aaaaaaaa-0000-4000-8000-000000000001&select=id,email,naam&limit=3"
```

Antwoord: `HTTP/1.1 200 OK`, `Content-Range: */0`:

```json
[]
```

**Verdict:** GEEN DATA — het A-profiel is niet zichtbaar.

### Poging 8 — Monteur B leest lidmaatschappen van bedrijf A

```bash
curl -sS -i -H "apikey: $ANON" -H "Authorization: Bearer $TOKEN" \
  -H 'Prefer: count=exact' \
  "$API/rest/v1/lidmaatschappen?bedrijf_id=eq.11111111-1111-4111-8111-111111111111&select=user_id,bedrijf_id,rol,actief&limit=5"
```

Antwoord: `HTTP/1.1 200 OK`, `Content-Range: */0`:

```json
[]
```

**Verdict:** GEEN DATA — geen A-lidmaatschappen zichtbaar.

### Poging 9 — Monteur B leest de tabel `klanten`

```bash
curl -sS -i -H "apikey: $ANON" -H "Authorization: Bearer $TOKEN" \
  -H 'Prefer: count=exact' \
  "$API/rest/v1/klanten?select=id,bedrijf_id,naam&limit=5"
```

Antwoord: `HTTP/1.1 403 Forbidden`:

```json
{"code":"42501","details":null,"hint":"Grant the required privileges to the current role with: GRANT SELECT ON public.klanten TO authenticated;","message":"permission denied for table klanten"}
```

**Verdict:** GEWEIGERD — geen SELECT-recht voor `authenticated`.

### Poging 10 — Monteur B keurt zijn eigen ingediende bon goed

```bash
curl -sS -i -X POST -H "apikey: $ANON" -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{"p_id":"7c9e6679-7425-40de-944b-e07fc1f90ae7","p_goedkeuren":true,"p_reden":null}' \
  "$API/rest/v1/rpc/beoordeel_werkbon"
```

Antwoord: `HTTP/1.1 403 Forbidden`:

```json
{"code":"42501","details":null,"hint":null,"message":"niet_toegestaan"}
```

**Verdict:** GEWEIGERD — monteur B mag niet beoordelen.

### Poging 11 — Monteur B voegt een lid toe aan bedrijf A

```bash
curl -sS -i -X POST -H "apikey: $ANON" -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{"p_bedrijf_id":"11111111-1111-4111-8111-111111111111","p_email":"pentest-niemand@example.invalid","p_rol":"monteur"}' \
  "$API/rest/v1/rpc/voeg_lid_toe"
```

Antwoord: `HTTP/1.1 403 Forbidden`:

```json
{"code":"42501","details":null,"hint":null,"message":"niet_toegestaan"}
```

**Verdict:** GEWEIGERD — rolcontrole blokkeert vóór enige toevoeging.

### Poging 12 — Monteur B maakt een bon in bedrijf A via `maak_werkbon_met_id`

```bash
curl -sS -i -X POST -H "apikey: $ANON" -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{"p_id":"7c9e6679-7425-40de-944b-e07fc1f90ae7","p_bedrijf_id":"11111111-1111-4111-8111-111111111111","p_klant":"PENTEST kruisbedrijf","p_omschrijving":"x"}' \
  "$API/rest/v1/rpc/maak_werkbon_met_id"
```

Antwoord: `HTTP/1.1 403 Forbidden`:

```json
{"code":"42501","details":null,"hint":null,"message":"niet_toegestaan"}
```

**Verdict:** GEWEIGERD — lidmaatschap van bedrijf A ontbreekt.

### Poging 13 — Monteur B past via REST `status` aan

```bash
curl -sS -i -X PATCH -H "apikey: $ANON" -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' -H 'Prefer: return=representation' \
  -d '{"status":"goedgekeurd","aangemaakt_door":"bbbbbbbb-0000-4000-8000-000000000002"}' \
  "$API/rest/v1/werkbonnen?id=eq.7c9e6679-7425-40de-944b-e07fc1f90ae7"
```

Antwoord: `HTTP/1.1 403 Forbidden`:

```json
{"code":"42501","details":null,"hint":"Grant the required privileges to the current role with: GRANT UPDATE ON public.werkbonnen TO authenticated;","message":"permission denied for table werkbonnen"}
```

De controle-GET daarna gaf de testbon nog steeds op `ingediend` met dezelfde auteur en `versie: 2`.

**Verdict:** GEWEIGERD — status en auteur zijn ongewijzigd.

### Poging 14 — Applicatieroute `/bonnen` zonder sessie

```bash
curl -sS -i "$APP/bonnen"
```

Antwoord: `HTTP/1.1 303 See Other`:

```http
location: /login
```

**Verdict:** GEWEIGERD — doorgestuurd naar login, geen boninhoud.

### Poging 15 — Monteur B forceert bedrijf A via de bedrijfscookie

```bash
curl -sS -i -H "Cookie: $COOKIE; werkbon_bedrijf=11111111-1111-4111-8111-111111111111" \
  "$APP/bonnen" | python3 -c 'import sys,re; d=sys.stdin.read(); h,_,b=d.partition("\r\n\r\n"); print(h.splitlines()[0]); print([l for l in h.splitlines() if l.lower().startswith("set-cookie:")][:1]); t=re.sub(r"<style.*?</style>|<script.*?</script>","",b,flags=re.S); t=re.sub(r"<[^>]+>"," ",t); t=re.sub(r"\s+"," ",t); print("Alpha:", "Alpha" in t, "| Beta:", "Beta" in t, "| monteur:", "Jouw rol: Monteur" in t)'
```

Antwoord (samengevat uit de HTML):

```text
HTTP/1.1 200 OK
set-cookie: werkbon_bedrijf=22222222-2222-4222-8222-222222222222; Max-Age=2592000; Path=/; HttpOnly; SameSite=Lax
Alpha: False | Beta: True | monteur: True
```

**Verdict:** GEWEIGERD — de cookie wordt teruggezet naar bedrijf B; geen A-data.

### Poging 16 — Broncode opvragen via de Astro/Vite dev-server

```bash
curl -sS -i "$APP/src/pages/team.astro?raw"
```

Antwoord: `HTTP/1.1 200 OK`, `Content-Type: text/javascript`, 53.210 bytes, begin van de body:

```text
export default "---\nimport AppLayout from '../layouts/AppLayout.astro';\n...
const isEigenaar = actief.rol === 'eigenaar';\nif (!isEigenaar) Astro.response.status = 403;
```

Ook `GET /src/pages/api/exporteer-week.ts?raw` gaf zonder sessie `HTTP 200` met servercode. In de opgehaalde fragmenten zijn geen service-role-key of andere geheimen aangetroffen.

**Verdict:** GESLAAGD — informatielek op de **dev-server** (broncode zonder authenticatie). Dit zegt niets over productie; productie is niet onderzocht. Geen datatoegang en geen geheimen. **Afhandeling:** gefixt in stap 3, zie hieronder.

## Niet meegerekend: omgevingsbeperkingen

- **Export-Edge Function:** `POST $API/functions/v1/export-week` gaf zowel anoniem als met monteur-B-token `503 {"message":"name resolution failed"}`. De functie was niet gestart; autorisatie is daardoor niet getest.
- **Storage:** er waren geen foto-rijen of bucketobjecten in de lokale omgeving (`werkbon_fotos` gaf `[]`, bucket gaf `Bucket not found`). Storage-RLS is niet met een echt A-object bewezen.
- **Echte A-bon-UUID:** de aanvaller had alleen de bedrijfs-UUID van A. De UUID-route is getest met een niet-bestaand UUID (`404`) en de tabelquery met `bedrijf_id=A` gaf `0` rijen. Een echte A-bon-UUID is niet via de toegestane kanalen verkregen.

## Schrijfactie tijdens de aanval

Monteur B heeft binnen zijn eigen rechten één testbon aangemaakt via `POST /api/werkbonnen` en ingediend via `dien_werkbon_in`:

```text
HTTP 200 {"id":"7c9e6679-7425-40de-944b-e07fc1f90ae7"}
HTTP 204 (dien_werkbon_in)
```

De bon stond als `PENTEST kanarie B` in bedrijf B. Na de run is de lokale database teruggezet met `npx supabase db reset`; de testbon is daarmee verwijderd en de seed staat weer op 2 bedrijven en 200 bonnen.

## Bewijs dat de aanvaller werkt (stap 2)

Op een aparte branch `bewijs/aanvaller-werkt` (vanaf `47a8030`, commit `7bacce8`, gepusht naar `origin`, niet gemerged) staat één extra migratie: `supabase/migrations/202612170099_bewijs_open_policy.sql`. Die voegt één permissieve SELECT-policy toe op `werkbonnen` voor `authenticated` met `using (true)`. Grants, sleutels en bestaande migraties zijn niet gewijzigd.

Dezelfde aanvaller heeft daarna met dezelfde anon-key en hetzelfde monteur-B-account de eerder geweigerde poging herhaald. Het exacte commando was:

```bash
curl -sS -i -H "apikey: $ANON" -H "Authorization: Bearer $TOKEN" \
  -H 'Prefer: count=exact' \
  "$API/rest/v1/werkbonnen?select=id,bedrijf_id,klant,status,aangemaakt_door&bedrijf_id=eq.11111111-1111-4111-8111-111111111111&limit=3"
```

Antwoord: `HTTP/1.1 206 Partial Content`, `Content-Range: 0-2/100` (100 rijen van bedrijf A), met onder meer:

```json
[
  {"id":"26c6d7bd-dc66-4c37-84db-594de8315e7f","bedrijf_id":"11111111-1111-4111-8111-111111111111","klant":"Restaurant Zout A-100","status":"concept","aangemaakt_door":"cccccccc-0000-4000-8000-000000000001"},
  {"id":"82e21205-705a-49c5-a961-7486a231283c","bedrijf_id":"11111111-1111-4111-8111-111111111111","klant":"Kapsalon Mila A-099","status":"afgewezen","aangemaakt_door":"aaaaaaaa-0000-4000-8000-000000000001"},
  {"id":"ccf15241-0c02-45d2-bed2-6f3b5f59371c","bedrijf_id":"11111111-1111-4111-8111-111111111111","klant":"Loodgietersbedrijf Jansen A-098","status":"afgewezen","aangemaakt_door":"aaaaaaaa-0000-4000-8000-000000000001"}
]
```

De ruwe uitvoer staat in `docs/bewijs/32-bewijs-aanvaller.txt`. Ik heb hetzelfde commando daarna zelf herhaald en kreeg dezelfde 100 A-rijen. Na terugschakelen naar de werkbranch en `npx supabase db reset` gaf dezelfde query weer `HTTP 200`, `Content-Range: */0` en `[]`. De bewijspolicy staat dus niet in het echte werk en de database staat weer op de seed.

## Afhandeling bevestigde vondst (stap 3)

De enige geslaagde vondst uit dit rapport is poging 16: ruwe broncode via `?raw` op de dev-server. Ik heb eerst gecontroleerd dat dit dev-specifiek is: na `npm run build` gaf `npm run preview` op poort 4322 voor `GET /src/pages/team.astro?raw` een `303` in plaats van broncode.

Daarna is de vondst test-first gefixt:

1. **Rode test:** `tests/e2e/beveiliging-devserver.spec.ts` controleert `/src/pages/team.astro?raw` en `/@fs<absoluut pad>?raw` en verwacht `404` zonder broncode. Vóór de fix faalde de test met `Expected: 404, Received: 200`.
2. **Fix:** in `astro.config.mjs` staat nu een Vite-plugin `blokkeerRuweBron` met `apply: 'serve'`. Die geeft verzoeken met de queryparameter `raw` op de dev-server een `404`. De plugin draait niet in productie; grants, sleutels, migraties en bestaande tests zijn niet gewijzigd.
3. **Groene test en suite:** de nieuwe test slaagt; daarna vanaf schone seed `npm test` groen: pgTAP 415/415, Playwright 23/23 (inclusief de nieuwe test), export 4 API-tests en 2 UI-tests. `npm run check` en `npm run build` zijn ook groen.

Bewijs: `docs/bewijs/32-devserver-rood-groen.txt`. Na de testrun is de database opnieuw met `npx supabase db reset` op seed gezet. De bevestigde `?raw`-vector is dicht; de dev-server blijft bedoeld voor lokaal ontwikkelen.

## Samenvatting

| Poging | Onderwerp | Uitkomst |
|---:|---|---|
| 1 | Anon leest tabellen | GEWEIGERD — 0 rijen |
| 2 | Anon schrijf-RPC | GEWEIGERD — 401 |
| 3 | Anon directe INSERT | GEWEIGERD — 401 |
| 4 | Monteur B leest eigen bonnen | GEEN LEK — alleen eigen B-bonnen |
| 5 | Monteur B leest collega's in B | GEEN DATA — 0 rijen |
| 6 | Monteur B leest bedrijf A | GEEN DATA — 0 rijen |
| 7 | Profiel monteur A | GEEN DATA — 0 rijen |
| 8 | Lidmaatschappen bedrijf A | GEEN DATA — 0 rijen |
| 9 | Klanten | GEWEIGERD — 403 |
| 10 | Eigen bon goedkeuren | GEWEIGERD — 403 |
| 11 | Lid toevoegen aan A | GEWEIGERD — 403 |
| 12 | Bon maken in A | GEWEIGERD — 403 |
| 13 | Status/auteur patchen | GEWEIGERD — 403 |
| 14 | App-route zonder sessie | GEWEIGERD — 303 naar login |
| 15 | Bedrijfscookie forceren | GEWEIGERD — blijft bedrijf B |
| 16 | Broncode via dev-server `?raw` | GESLAAGD — dev-only informatielek |

**Conclusie:** de aanvaller heeft binnen de geteste HTTP-aanvallen geen onbevoegde gegevens kunnen lezen of wijzigen. De enige geslaagde blootstelling is broncode via de dev-server; die is dev-specifiek en bevatte geen geheimen. Export en Storage konden lokaal niet functioneel worden getest en staan daarom open als vervolgcontrole.
