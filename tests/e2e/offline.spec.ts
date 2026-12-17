import { expect, test, type Page } from '@playwright/test';
import { createClient } from '@supabase/supabase-js';
import { mkdirSync } from 'node:fs';

const WACHTWOORD = 'Werkbon!2026';

async function login(page: Page, email: string) {
  await page.goto('/login');
  await page.getByLabel('E-mailadres').fill(email);
  await page.getByLabel('Wachtwoord').fill(WACHTWOORD);
  await page.getByRole('button', { name: 'Inloggen' }).click();
  await page.waitForURL('**/bonnen');
}

async function wachtOpOfflineShell(page: Page) {
  await page.evaluate(async () => {
    await navigator.serviceWorker.ready;
    const cache = await caches.open('werkbon-offline-v1');
    for (let i = 0; i < 50; i++) {
      if (await cache.match('/offline')) return;
      await new Promise((resolve) => setTimeout(resolve, 100));
    }
    throw new Error('offline-shell is niet gecachet');
  });
}

async function serverBonnen(klant: string) {
  const url = process.env.PUBLIC_SUPABASE_URL;
  const anonKey = process.env.PUBLIC_SUPABASE_ANON_KEY;
  expect(url, 'PUBLIC_SUPABASE_URL ontbreekt').toBeTruthy();
  expect(anonKey, 'PUBLIC_SUPABASE_ANON_KEY ontbreekt').toBeTruthy();

  const client = createClient(url!, anonKey!, { auth: { persistSession: false } });
  const { error: loginFout } = await client.auth.signInWithPassword({
    email: 'monteur-a@werkbon.test',
    password: WACHTWOORD,
  });
  expect(loginFout).toBeNull();

  const { data, error } = await client.from('werkbonnen').select('id, status, omschrijving').eq('klant', klant);
  expect(error).toBeNull();
  return (data ?? []) as { id: string; status: string; omschrijving: string }[];
}

async function screenshot(page: Page, naam: string) {
  mkdirSync('docs/bewijs', { recursive: true });
  await page.screenshot({ path: `docs/bewijs/${naam}.png`, fullPage: true });
}

test('offline een bon opslaan, heropenen en na verbinding precies één keer versturen', async ({ context, page }) => {
  const klant = `Offline klant ${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
  const omschrijving = 'Werkzaamheden zonder verbinding vastgelegd.';

  await login(page, 'monteur-a@werkbon.test');
  await expect(page.locator('[data-wachtrij-teller] [data-wachtrij-aantal]')).toHaveText('0');
  await wachtOpOfflineShell(page);

  await context.setOffline(true);
  await page.goto('/bonnen');
  await expect(page.getByRole('heading', { name: 'Offline' })).toBeVisible();
  await expect(page.locator('#aantal')).toHaveText('0');

  await page.getByLabel('Klant', { exact: true }).fill(klant);
  await page.getByLabel('Omschrijving van de werkzaamheden').fill(omschrijving);
  await page.getByRole('button', { name: 'Opslaan als concept' }).click();

  await expect(page.locator('#wachtrij-rijen tr')).toHaveCount(1);
  await expect(page.locator('#wachtrij-rijen tr')).toContainText(klant);
  await expect(page.locator('#wachtrij-rijen tr')).toContainText('Nog niet verstuurd');
  await expect(page.locator('#aantal')).toHaveText('1');
  await expect.poll(async () => (await serverBonnen(klant)).length).toBe(0);
  await screenshot(page, '27-offline-nog-niet-verstuurd');

  // App sluiten en opnieuw openen terwijl de verbinding nog weg is.
  await page.close();
  const opnieuw = await context.newPage();
  await opnieuw.goto('/bonnen');
  await expect(opnieuw.getByRole('heading', { name: 'Offline' })).toBeVisible();
  await expect(opnieuw.locator('#aantal')).toHaveText('1');
  await expect(opnieuw.locator('#wachtrij-rijen tr')).toContainText(klant);
  await expect(opnieuw.locator('#wachtrij-rijen tr')).toContainText('Nog niet verstuurd');

  await context.setOffline(false);
  await expect(opnieuw.getByRole('heading', { name: klant, exact: true })).toBeVisible({ timeout: 15_000 });
  await expect(opnieuw.locator('.badge').first()).toHaveText('Concept');
  await expect(opnieuw.locator('[data-wachtrij-teller] [data-wachtrij-aantal]')).toHaveText('0');

  const bonnen = await serverBonnen(klant);
  expect(bonnen, 'de bon staat precies één keer op de server').toHaveLength(1);
  expect(bonnen[0].status).toBe('concept');
  expect(bonnen[0].omschrijving).toBe(omschrijving);

  await opnieuw.goto('/bonnen');
  await expect(opnieuw.locator('[data-wachtrij-teller] [data-wachtrij-aantal]')).toHaveText('0');
  await expect(opnieuw.locator('[data-wachtende-lijst]')).toBeHidden();
  await expect(opnieuw.getByRole('link', { name: klant })).toBeVisible();
  await screenshot(opnieuw, '28-offline-gesynchroniseerd');
});

test('een verloren antwoord na een geslaagde eerste poging geeft bij opnieuw versturen geen tweede bon', async ({
  page,
}) => {
  const klant = `Offline herstel ${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
  const omschrijving = 'Eerste antwoord gaat verloren na de server.';
  let postAantal = 0;
  let laatTweedeDoor!: () => void;
  const tweedeWacht = new Promise<void>((resolve) => {
    laatTweedeDoor = resolve;
  });

  await login(page, 'monteur-a@werkbon.test');
  await expect(page.locator('[data-wachtrij-teller] [data-wachtrij-aantal]')).toHaveText('0');

  await page.route('**/api/werkbonnen', async (route) => {
    if (route.request().method() !== 'POST') {
      await route.continue();
      return;
    }

    postAantal += 1;
    if (postAantal === 1) {
      const response = await route.fetch();
      expect(response.status()).toBe(200);
      // De server heeft de bon al opgeslagen; de browser krijgt de response nooit.
      await route.abort('failed');
      return;
    }

    if (postAantal === 2) {
      // Houd de automatische tweede poging vast zodat we de wachtrij kunnen zien.
      await tweedeWacht;
      await route.continue();
      return;
    }

    await route.continue();
  });

  await page.goto('/bonnen/nieuw');
  await page.getByLabel('Klant', { exact: true }).fill(klant);
  await page.getByLabel('Omschrijving van de werkzaamheden').fill(omschrijving);
  await page.getByRole('button', { name: 'Opslaan als concept' }).click();

  await page.waitForURL('**/bonnen?bericht=wachtend');
  await expect(page.locator('[data-wachtende-lijst]')).toBeVisible();
  await expect(page.locator('[data-wachtende-lijst]')).toContainText(klant);
  await expect(page.locator('[data-wachtende-lijst]')).toContainText('Nog niet verstuurd');
  await expect(page.locator('[data-wachtrij-teller] [data-wachtrij-aantal]')).toHaveText('1');

  // De bon staat al op de server, maar de app weet dat nog niet en probeert opnieuw.
  expect(await serverBonnen(klant)).toHaveLength(1);
  laatTweedeDoor();

  await expect(page.locator('[data-wachtrij-teller] [data-wachtrij-aantal]')).toHaveText('0');
  await expect(page.locator('[data-wachtende-lijst]')).toBeHidden();
  await expect(page.getByRole('link', { name: klant })).toBeVisible();

  const bonnen = await serverBonnen(klant);
  expect(postAantal, 'de app heeft twee keer geprobeerd te versturen').toBe(2);
  expect(bonnen, 'twee keer versturen levert precies één bon op').toHaveLength(1);
  expect(bonnen[0].status).toBe('concept');
});
