import { expect, test, type Page } from '@playwright/test';
import { mkdirSync } from 'node:fs';

const WACHTWOORD = 'Werkbon!2026';

async function login(page: Page, email: string) {
  await page.goto('/login');
  await page.getByLabel('E-mailadres').fill(email);
  await page.getByLabel('Wachtwoord').fill(WACHTWOORD);
  await page.getByRole('button', { name: 'Inloggen' }).click();
  await page.waitForURL('**/bonnen');
}

async function screenshot(page: Page, naam: string, volledigePagina = true) {
  mkdirSync('docs/bewijs', { recursive: true });
  await page.screenshot({ path: `docs/bewijs/${naam}.png`, fullPage: volledigePagina });
}

async function maakEnLeverIn(page: Page, klant: string) {
  await page.goto('/bonnen/nieuw');
  await page.getByLabel('Klant', { exact: true }).fill(klant);
  await page.getByLabel('Omschrijving van de werkzaamheden').fill('E2E-werkzaamheden: keuken plaatsen en aansluiten.');
  await page.getByRole('button', { name: 'Opslaan als concept' }).click();
  await page.waitForURL('**/bonnen/**');
  await expect(page.locator('.badge').first()).toHaveText('Concept');
  await page.getByRole('button', { name: 'Inleveren bij planner' }).click();
  await expect(page.locator('.badge').first()).toHaveText('Ingediend');
}

test('niet ingelogd wordt naar de loginpagina gestuurd', async ({ page }) => {
  await page.goto('/bonnen');
  await expect(page).toHaveURL(/\/login$/);
  await expect(page.getByRole('heading', { name: 'Log in op WerkBon' })).toBeVisible();
  await page.getByText('Lokale demo-accounts').click();
  await screenshot(page, '01-inloggen');
});

test('een POST vanaf een andere site wordt geweigerd', async ({ request }) => {
  const response = await request.post('/login', {
    headers: { Origin: 'https://evil.example' },
    form: { email: 'planner-a@werkbon.test', wachtwoord: WACHTWOORD },
  });
  expect(response.status()).toBe(403);
  expect(await response.text()).toContain('Cross-site verzoek geweigerd');
});

test('monteur maakt concept, past aan en levert in; planner keurt goed', async ({ page, browser }) => {
  const klant = `E2E Keukenrenovatie ${Date.now()}`;
  const klantAangepast = `${klant} (aangepast)`;

  await login(page, 'monteur-a@werkbon.test');
  const sessieCookie = (await page.context().cookies()).find((c) => c.name.includes('auth-token'));
  expect(sessieCookie?.httpOnly, 'de Supabase-sessiecookie moet httpOnly zijn').toBe(true);
  await expect(page.getByRole('heading', { name: 'Mijn werkbonnen' })).toBeVisible();
  await expect(page.getByRole('link', { name: 'Team' })).toHaveCount(0);
  await expect(page.getByText('Hotel Zeezicht')).toHaveCount(0);
  await screenshot(page, '02-monteur-lijst', false);

  await page.getByRole('link', { name: '+ Nieuwe werkbon' }).click();
  await page.getByLabel('Klant', { exact: true }).fill(klant);
  await page.getByLabel('Omschrijving van de werkzaamheden').fill('E2E-werkzaamheden: keuken plaatsen en aansluiten.');
  await page.getByRole('button', { name: 'Opslaan als concept' }).click();
  await page.waitForURL('**/bonnen/**');
  await expect(page.locator('.badge').first()).toHaveText('Concept');
  await screenshot(page, '03-monteur-concept');

  await page.getByLabel('Klant', { exact: true }).fill(klantAangepast);
  await page.getByLabel('Omschrijving', { exact: true }).fill('Aangepaste omschrijving na controle.');
  await page.getByRole('button', { name: 'Wijzigingen opslaan' }).click();
  await expect(page.locator('.melding-ok')).toContainText('Wijzigingen zijn opgeslagen.');
  await expect(page.getByRole('heading', { name: klantAangepast })).toBeVisible();

  await page.getByRole('button', { name: 'Inleveren bij planner' }).click();
  await expect(page.locator('.badge').first()).toHaveText('Ingediend');
  await expect(page.locator('.melding-ok')).toContainText('Werkbon ingeleverd bij de planner.');
  await expect(page.getByRole('button', { name: 'Inleveren bij planner' })).toHaveCount(0);

  const plannerContext = await browser.newContext();
  const planner = await plannerContext.newPage();
  await login(planner, 'planner-a@werkbon.test');
  await expect(planner.getByRole('heading', { name: 'Alle werkbonnen' })).toBeVisible();
  await expect(planner.getByText('Hotel Zeezicht')).toHaveCount(0);
  await planner.getByRole('link', { name: klantAangepast }).click();
  await expect(planner.getByRole('button', { name: 'Goedkeuren' })).toBeVisible();
  await expect(planner.getByRole('button', { name: 'Afwijzen' })).toBeVisible();
  await screenshot(planner, '04-planner-beoordeel');

  await planner.getByRole('button', { name: 'Goedkeuren' }).click();
  await expect(planner.locator('.badge').first()).toHaveText('Goedgekeurd');
  await expect(planner.locator('.melding-ok')).toContainText('Werkbon goedgekeurd.');
  await expect(planner.getByRole('button', { name: 'Goedkeuren' })).toHaveCount(0);
  await screenshot(planner, '05-planner-goedgekeurd');

  await page.reload();
  await expect(page.locator('.badge').first()).toHaveText('Goedgekeurd');
  await expect(page.getByRole('heading', { name: 'Bon aanpassen' })).toHaveCount(0);

  await plannerContext.close();
});

test('planner wijst af; monteur ziet reden, past aan en dient opnieuw in', async ({ page, browser }) => {
  const klant = `E2E Afwijzen ${Date.now()}`;

  await login(page, 'monteur-a@werkbon.test');
  await maakEnLeverIn(page, klant);

  const plannerContext = await browser.newContext();
  const planner = await plannerContext.newPage();
  await login(planner, 'planner-a@werkbon.test');
  await planner.getByRole('link', { name: klant }).click();
  await planner.getByLabel('Reden bij afwijzen').fill('Foto van de meterkast ontbreekt.');
  await planner.getByRole('button', { name: 'Afwijzen' }).click();
  await expect(planner.locator('.badge').first()).toHaveText('Afgewezen');
  await expect(planner.getByText('Foto van de meterkast ontbreekt.')).toBeVisible();
  await plannerContext.close();

  await page.reload();
  await expect(page.locator('.badge').first()).toHaveText('Afgewezen');
  await expect(page.getByText('Foto van de meterkast ontbreekt.')).toBeVisible();
  await page.getByLabel('Omschrijving', { exact: true }).fill('Aangevuld met foto van de meterkast.');
  await page.getByRole('button', { name: 'Wijzigingen opslaan' }).click();
  await expect(page.locator('.melding-ok')).toContainText('Wijzigingen zijn opgeslagen.');
  await page.getByRole('button', { name: 'Opnieuw inleveren' }).click();
  await expect(page.locator('.badge').first()).toHaveText('Ingediend');
  await expect(page.locator('.melding-ok')).toContainText('Werkbon ingeleverd bij de planner.');
});

test('Tessa werkt bij twee bedrijven en ziet per actief bedrijf de juiste scope', async ({ page }) => {
  await login(page, 'twee@werkbon.test');
  await expect(page.getByRole('heading', { name: 'Mijn werkbonnen' })).toBeVisible();
  await expect(page.getByText('Jouw rol: Monteur')).toBeVisible();
  await expect(page.getByText('Hotel Zeezicht')).toHaveCount(0);
  await expect(page.getByRole('link', { name: 'Team' })).toHaveCount(0);

  await page.getByLabel('Kies actief bedrijf').selectOption({ label: 'Installatiebedrijf Beta' });
  await page.getByRole('button', { name: 'Wissel' }).click();
  await expect(page.getByRole('heading', { name: 'Alle werkbonnen' })).toBeVisible();
  await expect(page.getByText('Jouw rol: Planner')).toBeVisible();
  await expect(page.getByText('Hotel Zeezicht').first()).toBeVisible();
  await expect(page.getByRole('link', { name: 'Team' })).toHaveCount(0);
  await screenshot(page, '06-twee-bedrijven-b', false);
});

test('eigenaar beheert leden en de laatste eigenaar wordt beschermd', async ({ page }) => {
  await login(page, 'eigenaar-a@werkbon.test');
  await page.getByRole('link', { name: 'Team' }).click();
  await expect(page.getByRole('heading', { name: 'Team en toegang' })).toBeVisible();
  await expect(page.getByText('Puck Planner (B)')).toHaveCount(0);

  await page.getByLabel('E-mailadres').fill('monteur-b@werkbon.test');
  await page.getByLabel('Rol', { exact: true }).selectOption('monteur');
  await page.getByRole('button', { name: 'Toevoegen' }).click();
  await expect(page.getByRole('status')).toContainText('Lid toegevoegd of opnieuw geactiveerd.');
  await expect(page.getByText('Milo Monteur (B)').first()).toBeVisible();
  await screenshot(page, '07-eigenaar-team');

  const eigenaarRij = page.locator('.team-rij').filter({ hasText: 'Eva Eigenaar (A)' });
  await eigenaarRij.getByLabel('Rol van Eva Eigenaar (A)').selectOption('planner');
  await eigenaarRij.getByRole('button', { name: 'Bijwerken' }).click();
  await expect(page.getByRole('alert')).toContainText('Er moet altijd minimaal één actieve eigenaar blijven.');
  await expect(page.locator('.team-rij').filter({ hasText: 'Eva Eigenaar (A)' }).getByLabel('Rol van Eva Eigenaar (A)')).toHaveValue('eigenaar');

  const miloRij = page.locator('.team-rij').filter({ hasText: 'Milo Monteur (B)' });
  await miloRij.getByLabel('Actief').uncheck();
  await miloRij.getByRole('button', { name: 'Bijwerken' }).click();
  await expect(page.getByRole('status')).toContainText('Lidmaatschap bijgewerkt.');
  await expect(page.locator('.team-rij').filter({ hasText: 'Milo Monteur (B)' }).getByText('Inactief')).toBeVisible();
});

test('monteur krijgt geen toegang tot de teampagina', async ({ page }) => {
  await login(page, 'monteur-a@werkbon.test');
  const response = await page.goto('/team');
  expect(response?.status()).toBe(403);
  await expect(page.getByText('Alleen voor eigenaren', { exact: true })).toBeVisible();
});
