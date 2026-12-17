import type { APIContext, APIRoute } from 'astro';
import { extensieVoor, FOTO_BUCKET, type WerkbonFoto } from '../../../../lib/fotos';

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

interface BonContext {
  bedrijfId: string;
  bonId: string;
  user: { id: string };
  supabase: APIContext['locals']['supabase'];
}

async function laadBewerkbareBon(
  context: APIContext,
): Promise<{ ok: true; waarde: BonContext } | { ok: false; response: Response }> {
  const user = context.locals.user;
  const actief = context.locals.actiefBedrijf;
  const bonId = context.params.id;

  if (!user) return { ok: false, response: fout(401, 'niet_ingelogd') };
  if (!actief) return { ok: false, response: fout(403, 'niet_toegestaan') };
  if (!bonId) return { ok: false, response: fout(404, 'niet_gevonden') };

  const supabase = context.locals.supabase;
  const { data: bonData, error: bonFout } = await supabase
    .from('werkbonnen')
    .select('id, status, aangemaakt_door')
    .eq('id', bonId)
    .eq('bedrijf_id', actief.bedrijf_id)
    .maybeSingle();

  if (bonFout) return { ok: false, response: fout(500, 'laden_mislukt') };
  if (!bonData) return { ok: false, response: fout(404, 'niet_gevonden') };

  const bon = bonData as { id: string; status: string; aangemaakt_door: string };
  if (bon.aangemaakt_door !== user.id || !['concept', 'afgewezen'].includes(bon.status)) {
    return { ok: false, response: fout(403, 'niet_toegestaan') };
  }

  return {
    ok: true,
    waarde: { bedrijfId: actief.bedrijf_id, bonId, user: { id: user.id }, supabase },
  };
}

export const GET: APIRoute = async (context) => {
  const user = context.locals.user;
  const actief = context.locals.actiefBedrijf;
  const bonId = context.params.id;
  const fotoId = context.params.fotoId;

  if (!user) return fout(401, 'niet_ingelogd');
  if (!actief) return fout(403, 'niet_toegestaan');
  if (!bonId || !fotoId) return fout(404, 'niet_gevonden');

  const supabase = context.locals.supabase;
  const { data: fotoData, error: fotoFout } = await supabase
    .from('werkbon_fotos')
    .select('id, pad, content_type')
    .eq('id', fotoId)
    .eq('werkbon_id', bonId)
    .eq('bedrijf_id', actief.bedrijf_id)
    .maybeSingle();

  if (fotoFout) return fout(500, 'laden_mislukt');
  if (!fotoData) return fout(404, 'niet_gevonden');

  const foto = fotoData as Pick<WerkbonFoto, 'id' | 'pad' | 'content_type'>;
  const { data: blob, error: downloadFout } = await supabase.storage.from(FOTO_BUCKET).download(foto.pad);

  if (downloadFout || !blob) return fout(404, 'niet_gevonden');

  const bytes = await blob.arrayBuffer();
  return new Response(bytes, {
    status: 200,
    headers: {
      'content-type': foto.content_type,
      'content-length': String(bytes.byteLength),
      'cache-control': 'private, no-store',
      'x-content-type-options': 'nosniff',
      'content-disposition': `inline; filename="foto-${foto.id}.${extensieVoor(foto.content_type)}"`,
    },
  });
};

async function verwijderFoto(context: APIContext): Promise<Response> {
  const controle = await laadBewerkbareBon(context);
  if (!controle.ok) return controle.response;

  const { bedrijfId, bonId, supabase } = controle.waarde;
  const fotoId = context.params.fotoId;
  if (!fotoId) return fout(404, 'niet_gevonden');

  const { data: fotoData, error: fotoFout } = await supabase
    .from('werkbon_fotos')
    .select('id, pad')
    .eq('id', fotoId)
    .eq('werkbon_id', bonId)
    .eq('bedrijf_id', bedrijfId)
    .maybeSingle();

  if (fotoFout) return fout(500, 'laden_mislukt');
  if (!fotoData) return fout(404, 'niet_gevonden');

  const foto = fotoData as Pick<WerkbonFoto, 'id' | 'pad'>;

  // Eerst het bestand uit Storage, daarna de metadata. Zo blijft er geen bestand zonder rij achter.
  const { error: removeFout } = await supabase.storage.from(FOTO_BUCKET).remove([foto.pad]);
  if (removeFout) return fout(500, 'verwijderen_mislukt');

  const { error: rpcFout } = await supabase.rpc('verwijder_werkbon_foto', { p_foto_id: foto.id });
  if (rpcFout) {
    if (rpcFout.message.includes('niet_toegestaan')) return fout(403, 'niet_toegestaan');
    return fout(500, 'verwijderen_mislukt');
  }

  if (context.request.method === 'POST' && !wilJson(context.request)) {
    return context.redirect(`/bonnen/${bonId}?bericht=foto-verwijderd`, 303);
  }

  return new Response(null, { status: 204, headers: { 'cache-control': 'no-store' } });
}

export const DELETE: APIRoute = verwijderFoto;
export const POST: APIRoute = verwijderFoto;
