import { expect, test } from '@playwright/test';
import { createClient } from '@supabase/supabase-js';

/**
 * NEGATIEVE CONTROLE — DEZE TEST HOORT ROOD TE ZIJN.
 *
 * De planner probeert de service-role-only export-RPC rechtstreeks via de API
 * aan te roepen. De database hoort dat met 42501 te weigeren en de bon op
 * goedgekeurd te laten. Daarna verwacht de test ten onrechte dat de bon toch
 * gefactureerd is; daarom faalt hij precies op die bewuste fout.
 */
test('NEGATIEVE CONTROLE (hoort te falen): planner roept de export-RPC rechtstreeks aan', async () => {
  const url = process.env.PUBLIC_SUPABASE_URL;
  const anonKey = process.env.PUBLIC_SUPABASE_ANON_KEY;
  expect(url, 'PUBLIC_SUPABASE_URL ontbreekt').toBeTruthy();
  expect(anonKey, 'PUBLIC_SUPABASE_ANON_KEY ontbreekt').toBeTruthy();

  const planner = createClient(url!, anonKey!, { auth: { persistSession: false } });
  const { error: loginFout } = await planner.auth.signInWithPassword({
    email: 'planner-a@werkbon.test',
    password: 'Werkbon!2026',
  });
  expect(loginFout, 'demo-account planner-a moet kunnen inloggen').toBeNull();

  const { data: gebruiker } = await planner.auth.getUser();
  const { data: bonId, error: maakFout } = await planner.rpc('maak_werkbon', {
    p_bedrijf_id: '11111111-1111-4111-8111-111111111111',
    p_klant: `Negatieve exportcontrole ${Date.now()}`,
    p_omschrijving: 'Alleen bedoeld om te bewijzen dat de export-RPC niet voor planners openstaat.',
  });
  expect(maakFout, 'planner moet een eigen conceptbon kunnen aanmaken').toBeNull();
  expect((await planner.rpc('dien_werkbon_in', { p_id: bonId })).error).toBeNull();
  expect(
    (await planner.rpc('beoordeel_werkbon', { p_id: bonId, p_goedkeuren: true, p_reden: null })).error,
  ).toBeNull();

  // Dit is de ongeoorloofde actie. Alleen service_role mag deze RPC uitvoeren.
  const { error: exportFout } = await planner.rpc('exporteer_week', {
    p_actor: gebruiker.user?.id,
    p_bedrijf_id: '11111111-1111-4111-8111-111111111111',
  });

  const { data: bon } = await planner.from('werkbonnen').select('status').eq('id', bonId).single();

  // Eerst bewijzen dat de weigering echt uit de database komt.
  expect(exportFout?.code, 'de database moet de directe RPC met 42501 weigeren').toBe('42501');
  expect((bon as { status: string } | null)?.status, 'de bon moet goedgekeurd zijn gebleven').toBe('goedgekeurd');

  // En nu de bewuste fout: deze test verwacht ten onrechte dat de export slaagde.
  expect(
    (bon as { status: string } | null)?.status,
    'BEWUSTE FOUT: de database weigerde de directe export-RPC (42501); de bon bleef goedgekeurd. Deze test hoort daarom rood te zijn.',
  ).toBe('gefactureerd');
});
