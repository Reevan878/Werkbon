import { expect, test } from '@playwright/test';
import { createClient } from '@supabase/supabase-js';
import { randomUUID } from 'node:crypto';

/**
 * NEGATIEVE CONTROLE — DEZE TEST HOORT ROOD TE ZIJN.
 *
 * Dezelfde bon wordt twee keer verstuurd met hetzelfde client-id. De database
 * hoort precies één rij te bewaren. Daarna verwacht de test ten onrechte dat
 * er twee bonnen zijn; daarom faalt hij precies op die bewuste fout.
 */
test('NEGATIEVE CONTROLE (hoort te falen): twee keer versturen geeft geen tweede bon', async () => {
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

  const id = randomUUID();
  const klant = `Negatieve offlinecontrole ${Date.now()}`;
  const bedrijfId = '11111111-1111-4111-8111-111111111111';
  const omschrijving = 'Twee keer versturen met hetzelfde id.';

  const eerste = await monteur.rpc('maak_werkbon_met_id', {
    p_id: id,
    p_bedrijf_id: bedrijfId,
    p_klant: klant,
    p_omschrijving: omschrijving,
  });
  expect(eerste.error, 'eerste keer versturen moet slagen').toBeNull();
  expect(eerste.data).toBe(id);

  const tweede = await monteur.rpc('maak_werkbon_met_id', {
    p_id: id,
    p_bedrijf_id: bedrijfId,
    p_klant: klant,
    p_omschrijving: omschrijving,
  });
  expect(tweede.error, 'tweede keer versturen moet hetzelfde id teruggeven').toBeNull();
  expect(tweede.data).toBe(id);

  const { data, error } = await monteur.from('werkbonnen').select('id').eq('klant', klant);
  expect(error).toBeNull();
  expect((data ?? []).length, 'de database bewaart precies één bon').toBe(1);

  // En nu de bewuste fout: deze test verwacht ten onrechte dat er twee bonnen zijn.
  expect(
    (data ?? []).length,
    'BEWUSTE FOUT: de database bewaarde één bon; de tweede aanroep gaf hetzelfde id terug. Deze test hoort daarom rood te zijn.',
  ).toBe(2);
});
