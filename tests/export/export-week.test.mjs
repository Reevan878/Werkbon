import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs';
import { join } from 'node:path';
import test, { before } from 'node:test';

const API_URL = process.env.PUBLIC_SUPABASE_URL;
const ANON_KEY = process.env.PUBLIC_SUPABASE_ANON_KEY;
if (!API_URL || !ANON_KEY) {
  throw new Error('PUBLIC_SUPABASE_URL en PUBLIC_SUPABASE_ANON_KEY zijn verplicht.');
}

const FUNCTION_URL = `${API_URL}/functions/v1/export-week`;
const WACHTWOORD = 'Werkbon!2026';
const BEDRIJF_A = '11111111-1111-4111-8111-111111111111';
const BEDRIJF_B = '22222222-2222-4222-8222-222222222222';

let accounts;

async function login(email) {
  const response = await fetch(`${API_URL}/auth/v1/token?grant_type=password`, {
    method: 'POST',
    headers: { apikey: ANON_KEY, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email, password: WACHTWOORD }),
  });
  assert.equal(response.status, 200, `login voor ${email} moet lukken`);
  const data = await response.json();
  return data.access_token;
}

async function rest(token, pad, { method = 'GET', body, prefer } = {}) {
  const response = await fetch(`${API_URL}/rest/v1/${pad}`, {
    method,
    headers: {
      apikey: ANON_KEY,
      Authorization: `Bearer ${token}`,
      'Content-Type': 'application/json',
      ...(prefer ? { Prefer: prefer } : {}),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const tekst = await response.text();
  let data = null;
  if (tekst) {
    try {
      data = JSON.parse(tekst);
    } catch {
      data = tekst;
    }
  }
  return { status: response.status, data, tekst };
}

async function rpc(token, naam, args) {
  const resultaat = await rest(token, `rpc/${naam}`, { method: 'POST', body: args });
  assert.ok(resultaat.status >= 200 && resultaat.status < 300, `rpc ${naam} faalde: ${resultaat.status} ${resultaat.tekst}`);
  return resultaat.data;
}

async function maakGoedgekeurdeBon(monteurToken, plannerToken, bedrijfId, klant) {
  const id = await rpc(monteurToken, 'maak_werkbon', {
    p_bedrijf_id: bedrijfId,
    p_klant: klant,
    p_omschrijving: 'HTTP-test voor weekexport.',
  });
  await rpc(monteurToken, 'dien_werkbon_in', { p_id: id });
  await rpc(plannerToken, 'beoordeel_werkbon', { p_id: id, p_goedkeuren: true, p_reden: null });
  return id;
}

async function exportWeek(token, bedrijfId) {
  const response = await fetch(FUNCTION_URL, {
    method: 'POST',
    headers: {
      apikey: ANON_KEY,
      'Content-Type': 'application/json',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    body: JSON.stringify({ bedrijf_id: bedrijfId }),
  });
  return {
    status: response.status,
    tekst: await response.text(),
    contentType: response.headers.get('content-type') ?? '',
    contentDisposition: response.headers.get('content-disposition') ?? '',
  };
}

function csvIds(tekst) {
  return tekst
    .split('\r\n')
    .slice(1)
    .filter(Boolean)
    .map((regel) => regel.split(';')[0]);
}

function amsterdamOffsetMinuten(datum) {
  const delen = new Intl.DateTimeFormat('en-US', {
    timeZone: 'Europe/Amsterdam',
    timeZoneName: 'longOffset',
  }).formatToParts(datum);
  const naam = delen.find((deel) => deel.type === 'timeZoneName')?.value ?? 'GMT+00:00';
  const match = /GMT([+-])(\d{2}):(\d{2})/.exec(naam);
  if (!match) return 0;
  const teken = match[1] === '-' ? -1 : 1;
  return teken * (Number(match[2]) * 60 + Number(match[3]));
}

function weekStartAmsterdam() {
  const nu = new Date();
  const delen = Object.fromEntries(
    new Intl.DateTimeFormat('en-CA', {
      timeZone: 'Europe/Amsterdam',
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
    })
      .formatToParts(nu)
      .filter((deel) => deel.type !== 'literal')
      .map((deel) => [deel.type, Number(deel.value)]),
  );
  const lokaleDag = new Date(Date.UTC(delen.year, delen.month - 1, delen.day));
  const sindsMaandag = (lokaleDag.getUTCDay() + 6) % 7;
  const maandagMiddernachtLokaal = Date.UTC(delen.year, delen.month - 1, delen.day - sindsMaandag);
  const offset = amsterdamOffsetMinuten(new Date(maandagMiddernachtLokaal + 12 * 60 * 60 * 1000));
  return new Date(maandagMiddernachtLokaal - offset * 60 * 1000).toISOString();
}

function scanBestanden(map, patronen = []) {
  const uitkomst = [];
  for (const naam of readdirSync(map)) {
    const pad = join(map, naam);
    if (statSync(pad).isDirectory()) uitkomst.push(...scanBestanden(pad, patronen));
    else if (patronen.some((patroon) => pad.endsWith(patroon))) uitkomst.push(pad);
  }
  return uitkomst;
}

before(async () => {
  accounts = {
    monteurA: await login('monteur-a@werkbon.test'),
    plannerA: await login('planner-a@werkbon.test'),
    eigenaarA: await login('eigenaar-a@werkbon.test'),
    monteurB: await login('monteur-b@werkbon.test'),
    plannerB: await login('planner-b@werkbon.test'),
    eigenaarB: await login('eigenaar-b@werkbon.test'),
  };
});

test('zonder geldig token weigert de functie de export', async () => {
  const zonderToken = await exportWeek(null, BEDRIJF_A);
  assert.equal(zonderToken.status, 401);

  const valsToken = await exportWeek('geen.geldig.token', BEDRIJF_A);
  assert.equal(valsToken.status, 401);
});

test('monteur, planner en eigenaar B krijgen 403 en eigenaar B exporteert nooit bonnen van A', async () => {
  const uniek = `${Date.now()}-${Math.random().toString(16).slice(2)}`;
  const bonA = await maakGoedgekeurdeBon(
    accounts.monteurA,
    accounts.plannerA,
    BEDRIJF_A,
    `Export A ${uniek}`,
  );
  const bonB = await maakGoedgekeurdeBon(
    accounts.monteurB,
    accounts.plannerB,
    BEDRIJF_B,
    `Export B ${uniek}`,
  );

  for (const [naam, token] of [
    ['monteur A', accounts.monteurA],
    ['planner A', accounts.plannerA],
    ['eigenaar B op bedrijf A', accounts.eigenaarB],
  ]) {
    const poging = await exportWeek(token, BEDRIJF_A);
    assert.equal(poging.status, 403, `${naam} moet 403 krijgen`);
  }

  const naWeigering = await rest(
    accounts.eigenaarA,
    `werkbonnen?select=id,status&id=eq.${bonA}`,
  );
  assert.equal(naWeigering.data[0].status, 'goedgekeurd', 'een geweigerde export mag niets factureren');

  const exportB = await exportWeek(accounts.eigenaarB, BEDRIJF_B);
  assert.equal(exportB.status, 200, 'eigenaar B moet zijn eigen bedrijf kunnen exporteren');
  assert.match(exportB.contentType, /^text\/csv/);
  assert.match(exportB.contentDisposition, /^attachment; filename="werkbonnen-week-/);
  const idsB = csvIds(exportB.tekst);
  assert.ok(idsB.includes(bonB), 'de bon van B staat in het bestand van B');
  assert.ok(!idsB.includes(bonA), 'de bon van A staat nooit in het bestand van B');

  const naExportB = await rest(
    accounts.eigenaarA,
    `werkbonnen?select=id,status&id=eq.${bonA}`,
  );
  assert.equal(naExportB.data[0].status, 'goedgekeurd', 'export van B laat bon van A ongemoeid');
});

test('twee gelijktijdige aanvragen geven één export en geen dubbele regels', async () => {
  const uniek = `${Date.now()}-${Math.random().toString(16).slice(2)}`;
  const nieuw = [];
  for (let i = 0; i < 2; i++) {
    nieuw.push(
      await maakGoedgekeurdeBon(
        accounts.monteurA,
        accounts.plannerA,
        BEDRIJF_A,
        `Export gelijktijdig ${uniek}-${i}`,
      ),
    );
  }

  const voor = await rest(
    accounts.eigenaarA,
    `werkbonnen?select=id&bedrijf_id=eq.${BEDRIJF_A}&status=eq.goedgekeurd&beoordeeld_op=gte.${encodeURIComponent(weekStartAmsterdam())}&order=id.asc`,
  );
  const kandidaten = voor.data.map((rij) => rij.id);
  for (const id of nieuw) assert.ok(kandidaten.includes(id), 'nieuwe bon moet kandidaat zijn');

  const [eerste, tweede] = await Promise.all([
    exportWeek(accounts.eigenaarA, BEDRIJF_A),
    exportWeek(accounts.eigenaarA, BEDRIJF_A),
  ]);
  const statussen = [eerste.status, tweede.status].sort((a, b) => a - b);
  assert.deepEqual(statussen, [200, 409], 'precies één aanvraag levert een bestand, de andere krijgt 409');

  const winnaar = eerste.status === 200 ? eerste : tweede;
  const verliezer = eerste.status === 409 ? eerste : tweede;
  assert.equal(verliezer.tekst.includes(';'), false, 'de tweede aanvraag levert geen CSV-regels');

  const ids = csvIds(winnaar.tekst);
  assert.equal(new Set(ids).size, ids.length, 'geen dubbele bonregels in het bestand');
  assert.deepEqual([...ids].sort(), [...kandidaten].sort(), 'het bestand bevat elke kandidaat precies één keer');

  const na = await rest(
    accounts.eigenaarA,
    `werkbonnen?select=id,status&id=in.(${kandidaten.join(',')})`,
  );
  assert.equal(na.data.length, kandidaten.length);
  assert.ok(na.data.every((rij) => rij.status === 'gefactureerd'), 'alle bonnen staan na de export op gefactureerd');

  const log = await rest(
    accounts.eigenaarA,
    `werkbon_overgangen?select=werkbon_id,van,naar&werkbon_id=in.(${kandidaten.join(',')})&van=eq.goedgekeurd&naar=eq.gefactureerd`,
  );
  assert.equal(log.data.length, kandidaten.length, 'elke bon heeft precies één overgang naar gefactureerd');
  assert.equal(new Set(log.data.map((rij) => rij.werkbon_id)).size, kandidaten.length);

  const derde = await exportWeek(accounts.eigenaarA, BEDRIJF_A);
  assert.equal(derde.status, 409, 'een latere export in dezelfde week levert niets meer op');
});

test('de service-role key staat alleen in de secrets van de functie', () => {
  const appBestanden = scanBestanden('src', ['.ts', '.astro', '.js', '.mjs']);
  for (const pad of appBestanden) {
    const inhoud = readFileSync(pad, 'utf8');
    assert.equal(inhoud.includes('SUPABASE_SERVICE_ROLE_KEY'), false, `${pad} mag de service-role secret niet noemen`);
    assert.equal(inhoud.includes('service_role'), false, `${pad} mag geen service-role gebruiken`);
  }

  const envVoorbeeld = readFileSync('.env.example', 'utf8');
  assert.equal(envVoorbeeld.includes('SERVICE_ROLE'), false, '.env.example bevat alleen de anon-key');
  assert.equal(envVoorbeeld.includes('service_role'), false, '.env.example bevat alleen de anon-key');

  assert.ok(existsSync('supabase/functions/export-week/index.ts'), 'de Edge Function bestaat');
  const functie = readFileSync('supabase/functions/export-week/index.ts', 'utf8');
  assert.ok(
    functie.includes("Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')"),
    'de functie leest de service-role key alleen uit zijn secrets',
  );
  assert.equal(/eyJ[a-zA-Z0-9_-]{20,}/.test(functie), false, 'geen ingebakken sleutel in de functiebron');
});
