import { expect, test } from '@playwright/test';
import { createClient } from '@supabase/supabase-js';

const PNG_1X1 = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  'base64',
);

/**
 * NEGATIEVE CONTROLE — DEZE TEST HOORT ROOD TE ZIJN.
 *
 * Planner B probeert de foto van monteur A via het exacte Storage-pad te openen.
 * Storage-RLS hoort dat te weigeren. De test controleert eerst die weigering en
 * verwacht daarna ten onrechte dat B de bytes toch krijgt; daarom faalt hij precies
 * op die expres foute verwachting.
 */
test('NEGATIEVE CONTROLE (hoort te falen): planner B opent de foto van monteur A via het exacte pad', async () => {
  const url = process.env.PUBLIC_SUPABASE_URL;
  const anonKey = process.env.PUBLIC_SUPABASE_ANON_KEY;
  expect(url, 'PUBLIC_SUPABASE_URL ontbreekt').toBeTruthy();
  expect(anonKey, 'PUBLIC_SUPABASE_ANON_KEY ontbreekt').toBeTruthy();

  const a = createClient(url!, anonKey!, { auth: { persistSession: false } });
  const b = createClient(url!, anonKey!, { auth: { persistSession: false } });

  const { error: aLogin } = await a.auth.signInWithPassword({
    email: 'monteur-a@werkbon.test',
    password: 'Werkbon!2026',
  });
  expect(aLogin, 'demo-account monteur-a moet kunnen inloggen').toBeNull();

  const { error: bLogin } = await b.auth.signInWithPassword({
    email: 'planner-b@werkbon.test',
    password: 'Werkbon!2026',
  });
  expect(bLogin, 'demo-account planner-b moet kunnen inloggen').toBeNull();

  const { data: bonId, error: bonFout } = await a.rpc('maak_werkbon', {
    p_bedrijf_id: '11111111-1111-4111-8111-111111111111',
    p_klant: `Negatieve fotocontrole ${Date.now()}`,
    p_omschrijving: 'Alleen bedoeld om te bewijzen dat B de foto niet kan openen.',
  });
  expect(bonFout, 'monteur A moet een conceptbon kunnen aanmaken').toBeNull();

  const { data: reservering, error: reserveerFout } = await a.rpc('maak_werkbon_foto', {
    p_werkbon_id: bonId,
    p_content_type: 'image/png',
    p_grootte: PNG_1X1.length,
  });
  expect(reserveerFout, 'monteur A moet een foto mogen reserveren').toBeNull();
  const foto = (Array.isArray(reservering) ? reservering[0] : reservering) as { id: string; pad: string };
  expect(foto?.pad, 'de reservering moet een pad teruggeven').toBeTruthy();

  const { error: uploadFout } = await a.storage.from('werkbon-fotos').upload(foto.pad, PNG_1X1, {
    contentType: 'image/png',
    upsert: false,
  });
  expect(uploadFout, 'monteur A moet de eigen foto kunnen uploaden').toBeNull();

  // Dit is de ongeoorloofde actie. Storage-RLS hoort hem te weigeren.
  const { data, error } = await b.storage.from('werkbon-fotos').download(foto.pad);

  // Eerst bewijzen dat de weigering echt uit Storage komt.
  expect(error, 'Storage-RLS moet de download van B met een fout weigeren').not.toBeNull();
  expect(data, 'B krijgt geen bytes van de foto van A').toBeNull();

  // Opruimen zodat de negatieve controle geen testdata achterlaat.
  const { error: removeFout } = await a.storage.from('werkbon-fotos').remove([foto.pad]);
  expect(removeFout, 'opruimen van het testbestand moet lukken').toBeNull();
  const { error: verwijderFout } = await a.rpc('verwijder_werkbon_foto', { p_foto_id: foto.id });
  expect(verwijderFout, 'opruimen van de testmetadata moet lukken').toBeNull();

  // En nu de bewuste fout: deze test verwacht ten onrechte dat B de foto toch kreeg.
  expect(
    data,
    'BEWUSTE FOUT: Storage-RLS weigerde de download van B (Object not found); B kreeg geen bytes. Deze test hoort daarom rood te zijn.',
  ).not.toBeNull();
});
