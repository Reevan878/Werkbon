import { expect, test, type Page } from '@playwright/test';
import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { mkdirSync } from 'node:fs';

const WACHTWOORD = 'Werkbon!2026';
const BEDRIJF_B = '22222222-2222-4222-8222-222222222222';
const EIGENAAR_A = 'aaaaaaaa-0000-4000-8000-000000000003';
const TABELLEN = ['bedrijven', 'profielen', 'lidmaatschappen', 'werkbonnen'] as const;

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

test('niet ingelogd krijgt via de API op elke tabel 0 rijen', async () => {
  const anon = supabaseClient();

  for (const tabel of TABELLEN) {
    const { data, error } = await anon.from(tabel).select('*');
    expect(error, `${tabel}: een anonieme select mag niet falen`).toBeNull();
    expect(data, `${tabel}: een anonieme select geeft 0 rijen`).toEqual([]);
  }
});

test('A kan een bon van B niet lezen, maken, wijzigen of verwijderen via de API', async () => {
  const b = await ingelogd('planner-b@werkbon.test');
  const { data: bData, error: bFout } = await b
    .from('werkbonnen')
    .select('id, klant')
    .eq('bedrijf_id', BEDRIJF_B)
    .order('klant')
    .limit(1)
    .single();
  expect(bFout, 'planner B moet een eigen bon kunnen lezen').toBeNull();
  expect(bData, 'er moet een seedbon van B bestaan').not.toBeNull();
  const bon = bData as { id: string; klant: string };

  const a = await ingelogd('eigenaar-a@werkbon.test');

  // Lezen
  const { data: gelezen, error: leesFout } = await a
    .from('werkbonnen')
    .select('id')
    .eq('id', bon.id);
  expect(leesFout).toBeNull();
  expect(gelezen).toEqual([]);

  // Maken met het bedrijf_id van B
  const { error: maakFout } = await a.rpc('maak_werkbon', {
    p_bedrijf_id: BEDRIJF_B,
    p_klant: 'Cross-tenant via API',
    p_omschrijving: '',
  });
  expect(maakFout?.code).toBe('42501');
  expect(maakFout?.message).toContain('niet_toegestaan');

  // Direct invoegen in B
  const { error: invoegFout } = await a.from('werkbonnen').insert({
    bedrijf_id: BEDRIJF_B,
    klant: 'Cross-tenant invoegen',
    omschrijving: '',
    aangemaakt_door: EIGENAAR_A,
  });
  expect(invoegFout?.code).toBe('42501');

  // Wijzigen
  const { data: gewijzigd, error: wijzigFout } = await a
    .from('werkbonnen')
    .update({ klant: 'Gekaapt door A' })
    .eq('id', bon.id)
    .select('id');
  expect(wijzigFout).toBeNull();
  expect(gewijzigd ?? []).toEqual([]);

  // Verwijderen
  const { error: verwijderFout } = await a
    .from('werkbonnen')
    .delete()
    .eq('id', bon.id);
  expect(verwijderFout?.code).toBe('42501');

  // B is aantoonbaar ongewijzigd gebleven.
  const { data: na, error: naFout } = await b
    .from('werkbonnen')
    .select('klant')
    .eq('id', bon.id)
    .single();
  expect(naFout).toBeNull();
  expect((na as { klant: string } | null)?.klant).toBe(bon.klant);
});

test('A krijgt via de UI geen bon van B te zien', async ({ page, browser }) => {
  const bContext = await browser.newContext();
  const bPage = await bContext.newPage();
  await loginUi(bPage, 'planner-b@werkbon.test');
  await bPage.getByRole('link', { name: /Hotel Zeezicht/ }).first().click();
  await bPage.waitForURL(/\/bonnen\/[0-9a-f-]{36}$/);
  const bonPad = new URL(bPage.url()).pathname;
  await bContext.close();

  await loginUi(page, 'eigenaar-a@werkbon.test');
  const response = await page.goto(bonPad);
  expect(response?.status()).toBe(404);
  await expect(page.getByText('Werkbon niet gevonden')).toBeVisible();
  await expect(page.getByText(/Hotel Zeezicht/)).toHaveCount(0);

  mkdirSync('docs/bewijs', { recursive: true });
  await page.screenshot({ path: 'docs/bewijs/08-geen-toegang-tot-bon-b.png', fullPage: true });
});
