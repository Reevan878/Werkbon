import type { APIRoute } from 'astro';

function fout(status: number, code: string): Response {
  return new Response(JSON.stringify({ fout: code }), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' },
  });
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export const POST: APIRoute = async ({ request, locals }) => {
  const actief = locals.actiefBedrijf;
  if (!actief || !locals.user) return fout(401, 'niet_ingelogd');

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return fout(400, 'ongeldige_invoer');
  }

  const gegevens = (body ?? {}) as Record<string, unknown>;
  const id = typeof gegevens.id === 'string' ? gegevens.id.trim() : '';
  const bedrijfId = typeof gegevens.bedrijf_id === 'string' ? gegevens.bedrijf_id : '';
  const klant = typeof gegevens.klant === 'string' ? gegevens.klant.trim() : '';
  const omschrijving = typeof gegevens.omschrijving === 'string' ? gegevens.omschrijving : '';

  if (!UUID.test(id)) return fout(400, 'ongeldige_invoer');
  if (bedrijfId !== actief.bedrijf_id) return fout(403, 'niet_toegestaan');
  if (!klant) return fout(400, 'klant_verplicht');
  if (klant.length > 160) return fout(400, 'klant_te_lang');
  if (omschrijving.length > 4000) return fout(400, 'omschrijving_te_lang');

  const { data, error } = await locals.supabase.rpc('maak_werkbon_met_id', {
    p_id: id,
    p_bedrijf_id: bedrijfId,
    p_klant: klant,
    p_omschrijving: omschrijving,
  });

  if (error) {
    if (error.code === '23505') return fout(409, 'id_already_used');
    if (error.code === '42501') return fout(403, 'niet_toegestaan');
    if (error.code === '22023') return fout(400, 'ongeldige_invoer');
    return fout(500, 'aanmaken_mislukt');
  }

  return new Response(JSON.stringify({ id: data }), {
    status: 200,
    headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' },
  });
};
