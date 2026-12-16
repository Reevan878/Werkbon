import { expect, test, type Page } from '@playwright/test';
import { createClient, type SupabaseClient } from '@supabase/supabase-js';

const WACHTWOORD = 'Werkbon!2026';
const BEDRIJF_A = '11111111-1111-4111-8111-111111111111';
const MAX_BYTES = 5 * 1024 * 1024;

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
    p_omschrijving: 'Bon voor de fotopagina.',
  });
  expect(error).toBeNull();
  return data as string;
}

test('monteur voegt via de bonpagina een foto toe, ziet hem en verwijdert hem', async ({ page }) => {
  const a = await ingelogd('monteur-a@werkbon.test');
  const bonId = await maakBon(a, `Foto-UI ${Date.now()}`);
  await loginUi(page, 'monteur-a@werkbon.test');

  await page.goto(`/bonnen/${bonId}`);
  await expect(page.getByRole('heading', { name: "Foto's" })).toBeVisible();
  await expect(page.getByText("Nog geen foto's toegevoegd.")).toBeVisible();

  await page.getByLabel('Foto toevoegen').setInputFiles({
    name: 'keuken.png',
    mimeType: 'image/png',
    buffer: PNG_1X1,
  });
  await page.getByRole('button', { name: 'Foto uploaden' }).click();
  await page.waitForURL(new RegExp(`/bonnen/${bonId}\\?bericht=foto-toegevoegd$`));

  await expect(page.getByText('Foto toegevoegd.')).toBeVisible();
  const afbeelding = page.getByRole('img', { name: /^Foto 1 van/ });
  await expect(afbeelding).toBeVisible();
  const src = await afbeelding.getAttribute('src');
  expect(src).toMatch(new RegExp(`^/bonnen/${bonId}/fotos/[0-9a-f-]{36}$`));
  expect(src).not.toMatch(/^https?:\/\//);
  await expect
    .poll(async () => afbeelding.evaluate((el: HTMLImageElement) => el.complete && el.naturalWidth > 0))
    .toBe(true);

  await page.getByRole('button', { name: 'Verwijderen' }).click();
  await page.waitForURL(new RegExp(`/bonnen/${bonId}\\?bericht=foto-verwijderd$`));

  await expect(page.getByText('Foto verwijderd.')).toBeVisible();
  await expect(page.getByRole('img', { name: /^Foto 1 van/ })).toHaveCount(0);
  await expect(page.getByText("Nog geen foto's toegevoegd.")).toBeVisible();
});

test('de bonpagina toont de serverfout bij een te grote of verkeerde foto', async ({ page }) => {
  const a = await ingelogd('monteur-a@werkbon.test');
  const bonId = await maakBon(a, `Foto-UI-fout ${Date.now()}`);
  await loginUi(page, 'monteur-a@werkbon.test');

  await page.goto(`/bonnen/${bonId}`);
  const invoer = page.getByLabel('Foto toevoegen');
  const knop = page.getByRole('button', { name: 'Foto uploaden' });

  const teGroot = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff]), Buffer.alloc(MAX_BYTES + 1 - 3, 0)]);
  await invoer.setInputFiles({ name: 'groot.jpg', mimeType: 'image/jpeg', buffer: teGroot });
  await knop.click();
  await expect(page.getByRole('alert')).toContainText('De foto is groter dan 5 MB.');
  await expect(page.getByText("Nog geen foto's toegevoegd.")).toBeVisible();

  await invoer.setInputFiles({
    name: 'nep.png',
    mimeType: 'image/png',
    buffer: Buffer.from('dit is geen png'),
  });
  await knop.click();
  await expect(page.getByRole('alert')).toContainText('Alleen JPG en PNG zijn toegestaan.');

  const { count } = await a
    .from('werkbon_fotos')
    .select('id', { count: 'exact', head: true })
    .eq('werkbon_id', bonId);
  expect(count).toBe(0);
});
