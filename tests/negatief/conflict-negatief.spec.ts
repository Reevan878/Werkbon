import { expect, test } from '@playwright/test';
import { createClient } from '@supabase/supabase-js';

/**
 * NEGATIEVE CONTROLE — DEZE TEST HOORT ROOD TE ZIJN.
 *
 * Een oude appversie probeert een al ingediende bon te overschrijven met
 * hetzelfde versienummer. De database hoort dat als conflict te weigeren.
 * Daarna verwacht de test ten onrechte dat de oude tekst toch is opgeslagen;
 * daarom faalt hij precies op die bewuste fout.
 */
test('NEGATIEVE CONTROLE (hoort te falen): een oude app overschrijft geen ingediende bon', async () => {
  const url = process.env.PUBLIC_SUPABASE_URL;
  const anonKey = process.env.PUBLIC_SUPABASE_ANON_KEY;
  expect(url, 'PUBLIC_SUPABASE_URL ontbreekt').toBeTruthy();
  expect(anonKey, 'PUBLIC_SUPABASE_ANON_KEY ontbreekt').toBeTruthy();

  const monteur = createClient(url!, anonKey!, { auth: { persistSession: false } });
  const { error: loginFout } = await monteur.auth.signInWithPassword({
    email: 'monteur-a@werkbon.test',
    password: 'Werkbon!2026',
  });
  expect(loginFout, 'demo-account monteur-a moet kunnen inloggen').toBeNull();

  const { data: id, error: maakFout } = await monteur.rpc('maak_werkbon', {
    p_bedrijf_id: '11111111-1111-4111-8111-111111111111',
    p_klant: `Negatieve conflictcontrole ${Date.now()}`,
    p_omschrijving: 'Oorspronkelijke omschrijving op de server.',
  });
  expect(maakFout, 'concept aanmaken moet slagen').toBeNull();

  const { error: indienFout } = await monteur.rpc('dien_werkbon_in', { p_id: id });
  expect(indienFout, 'inleveren moet slagen').toBeNull();

  // Dit is de oude app: de nieuwste versie (2) wordt meegestuurd, maar de bon is ingediend.
  const { error: overschrijfFout } = await monteur.rpc('bewaar_werkbon', {
    p_id: id,
    p_versie: 2,
    p_klant: 'Oude appklant',
    p_omschrijving: 'Overschreven door oude app.',
    p_uren: 8,
    p_materiaal: 'Oud materiaal',
  });

  const { data: bon } = await monteur
    .from('werkbonnen')
    .select('status, omschrijving, versie')
    .eq('id', id)
    .single();
  const stand = bon as { status: string; omschrijving: string; versie: number } | null;

  // Eerst bewijzen dat de weigering echt uit de database komt.
  expect(overschrijfFout?.code, 'de database moet de opslag met P0001 weigeren').toBe('P0001');
  expect(overschrijfFout?.message, 'de database moet het als conflict melden').toContain('conflict');
  expect(stand?.status, 'de bon moet ingediend blijven').toBe('ingediend');
  expect(stand?.omschrijving, 'de oorspronkelijke omschrijving moet blijven staan').toBe(
    'Oorspronkelijke omschrijving op de server.',
  );
  expect(stand?.versie, 'de versie mag niet zijn verhoogd').toBe(2);

  // En nu de bewuste fout: deze test verwacht ten onrechte dat de oude app toch overschreef.
  expect(
    stand?.omschrijving,
    'BEWUSTE FOUT: de database weigerde de opslag als conflict; de ingediende bon is niet overschreven. Deze test hoort daarom rood te zijn.',
  ).toBe('Overschreven door oude app.');
});
