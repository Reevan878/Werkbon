import { expect, test, type Page } from '@playwright/test';
import { createClient, type SupabaseClient } from '@supabase/supabase-js';

const WACHTWOORD = 'Werkbon!2026';
const BEDRIJF_A = '11111111-1111-4111-8111-111111111111';
const CONFLICT_MELDING =
  'Deze bon is intussen gewijzigd of ingediend. Je wijziging is niet opgeslagen. Herlaad de bon en voer je wijziging opnieuw in.';

type BonStand = {
  id: string;
  klant: string;
  omschrijving: string;
  uren: number | string;
  materiaal: string;
  status: string;
  versie: number;
};

async function login(page: Page, email: string) {
  await page.goto('/login');
  await page.getByLabel('E-mailadres').fill(email);
  await page.getByLabel('Wachtwoord').fill(WACHTWOORD);
  await page.getByRole('button', { name: 'Inloggen' }).click();
  await page.waitForURL('**/bonnen');
}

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

async function maakConcept(client: SupabaseClient, klant: string): Promise<string> {
  const { data, error } = await client.rpc('maak_werkbon', {
    p_bedrijf_id: BEDRIJF_A,
    p_klant: klant,
    p_omschrijving: 'Beginsituatie op de server',
  });
  expect(error).toBeNull();
  expect(typeof data).toBe('string');
  return data as string;
}

async function leesBon(client: SupabaseClient, id: string): Promise<BonStand> {
  const { data, error } = await client
    .from('werkbonnen')
    .select('id, klant, omschrijving, uren, materiaal, status, versie')
    .eq('id', id)
    .single();
  expect(error).toBeNull();
  return data as BonStand;
}

test('alleen de app gewijzigd: opslaan met de actuele versie lukt', async ({ page }) => {
  const uniek = `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
  const monteur = await ingelogd('monteur-a@werkbon.test');
  const id = await maakConcept(monteur, `Conflict app ${uniek}`);

  await login(page, 'monteur-a@werkbon.test');
  await page.goto(`/bonnen/${id}`);
  await expect(page.getByRole('heading', { name: 'Bon aanpassen' })).toBeVisible();
  await expect(page.locator('input[name="versie"]')).toHaveValue('1');

  await page.getByLabel('Klant', { exact: true }).fill(`Conflict app aangepast ${uniek}`);
  await page.getByLabel('Omschrijving', { exact: true }).fill('Alleen de app heeft dit gewijzigd.');
  await page.getByLabel('Uren', { exact: true }).fill('3,5');
  await page.getByLabel('Materiaal', { exact: true }).fill('Alleen appmateriaal');
  await page.getByRole('button', { name: 'Wijzigingen opslaan' }).click();

  await expect(page.locator('.melding-ok')).toContainText('Wijzigingen zijn opgeslagen.');
  await expect(page.getByRole('alert')).toHaveCount(0);
  await expect(page.getByRole('heading', { name: `Conflict app aangepast ${uniek}` })).toBeVisible();

  const stand = await leesBon(monteur, id);
  expect(stand.klant).toBe(`Conflict app aangepast ${uniek}`);
  expect(stand.omschrijving).toBe('Alleen de app heeft dit gewijzigd.');
  expect(stand.materiaal).toBe('Alleen appmateriaal');
  expect(Number(stand.uren)).toBe(3.5);
  expect(stand.status).toBe('concept');
  expect(stand.versie).toBe(2);
});

test('alleen de server gewijzigd: een ingediende bon wordt niet overschreven door de oude app', async ({ page }) => {
  const uniek = `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
  const monteur = await ingelogd('monteur-a@werkbon.test');
  const id = await maakConcept(monteur, `Conflict server ${uniek}`);

  await login(page, 'monteur-a@werkbon.test');
  await page.goto(`/bonnen/${id}`);
  await expect(page.locator('input[name="versie"]')).toHaveValue('1');

  // De pagina blijft op versie 1 staan terwijl een andere sessie de bon indient.
  const { error: indienFout } = await monteur.rpc('dien_werkbon_in', { p_id: id });
  expect(indienFout).toBeNull();
  const naIndienen = await leesBon(monteur, id);
  expect(naIndienen.status).toBe('ingediend');
  expect(naIndienen.versie).toBe(2);

  await page.getByLabel('Omschrijving', { exact: true }).fill('Oude app probeert de ingediende bon te wijzigen.');
  await page.getByRole('button', { name: 'Wijzigingen opslaan' }).click();

  await expect(page.getByRole('alert')).toContainText(CONFLICT_MELDING);
  await expect(page.getByRole('region', { name: 'Niet opgeslagen wijzigingen' })).toContainText(
    'Oude app probeert de ingediende bon te wijzigen.',
  );
  await expect(page.getByRole('heading', { name: 'Bon aanpassen' })).toHaveCount(0);

  const stand = await leesBon(monteur, id);
  expect(stand.status).toBe('ingediend');
  expect(stand.omschrijving).toBe('Beginsituatie op de server');
  expect(stand.versie).toBe(2);
});

test('allebei gewijzigd: conflict toont een melding, bewaart de serverstand en blokkeert blind opnieuw opslaan', async ({
  page,
}) => {
  const uniek = `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
  const monteur = await ingelogd('monteur-a@werkbon.test');
  const id = await maakConcept(monteur, `Conflict beide ${uniek}`);

  await login(page, 'monteur-a@werkbon.test');
  await page.goto(`/bonnen/${id}`);
  await expect(page.locator('input[name="versie"]')).toHaveValue('1');

  await page.getByLabel('Klant', { exact: true }).fill(`Appklant ${uniek}`);
  await page.getByLabel('Omschrijving', { exact: true }).fill('Wijziging alleen in de oude app.');
  await page.getByLabel('Uren', { exact: true }).fill('9');
  await page.getByLabel('Materiaal', { exact: true }).fill('Appmateriaal');

  // Een andere sessie wijzigt dezelfde bon op de server, nog steeds als concept.
  const { data: nieuweVersie, error: serverFout } = await monteur.rpc('bewaar_werkbon', {
    p_id: id,
    p_versie: 1,
    p_klant: `Serverklant ${uniek}`,
    p_omschrijving: 'Wijziging op de server.',
    p_uren: 2,
    p_materiaal: 'Servermateriaal',
  });
  expect(serverFout).toBeNull();
  expect(nieuweVersie).toBe(2);

  await page.getByRole('button', { name: 'Wijzigingen opslaan' }).click();

  await expect(page.getByRole('alert')).toContainText(CONFLICT_MELDING);
  const nietOpgeslagen = page.getByRole('region', { name: 'Niet opgeslagen wijzigingen' });
  await expect(nietOpgeslagen).toContainText(`Appklant ${uniek}`);
  await expect(nietOpgeslagen).toContainText('Wijziging alleen in de oude app.');
  await expect(nietOpgeslagen).toContainText('9');
  await expect(nietOpgeslagen).toContainText('Appmateriaal');
  await expect(page.getByRole('heading', { name: 'Bon aanpassen' })).toHaveCount(0);
  await expect(page.getByRole('button', { name: 'Wijzigingen opslaan' })).toHaveCount(0);

  const stand = await leesBon(monteur, id);
  expect(stand.klant).toBe(`Serverklant ${uniek}`);
  expect(stand.omschrijving).toBe('Wijziging op de server.');
  expect(Number(stand.uren)).toBe(2);
  expect(stand.materiaal).toBe('Servermateriaal');
  expect(stand.status).toBe('concept');
  expect(stand.versie).toBe(2);
  await expect(page.getByRole('heading', { name: `Serverklant ${uniek}` })).toBeVisible();

  await page.getByRole('link', { name: 'Herlaad de bon' }).click();
  await expect(page.getByRole('heading', { name: 'Bon aanpassen' })).toBeVisible();
  await expect(page.locator('input[name="versie"]')).toHaveValue('2');
  await expect(page.getByLabel('Klant', { exact: true })).toHaveValue(`Serverklant ${uniek}`);
  await expect(page.getByLabel('Omschrijving', { exact: true })).toHaveValue('Wijziging op de server.');
});
