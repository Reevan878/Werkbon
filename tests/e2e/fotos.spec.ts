import { expect, test, type Page } from '@playwright/test';
import { createClient, type SupabaseClient } from '@supabase/supabase-js';

const WACHTWOORD = 'Werkbon!2026';
const BEDRIJF_A = '11111111-1111-4111-8111-111111111111';
const BASE_URL = 'http://127.0.0.1:4321';
const BUCKET = 'werkbon-fotos';
const MAX_BYTES = 5 * 1024 * 1024;

// Geldige 1x1 PNG.
const PNG_1X1 = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  'base64',
);

function supabaseClient(): SupabaseClient {
  const url = process.env.PUBLIC_SUPABASE_URL;
  const anonKey = process.env.PUBLIC_SUPABASE_ANON_KEY;
  if (!url || !anonKey) {
    throw new Error('PUBLIC_SUPABASE_URL en PUBLIC_SUPABASE_ANON_KEY zijn verplicht.');
  }
  return createClient(url, anonKey, { auth: { persistSession: false } });
}

async function ingelogd(email: string): Promise<SupabaseClient> {
  const client = supabaseClient();
  const { error } = await client.auth.signInWithPassword({ email, password: WACHTWOORD });
  expect(error, `demo-account ${email} moet kunnen inloggen`).toBeNull();
  return client;
}

async function loginUi(page: Page, email: string) {
  await page.goto('/login');
  await page.getByLabel('E-mailadres').fill(email);
  await page.getByLabel('Wachtwoord').fill(WACHTWOORD);
  await page.getByRole('button', { name: 'Inloggen' }).click();
  await page.waitForURL('**/bonnen');
}

async function maakBon(client: SupabaseClient, klant: string): Promise<string> {
  const { data, error } = await client.rpc('maak_werkbon', {
    p_bedrijf_id: BEDRIJF_A,
    p_klant: klant,
    p_omschrijving: 'Bon voor fototests.',
  });
  expect(error, 'monteur A moet een conceptbon kunnen aanmaken').toBeNull();
  expect(data, 'maak_werkbon geeft een id terug').toBeTruthy();
  return data as string;
}

async function upload(
  page: Page,
  bonId: string,
  bestand: { name: string; mimeType: string; buffer: Buffer },
) {
  return page.request.post(`/bonnen/${bonId}/fotos`, {
    headers: { Origin: BASE_URL, Accept: 'application/json' },
    multipart: { foto: bestand },
    maxRedirects: 0,
  });
}

test('A kan een foto uploaden en B kan hem niet openen via het juiste pad of een geraden adres', async ({
  page,
  browser,
}) => {
  const a = await ingelogd('monteur-a@werkbon.test');
  const bonId = await maakBon(a, `Foto-toegang ${Date.now()}`);
  await loginUi(page, 'monteur-a@werkbon.test');

  const uploadResponse = await upload(page, bonId, { name: 'proef.png', mimeType: 'image/png', buffer: PNG_1X1 });
  expect(uploadResponse.status(), await uploadResponse.text()).toBe(201);
  const { id: fotoId } = (await uploadResponse.json()) as { id: string };

  // 3. In de database staat het pad, geen tijdelijk adres.
  const { data: rij, error: rijFout } = await a
    .from('werkbon_fotos')
    .select('*')
    .eq('id', fotoId)
    .single();
  expect(rijFout).toBeNull();
  const foto = rij as { pad: string; content_type: string; grootte: number };
  expect(foto.pad).toMatch(
    new RegExp(`^${BEDRIJF_A}/${bonId}/${fotoId}\\.png$`),
  );
  expect(foto.pad).not.toMatch(/^https?:\/\//);
  expect(JSON.stringify(rij)).not.toMatch(/https?:\/\//);
  expect(foto.content_type).toBe('image/png');
  expect(foto.grootte).toBe(PNG_1X1.length);

  // A opent de foto via de beveiligde eigen route.
  const aResponse = await page.request.get(`/bonnen/${bonId}/fotos/${fotoId}`);
  expect(aResponse.status()).toBe(200);
  expect(aResponse.headers()['content-type']).toContain('image/png');
  expect(Buffer.compare(await aResponse.body(), PNG_1X1)).toBe(0);

  // B probeert dezelfde route met het juiste pad.
  const bContext = await browser.newContext();
  const bPage = await bContext.newPage();
  await loginUi(bPage, 'planner-b@werkbon.test');

  const bRoute = await bPage.request.get(`/bonnen/${bonId}/fotos/${fotoId}`);
  expect(bRoute.status(), 'B krijgt via de app-route geen foto van A').toBe(404);

  // B probeert een geraden adres in de app-route.
  const bGok = await bPage.request.get(`/bonnen/${bonId}/fotos/00000000-0000-4000-8000-000000000000`);
  expect(bGok.status()).toBe(404);

  // B kan ook niet naar de bon van A uploaden.
  const bUpload = await bPage.request.post(`/bonnen/${bonId}/fotos`, {
    headers: { Origin: BASE_URL, Accept: 'application/json' },
    multipart: { foto: { name: 'inbraak.png', mimeType: 'image/png', buffer: PNG_1X1 } },
    maxRedirects: 0,
  });
  expect(bUpload.status()).toBe(404);

  // B probeert de publieke bucket-URL.
  const publiek = await fetch(`${process.env.PUBLIC_SUPABASE_URL}/storage/v1/object/public/${BUCKET}/${foto.pad}`);
  expect([400, 403, 404]).toContain(publiek.status);
  await bContext.close();

  // B probeert het via de Storage API met een eigen sessie en het exacte pad.
  const b = await ingelogd('planner-b@werkbon.test');
  const { data: bDownload, error: bDownloadFout } = await b.storage.from(BUCKET).download(foto.pad);
  expect(bDownloadFout, 'Storage-RLS weigert B').not.toBeNull();
  expect(bDownload).toBeNull();

  const { data: bSessie } = await b.auth.getSession();
  const authenticatedUrl = `${process.env.PUBLIC_SUPABASE_URL}/storage/v1/object/authenticated/${BUCKET}/${foto.pad}`;
  const bAuthenticated = await fetch(authenticatedUrl, {
    headers: {
      Authorization: `Bearer ${bSessie.session?.access_token}`,
      apikey: process.env.PUBLIC_SUPABASE_ANON_KEY ?? '',
    },
  });
  expect(bAuthenticated.status).not.toBe(200);

  // Opruimen: A verwijdert de foto.
  const verwijder = await page.request.delete(`/bonnen/${bonId}/fotos/${fotoId}`, {
    headers: { Origin: BASE_URL, Accept: 'application/json' },
  });
  expect(verwijder.status()).toBe(204);
});

test('de server weigert een bestand groter dan 5 MB en een ander type dan jpg of png', async ({ page }) => {
  const a = await ingelogd('monteur-a@werkbon.test');
  const bonId = await maakBon(a, `Foto-validatie ${Date.now()}`);
  await loginUi(page, 'monteur-a@werkbon.test');

  const teGroot = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff]), Buffer.alloc(MAX_BYTES + 1 - 3, 0)]);
  const groot = await upload(page, bonId, { name: 'groot.jpg', mimeType: 'image/jpeg', buffer: teGroot });
  expect(groot.status()).toBe(413);
  expect(await groot.json()).toEqual({ fout: 'bestand_te_groot' });

  const tekst = Buffer.from('dit is geen afbeelding');
  const txt = await upload(page, bonId, { name: 'notitie.txt', mimeType: 'text/plain', buffer: tekst });
  expect(txt.status()).toBe(415);
  expect(await txt.json()).toEqual({ fout: 'ongeldig_bestandstype' });

  const svg = await upload(page, bonId, {
    name: 'beeld.svg',
    mimeType: 'image/svg+xml',
    buffer: Buffer.from('<svg xmlns="http://www.w3.org/2000/svg"></svg>'),
  });
  expect(svg.status()).toBe(415);

  const gif = await upload(page, bonId, {
    name: 'beeld.gif',
    mimeType: 'image/gif',
    buffer: Buffer.from([0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x00, 0x00]),
  });
  expect(gif.status()).toBe(415);

  // Tekst met een .png-naam en image/png-label: de server kijkt naar de bytes.
  const vermomd = await upload(page, bonId, { name: 'nep.png', mimeType: 'image/png', buffer: tekst });
  expect(vermomd.status()).toBe(415);
  expect(await vermomd.json()).toEqual({ fout: 'ongeldig_bestandstype' });

  const { count, error } = await a
    .from('werkbon_fotos')
    .select('id', { count: 'exact', head: true })
    .eq('werkbon_id', bonId);
  expect(error).toBeNull();
  expect(count, 'geweigerde uploads laten geen fotometadata achter').toBe(0);
});

test('een bon met foto kan niet worden verwijderd; de foto verwijderen ruimt metadata en bestand op', async ({
  page,
}) => {
  const a = await ingelogd('monteur-a@werkbon.test');
  const bonId = await maakBon(a, `Foto-verwijderen ${Date.now()}`);
  await loginUi(page, 'monteur-a@werkbon.test');

  const uploadResponse = await upload(page, bonId, { name: 'blijft.png', mimeType: 'image/png', buffer: PNG_1X1 });
  expect(uploadResponse.status()).toBe(201);
  const { id: fotoId } = (await uploadResponse.json()) as { id: string };

  const { data: rij } = await a.from('werkbon_fotos').select('pad').eq('id', fotoId).single();
  const pad = (rij as { pad: string }).pad;

  // De bon verwijderen via de API wordt geweigerd.
  const { error: bonVerwijderFout } = await a.from('werkbonnen').delete().eq('id', bonId);
  expect(bonVerwijderFout?.code).toBe('42501');

  // Foto en bestand bestaan daarna nog.
  const nogAanwezig = await page.request.get(`/bonnen/${bonId}/fotos/${fotoId}`);
  expect(nogAanwezig.status()).toBe(200);

  // De auteur verwijdert de foto via de eigen route.
  const verwijder = await page.request.delete(`/bonnen/${bonId}/fotos/${fotoId}`, {
    headers: { Origin: BASE_URL, Accept: 'application/json' },
  });
  expect(verwijder.status()).toBe(204);

  const weg = await page.request.get(`/bonnen/${bonId}/fotos/${fotoId}`);
  expect(weg.status()).toBe(404);

  const { count } = await a
    .from('werkbon_fotos')
    .select('id', { count: 'exact', head: true })
    .eq('id', fotoId);
  expect(count).toBe(0);

  const { data: objecten } = await a.storage.from(BUCKET).list(`${BEDRIJF_A}/${bonId}`);
  expect(objecten ?? []).toEqual([]);
  expect(pad).toContain(`${BEDRIJF_A}/${bonId}/`);
});
