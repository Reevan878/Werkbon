import { expect, test } from '@playwright/test';
import { createClient } from '@supabase/supabase-js';

/**
 * NEGATIEVE CONTROLE — DEZE TEST HOORT ROOD TE ZIJN.
 *
 * De planner probeert een conceptbon via de directe API als gefactureerd te markeren.
 * De database hoort die overgang te weigeren. De test verwacht ten onrechte dat het lukt,
 * en faalt daardoor precies op de weigering. Hij staat in de aparte negatieve configuratie.
 */
test('NEGATIEVE CONTROLE (hoort te falen): planner factureert een concept via de API', async () => {
  const url = process.env.PUBLIC_SUPABASE_URL;
  const anonKey = process.env.PUBLIC_SUPABASE_ANON_KEY;
  expect(url, 'PUBLIC_SUPABASE_URL ontbreekt').toBeTruthy();
  expect(anonKey, 'PUBLIC_SUPABASE_ANON_KEY ontbreekt').toBeTruthy();

  const monteur = createClient(url!, anonKey!, { auth: { persistSession: false } });
  const planner = createClient(url!, anonKey!, { auth: { persistSession: false } });

  const { error: loginMonteurFout } = await monteur.auth.signInWithPassword({
    email: 'monteur-a@werkbon.test',
    password: 'Werkbon!2026',
  });
  expect(loginMonteurFout, 'demo-account monteur-a moet kunnen inloggen').toBeNull();

  const { error: loginPlannerFout } = await planner.auth.signInWithPassword({
    email: 'planner-a@werkbon.test',
    password: 'Werkbon!2026',
  });
  expect(loginPlannerFout, 'demo-account planner-a moet kunnen inloggen').toBeNull();

  const { data: nieuwId, error: maakFout } = await monteur.rpc('maak_werkbon', {
    p_bedrijf_id: '11111111-1111-4111-8111-111111111111',
    p_klant: `Negatieve controle status ${Date.now()}`,
    p_omschrijving: 'Alleen bedoeld om te bewijzen dat concept -> gefactureerd wordt geweigerd.',
  });
  expect(maakFout, 'monteur moet een concept kunnen aanmaken').toBeNull();

  // Dit is de ongeoorloofde overgang. Hij hoort te worden geweigerd.
  const { error: factureerFout } = await planner.rpc('factureer_werkbon', { p_id: nieuwId });

  const { data: bon } = await planner.from('werkbonnen').select('status').eq('id', nieuwId).single();

  // Eerst bewijzen dat de weigering echt uit de database komt.
  expect(factureerFout?.code, 'de database moet de overgang met P0001 weigeren').toBe('P0001');
  expect(factureerFout?.message, 'de weigering moet ongeldige_status zijn').toContain('ongeldige_status');
  expect((bon as { status: string } | null)?.status, 'de bon moet concept zijn gebleven').toBe('concept');

  // En nu de bewuste fout: deze test verwacht ten onrechte dat de overgang slaagde.
  expect(
    (bon as { status: string } | null)?.status,
    'BEWUSTE FOUT: de database weigerde concept -> gefactureerd (ongeldige_status); de bon bleef concept. Deze test hoort daarom rood te zijn.',
  ).toBe('gefactureerd');
});
