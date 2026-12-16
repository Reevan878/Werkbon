import { expect, test, type Page } from '@playwright/test';
import { mkdirSync, readFileSync } from 'node:fs';

const WACHTWOORD = 'Werkbon!2026';
const BEDRIJF_A = '11111111-1111-4111-8111-111111111111';
const API_URL = process.env.PUBLIC_SUPABASE_URL;
const ANON_KEY = process.env.PUBLIC_SUPABASE_ANON_KEY;
const KNOP_NAAM = 'Goedgekeurde bonnen van deze week exporteren';

async function screenshot(page: Page, naam: string) {
  mkdirSync('docs/bewijs', { recursive: true });
  await page.screenshot({ path: `docs/bewijs/${naam}.png`, fullPage: true });
}

async function loginUi(page: Page, email: string) {
  await page.goto('/login');
  await page.getByLabel('E-mailadres').fill(email);
  await page.getByLabel('Wachtwoord').fill(WACHTWOORD);
  await page.getByRole('button', { name: 'Inloggen' }).click();
  await page.waitForURL('**/bonnen');
}

async function apiLogin(email: string): Promise<string> {
  if (!API_URL || !ANON_KEY) throw new Error('PUBLIC_SUPABASE_URL en PUBLIC_SUPABASE_ANON_KEY zijn verplicht.');
  const response = await fetch(`${API_URL}/auth/v1/token?grant_type=password`, {
    method: 'POST',
    headers: { apikey: ANON_KEY, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email, password: WACHTWOORD }),
  });
  if (response.status !== 200) throw new Error(`login voor ${email} faalde met ${response.status}`);
  return (await response.json()).access_token;
}

async function apiRpc(token: string, naam: string, args: Record<string, unknown>) {
  if (!API_URL || !ANON_KEY) throw new Error('PUBLIC_SUPABASE_URL en PUBLIC_SUPABASE_ANON_KEY zijn verplicht.');
  const response = await fetch(`${API_URL}/rest/v1/rpc/${naam}`, {
    method: 'POST',
    headers: {
      apikey: ANON_KEY,
      Authorization: `Bearer ${token}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify(args),
  });
  const tekst = await response.text();
  if (!response.ok) throw new Error(`rpc ${naam} faalde: ${response.status} ${tekst}`);
  return tekst ? JSON.parse(tekst) : null;
}

async function maakGoedgekeurdeBon(klant: string) {
  const monteur = await apiLogin('monteur-a@werkbon.test');
  const planner = await apiLogin('planner-a@werkbon.test');
  const id = await apiRpc(monteur, 'maak_werkbon', {
    p_bedrijf_id: BEDRIJF_A,
    p_klant: klant,
    p_omschrijving: 'UI-test voor weekexport.',
  });
  await apiRpc(monteur, 'dien_werkbon_in', { p_id: id });
  await apiRpc(planner, 'beoordeel_werkbon', { p_id: id, p_goedkeuren: true, p_reden: null });
  return id;
}

test('eigenaar downloadt de week één keer en ziet daarna gefactureerd', async ({ page }) => {
  const uniek = `${Date.now()}-${Math.random().toString(16).slice(2)}`;
  const klantEen = `Export UI een ${uniek}`;
  const klantTwee = `Export UI twee ${uniek}`;
  await maakGoedgekeurdeBon(klantEen);
  await maakGoedgekeurdeBon(klantTwee);

  await loginUi(page, 'eigenaar-a@werkbon.test');
  const knop = page.locator('#exporteer-week-knop');
  await expect(knop).toBeVisible();
  await expect(knop).toHaveText(KNOP_NAAM);
  await screenshot(page, '25-weekexport-knop');

  // Vertraag de serverroute zodat zichtbaar is dat de knop direct op vergrendeld gaat.
  await page.route('**/api/exporteer-week', async (route) => {
    await new Promise((resolve) => setTimeout(resolve, 400));
    await route.continue();
  });

  const downloadPromise = page.waitForEvent('download');
  await knop.click();
  await expect(knop).toBeDisabled();
  const download = await downloadPromise;

  expect(download.suggestedFilename()).toMatch(/^werkbonnen-week-\d{4}-W\d{2}\.csv$/);
  const pad = await download.path();
  expect(pad).not.toBeNull();
  const inhoud = readFileSync(pad!, 'utf8');
  expect(inhoud).toContain('bon_id;klant;omschrijving;uren;materiaal;goedgekeurd_op');
  expect(inhoud).toContain(klantEen);
  expect(inhoud).toContain(klantTwee);

  await expect(page.locator('.melding-ok')).toContainText('geëxporteerd');
  await page.unroute('**/api/exporteer-week');

  await page.goto('/bonnen?status=gefactureerd');
  await expect(page.getByRole('link', { name: klantEen }).first()).toBeVisible();
  await expect(page.getByRole('link', { name: klantTwee }).first()).toBeVisible();
  await screenshot(page, '26-weekexport-gefactureerd');

  let downloadsNa = 0;
  page.on('download', () => {
    downloadsNa += 1;
  });
  await page.goto('/bonnen');
  await page.locator('#exporteer-week-knop').click();
  await expect(page.locator('.melding-fout')).toContainText('geen goedgekeurde bonnen');
  await expect(page.locator('#exporteer-week-knop')).toBeEnabled();
  await page.waitForTimeout(300);
  expect(downloadsNa).toBe(0);
});

test('planner en monteur zien de knop niet en krijgen 403 van de serverroute', async ({ browser }) => {
  for (const email of ['planner-a@werkbon.test', 'monteur-a@werkbon.test']) {
    const context = await browser.newContext();
    const page = await context.newPage();
    await loginUi(page, email);

    await expect(page.getByRole('button', { name: KNOP_NAAM })).toHaveCount(0);
    const status = await page.evaluate(async () => {
      const response = await fetch('/api/exporteer-week', { method: 'POST' });
      return response.status;
    });
    expect(status, `${email} moet via de serverroute 403 krijgen`).toBe(403);

    await context.close();
  }
});
