import type { APIRoute } from 'astro';
import {
  detecteerFotoType,
  FOTO_BUCKET,
  MAX_FOTO_BYTES,
  type FotoReservering,
} from '../../../../lib/fotos';

function fout(status: number, code: string): Response {
  return new Response(JSON.stringify({ fout: code }), {
    status,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      'cache-control': 'no-store',
    },
  });
}

function wilJson(request: Request): boolean {
  return (request.headers.get('accept') ?? '').includes('application/json');
}

export const POST: APIRoute = async (context) => {
  const user = context.locals.user;
  const actief = context.locals.actiefBedrijf;
  const bonId = context.params.id;

  if (!user) return fout(401, 'niet_ingelogd');
  if (!actief) return fout(403, 'niet_toegestaan');
  if (!bonId) return fout(404, 'niet_gevonden');

  const supabase = context.locals.supabase;

  // Zelfde grens als de bonpagina: alleen de auteur van een bewerkbare bon in het gekozen bedrijf.
  const { data: bonData, error: bonFout } = await supabase
    .from('werkbonnen')
    .select('id, status, aangemaakt_door')
    .eq('id', bonId)
    .eq('bedrijf_id', actief.bedrijf_id)
    .maybeSingle();

  if (bonFout) return fout(500, 'laden_mislukt');
  if (!bonData) return fout(404, 'niet_gevonden');

  const bon = bonData as { id: string; status: string; aangemaakt_door: string };
  if (bon.aangemaakt_door !== user.id || !['concept', 'afgewezen'].includes(bon.status)) {
    return fout(403, 'niet_toegestaan');
  }

  // Weiger een veel te grote body al voordat de multipart-parser hem inleest.
  const lengteHeader = context.request.headers.get('content-length');
  const lengte = lengteHeader ? Number(lengteHeader) : NaN;
  if (Number.isFinite(lengte) && lengte > MAX_FOTO_BYTES + 256 * 1024) {
    return fout(413, 'bestand_te_groot');
  }

  let form: FormData;
  try {
    form = await context.request.formData();
  } catch {
    return fout(400, 'ongeldig_verzoek');
  }

  const bestand = form.get('foto');
  if (!bestand || typeof bestand === 'string' || typeof bestand.arrayBuffer !== 'function') {
    return fout(400, 'bestand_ontbreekt');
  }

  if (bestand.size > MAX_FOTO_BYTES) return fout(413, 'bestand_te_groot');

  const bytes = new Uint8Array(await bestand.arrayBuffer());
  if (bytes.byteLength === 0) return fout(400, 'bestand_ontbreekt');
  if (bytes.byteLength > MAX_FOTO_BYTES) return fout(413, 'bestand_te_groot');

  // Het type komt uit de bytes, niet uit de bestandsnaam of het Content-Type van de browser.
  const contentType = detecteerFotoType(bytes);
  if (!contentType) return fout(415, 'ongeldig_bestandstype');

  const { data: reserverData, error: reserverFout } = await supabase.rpc('maak_werkbon_foto', {
    p_werkbon_id: bonId,
    p_content_type: contentType,
    p_grootte: bytes.byteLength,
  });

  if (reserverFout) {
    if (reserverFout.message.includes('niet_toegestaan')) return fout(403, 'niet_toegestaan');
    if (reserverFout.message.includes('bestand_te_groot')) return fout(413, 'bestand_te_groot');
    if (reserverFout.message.includes('ongeldig_bestandstype')) return fout(415, 'ongeldig_bestandstype');
    return fout(500, 'upload_mislukt');
  }

  const reservering = (Array.isArray(reserverData) ? reserverData[0] : reserverData) as
    | FotoReservering
    | undefined;
  if (!reservering?.id || !reservering.pad) return fout(500, 'upload_mislukt');

  const { error: uploadFout } = await supabase.storage
    .from(FOTO_BUCKET)
    .upload(reservering.pad, bytes, { contentType, upsert: false });

  if (uploadFout) {
    // Geen achterblijvende metadata als het bestand niet in Storage komt.
    await supabase.rpc('verwijder_werkbon_foto', { p_foto_id: reservering.id });
    return fout(500, 'upload_mislukt');
  }

  if (wilJson(context.request)) {
    return new Response(JSON.stringify({ id: reservering.id }), {
      status: 201,
      headers: {
        'content-type': 'application/json; charset=utf-8',
        'cache-control': 'no-store',
      },
    });
  }

  return context.redirect(`/bonnen/${bonId}?bericht=foto-toegevoegd`, 303);
};
