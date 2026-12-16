import { expect, test, type Page } from '@playwright/test';
import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { mkdirSync } from 'node:fs';

const WACHTWOORD = 'Werkbon!2026';
const BEDRIJF_A = '11111111-1111-4111-8111-111111111111';
const PLANNER_A = 'aaaaaaaa-0000-4000-8000-000000000002';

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

test('statusflow in de UI: uren vergrendeld na inleveren, terugzetten met reden, historie en factureren', async ({ page, browser }) => {
  const klant = `E2E Statusflow ${Date.now()}`;

  await loginUi(page, 'monteur-a@werkbon.test');
  await page.goto('/bonnen/nieuw');
  await page.getByLabel('Klant', { exact: true }).fill(klant);
  await page.getByLabel('Omschrijving van de werkzaamheden').fill('Statusflow: uren en materiaal bijhouden.');
  await page.getByRole('button', { name: 'Opslaan als concept' }).click();
  await page.waitForURL(/\/bonnen\/[0-9a-f-]{36}(?:\?.*)?$/);
  await expect(page.locator('.badge').first()).toHaveText('Concept');

  const urenKaart = page.getByRole('region', { name: 'Uren en materiaal' });
  await page.getByLabel('Uren', { exact: true }).fill('2.5');
  await page.getByLabel('Materiaal', { exact: true }).fill('2 meter kabel');
  await page.getByRole('button', { name: 'Wijzigingen opslaan' }).click();
  await expect(page.locator('.melding-ok')).toContainText('Wijzigingen zijn opgeslagen.');
  await expect(urenKaart).toContainText('2,5 uur');
  await expect(urenKaart).toContainText('2 meter kabel');

  await page.getByRole('button', { name: 'Inleveren bij planner' }).click();
  await expect(page.locator('.badge').first()).toHaveText('Ingediend');
  await expect(page.getByRole('heading', { name: 'Bon aanpassen' })).toHaveCount(0);
  await expect(page.getByLabel('Uren', { exact: true })).toHaveCount(0);
  await expect(page.getByLabel('Materiaal', { exact: true })).toHaveCount(0);
  await expect(urenKaart).toContainText('2,5 uur');
  await expect(urenKaart).toContainText('2 meter kabel');
  await expect(urenKaart).toContainText('vergrendeld');
  await screenshot(page, '09-monteur-ingediend-vergrendeld');

  const plannerContext = await browser.newContext();
  const planner = await plannerContext.newPage();
  await loginUi(planner, 'planner-a@werkbon.test');
  await planner.getByRole('link', { name: klant }).click();
  await planner.waitForURL(/\/bonnen\/[0-9a-f-]{36}(?:\?.*)?$/);
  await expect(planner.getByRole('button', { name: 'Goedkeuren' })).toBeVisible();
  await expect(planner.getByRole('button', { name: 'Factureren' })).toHaveCount(0);
  await expect(planner.getByRole('button', { name: 'Terugzetten naar concept' })).toBeVisible();

  await planner.getByRole('button', { name: 'Goedkeuren' }).click();
  await expect(planner.locator('.badge').first()).toHaveText('Goedgekeurd');
  await expect(planner.locator('.melding-ok')).toContainText('Werkbon goedgekeurd.');
  await expect(planner.getByRole('button', { name: 'Factureren' })).toBeVisible();

  const historie = planner.getByRole('table', { name: 'Historie van statuswijzigingen' });
  await expect(historie.locator('tbody tr')).toHaveCount(2);
  await expect(historie).toContainText('Mo Monteur (A)');
  await expect(historie).toContainText('Pia Planner (A)');
  await expect(historie).toContainText('Goedgekeurd');

  await planner.getByLabel('Reden voor terugzetten naar concept').fill('Uren kloppen niet.');
  await screenshot(planner, '10-planner-terugzetten-reden');
  await planner.getByRole('button', { name: 'Terugzetten naar concept' }).click();
  await expect(planner.locator('.badge').first()).toHaveText('Concept');
  await expect(planner.locator('.melding-ok')).toContainText('teruggezet naar concept');
  await expect(planner.getByRole('button', { name: 'Goedkeuren' })).toHaveCount(0);
  await expect(historie.locator('tbody tr')).toHaveCount(3);
  await expect(historie).toContainText('Uren kloppen niet.');
  await expect(historie).toContainText('Goedgekeurd');
  await screenshot(planner, '11-historie-overgangen');

  await page.reload();
  await expect(page.locator('.badge').first()).toHaveText('Concept');
  await expect(page.getByRole('heading', { name: 'Bon aanpassen' })).toBeVisible();
  await expect(page.getByLabel('Uren', { exact: true })).toHaveValue('2.5');
  await expect(page.getByLabel('Materiaal', { exact: true })).toHaveValue('2 meter kabel');
  await page.getByLabel('Uren', { exact: true }).fill('3.5');
  await page.getByLabel('Materiaal', { exact: true }).fill('Kabel + goot');
  await page.getByRole('button', { name: 'Wijzigingen opslaan' }).click();
  await expect(page.locator('.melding-ok')).toContainText('Wijzigingen zijn opgeslagen.');
  await expect(urenKaart).toContainText('3,5 uur');
  await expect(urenKaart).toContainText('Kabel + goot');

  await page.getByRole('button', { name: 'Inleveren bij planner' }).click();
  await expect(page.locator('.badge').first()).toHaveText('Ingediend');

  await planner.reload();
  await expect(planner.locator('.badge').first()).toHaveText('Ingediend');
  await planner.getByRole('button', { name: 'Goedkeuren' }).click();
  await expect(planner.locator('.badge').first()).toHaveText('Goedgekeurd');
  await planner.getByRole('button', { name: 'Factureren' }).click();
  await expect(planner.locator('.badge').first()).toHaveText('Gefactureerd');
  await expect(planner.locator('.melding-ok')).toContainText('Werkbon gefactureerd.');
  await expect(planner.getByRole('button', { name: 'Factureren' })).toHaveCount(0);
  await expect(planner.getByRole('button', { name: 'Terugzetten naar concept' })).toHaveCount(0);
  await expect(planner.getByText('Deze bon is gefactureerd en definitief.')).toBeVisible();
  await expect(historie.locator('tbody tr')).toHaveCount(6);
  await screenshot(planner, '12-gefactureerd-definitief');

  await page.reload();
  await expect(page.locator('.badge').first()).toHaveText('Gefactureerd');
  await expect(page.getByLabel('Uren', { exact: true })).toHaveCount(0);

  await plannerContext.close();
});

test('directe API: ongeldige overgangen, vergrendelde uren en onveranderlijke log', async () => {
  const monteur = await ingelogd('monteur-a@werkbon.test');
  const planner = await ingelogd('planner-a@werkbon.test');

  const { data: nieuwId, error: maakFout } = await monteur.rpc('maak_werkbon', {
    p_bedrijf_id: BEDRIJF_A,
    p_klant: `E2E API statusflow ${Date.now()}`,
    p_omschrijving: 'Directe API-test voor statusovergangen.',
  });
  expect(maakFout, 'monteur moet een concept kunnen aanmaken').toBeNull();
  expect(nieuwId, 'maak_werkbon moet een id teruggeven').toBeTruthy();
  const bonId = nieuwId as string;

  // Ongeldige overgang concept -> gefactureerd via directe API-aanroep.
  const { error: factureerConceptFout } = await planner.rpc('factureer_werkbon', { p_id: bonId });
  expect(factureerConceptFout?.code, 'concept -> gefactureerd moet met P0001 worden geweigerd').toBe('P0001');
  expect(factureerConceptFout?.message).toContain('ongeldige_status');
  const { data: naConcept } = await planner.from('werkbonnen').select('status').eq('id', bonId).single();
  expect((naConcept as { status: string }).status).toBe('concept');

  // uren en materiaal zijn bewerkbaar in concept.
  const { data: bewerkt, error: bewerkFout } = await monteur
    .from('werkbonnen')
    .update({ uren: 1.5, materiaal: 'Draad' })
    .eq('id', bonId)
    .select('id');
  expect(bewerkFout).toBeNull();
  expect(bewerkt).toHaveLength(1);

  const { error: dienFout } = await monteur.rpc('dien_werkbon_in', { p_id: bonId });
  expect(dienFout).toBeNull();

  // Na ingediend kan de monteur uren en materiaal niet meer wijzigen.
  const { data: naLevering, error: naLeveringFout } = await monteur
    .from('werkbonnen')
    .update({ uren: 9, materiaal: 'Gewijzigd' })
    .eq('id', bonId)
    .select('id');
  expect(naLeveringFout).toBeNull();
  expect(naLevering ?? []).toEqual([]);
  const { data: ongewijzigd } = await monteur
    .from('werkbonnen')
    .select('status, uren, materiaal')
    .eq('id', bonId)
    .single();
  const rij = ongewijzigd as { status: string; uren: number | string; materiaal: string };
  expect(rij.status).toBe('ingediend');
  expect(Number(rij.uren)).toBe(1.5);
  expect(rij.materiaal).toBe('Draad');

  // Terugzetten zonder reden wordt geweigerd; met reden lukt het en wordt het gelogd.
  const { error: zonderReden } = await planner.rpc('zet_werkbon_terug', { p_id: bonId, p_reden: '   ' });
  expect(zonderReden?.code).toBe('22023');
  expect(zonderReden?.message).toContain('reden_verplicht');

  const { error: terugFout } = await planner.rpc('zet_werkbon_terug', {
    p_id: bonId,
    p_reden: 'Aanvullen via API',
  });
  expect(terugFout).toBeNull();

  // Na terugzetten naar concept mag de monteur uren en materiaal weer wijzigen.
  const { data: naTerug, error: naTerugFout } = await monteur
    .from('werkbonnen')
    .update({ uren: 2, materiaal: 'Draad + klem' })
    .eq('id', bonId)
    .select('id');
  expect(naTerugFout).toBeNull();
  expect(naTerug).toHaveLength(1);

  const { data: logData, error: logFout } = await planner
    .from('werkbon_overgangen')
    .select('van, naar, door, reden')
    .eq('werkbon_id', bonId)
    .order('id', { ascending: true });
  expect(logFout).toBeNull();
  const log = logData as { van: string; naar: string; door: string; reden: string | null }[];
  expect(log.map((r) => `${r.van}->${r.naar}`)).toEqual(['concept->ingediend', 'ingediend->concept']);
  expect(log[1]).toMatchObject({
    van: 'ingediend',
    naar: 'concept',
    door: PLANNER_A,
    reden: 'Aanvullen via API',
  });

  // De log is via de API niet te wijzigen, verwijderen of aanvullen.
  const { error: insertFout } = await planner.from('werkbon_overgangen').insert({
    bedrijf_id: BEDRIJF_A,
    werkbon_id: bonId,
    van: 'concept',
    naar: 'ingediend',
    door: PLANNER_A,
  });
  expect(insertFout?.code).toBe('42501');
  const { error: updateFout } = await planner
    .from('werkbon_overgangen')
    .update({ reden: 'Aangepast' })
    .eq('werkbon_id', bonId);
  expect(updateFout?.code).toBe('42501');
  const { error: deleteFout } = await planner.from('werkbon_overgangen').delete().eq('werkbon_id', bonId);
  expect(deleteFout?.code).toBe('42501');

  const { data: logNa } = await planner
    .from('werkbon_overgangen')
    .select('van, naar, door, reden')
    .eq('werkbon_id', bonId)
    .order('id', { ascending: true });
  expect(logNa).toHaveLength(2);
  expect((logNa as { reden: string | null }[])[1].reden).toBe('Aanvullen via API');

  // Gefactureerd is eindstatus: daarna is terugzetten ook via de API verboden.
  expect((await monteur.rpc('dien_werkbon_in', { p_id: bonId })).error).toBeNull();
  expect(
    (await planner.rpc('beoordeel_werkbon', { p_id: bonId, p_goedkeuren: true, p_reden: null })).error,
  ).toBeNull();
  expect((await planner.rpc('factureer_werkbon', { p_id: bonId })).error).toBeNull();

  const { error: eindFout } = await planner.rpc('zet_werkbon_terug', { p_id: bonId, p_reden: 'Toch terug' });
  expect(eindFout?.code).toBe('P0001');
  expect(eindFout?.message).toContain('ongeldige_status');
  const { data: eind } = await planner.from('werkbonnen').select('status').eq('id', bonId).single();
  expect((eind as { status: string }).status).toBe('gefactureerd');
  const { data: eindLog } = await planner.from('werkbon_overgangen').select('id').eq('werkbon_id', bonId);
  expect(eindLog).toHaveLength(5);
});
