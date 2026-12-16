import { expect, test } from '@playwright/test';
import { createClient } from '@supabase/supabase-js';

/**
 * NEGATIEVE CONTROLE — DEZE TEST HOORT ROOD TE ZIJN.
 *
 * De test doet alsof een monteur zijn eigen ingediende bon goedkeurt via de API.
 * De database hoort die poging te weigeren. De test verwacht ten onrechte dat het lukt,
 * en faalt daardoor precies op de weigering. Hij staat in een eigen configuratie en wordt
 * nooit overgeslagen; de normale suite draait zonder deze test groen.
 */
test('NEGATIEVE CONTROLE (hoort te falen): monteur keurt eigen bon goed via de API', async () => {
  const url = process.env.PUBLIC_SUPABASE_URL;
  const anonKey = process.env.PUBLIC_SUPABASE_ANON_KEY;
  expect(url, 'PUBLIC_SUPABASE_URL ontbreekt').toBeTruthy();
  expect(anonKey, 'PUBLIC_SUPABASE_ANON_KEY ontbreekt').toBeTruthy();

  const supabase = createClient(url!, anonKey!, { auth: { persistSession: false } });
  const { error: loginFout } = await supabase.auth.signInWithPassword({
    email: 'monteur-a@werkbon.test',
    password: 'Werkbon!2026',
  });
  expect(loginFout, 'demo-account monteur-a moet kunnen inloggen').toBeNull();

  const { data: nieuwId, error: maakFout } = await supabase.rpc('maak_werkbon', {
    p_bedrijf_id: '11111111-1111-4111-8111-111111111111',
    p_klant: `Negatieve controle ${Date.now()}`,
    p_omschrijving: 'Alleen bedoeld om te bewijzen dat goedkeuren wordt geweigerd.',
  });
  expect(maakFout, 'monteur moet een concept kunnen aanmaken').toBeNull();

  const { error: dienFout } = await supabase.rpc('dien_werkbon_in', { p_id: nieuwId });
  expect(dienFout, 'monteur moet de bon kunnen inleveren').toBeNull();

  // Dit is de ongeoorloofde actie. Hij hoort te worden geweigerd.
  const { error: beoordeelFout } = await supabase.rpc('beoordeel_werkbon', {
    p_id: nieuwId,
    p_goedkeuren: true,
    p_reden: null,
  });

  const { data: bon } = await supabase.from('werkbonnen').select('status').eq('id', nieuwId).single();

  // Eerst bewijzen dat de weigering echt uit de database komt (niet uit een kapotte testomgeving).
  expect(beoordeelFout?.code, 'de database moet de goedkeuring met 42501 weigeren').toBe('42501');
  expect(beoordeelFout?.message, 'de weigering moet niet_toegestaan zijn').toBe('niet_toegestaan');
  expect(bon?.status, 'de bon moet ingediend zijn gebleven').toBe('ingediend');

  // En nu de bewuste fout: deze test verwacht ten onrechte dat de ongeoorloofde goedkeuring slaagde.
  expect(
    bon?.status,
    'BEWUSTE FOUT: de database weigerde de goedkeuring (niet_toegestaan); de bon bleef ingediend. Deze test hoort daarom rood te zijn.',
  ).toBe('goedgekeurd');
});
