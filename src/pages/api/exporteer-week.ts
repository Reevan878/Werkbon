import type { APIRoute } from 'astro';

function fout(status: number, code: string): Response {
  return new Response(JSON.stringify({ fout: code }), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' },
  });
}

export const POST: APIRoute = async ({ locals }) => {
  const actief = locals.actiefBedrijf;
  if (!actief || actief.rol !== 'eigenaar') return fout(403, 'niet_toegestaan');

  const url = import.meta.env.PUBLIC_SUPABASE_URL;
  const anonKey = import.meta.env.PUBLIC_SUPABASE_ANON_KEY;
  if (!url || !anonKey) return fout(500, 'configuratie_ontbreekt');

  const {
    data: { session },
  } = await locals.supabase.auth.getSession();
  if (!session?.access_token) return fout(401, 'niet_ingelogd');

  try {
    const response = await fetch(`${url}/functions/v1/export-week`, {
      method: 'POST',
      headers: {
        apikey: anonKey,
        Authorization: `Bearer ${session.access_token}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ bedrijf_id: actief.bedrijf_id }),
    });

    if (response.status === 200) {
      return new Response(response.body, {
        status: 200,
        headers: {
          'content-type': response.headers.get('content-type') ?? 'text/csv; charset=utf-8',
          'content-disposition':
            response.headers.get('content-disposition') ?? 'attachment; filename="werkbonnen-week.csv"',
          'cache-control': 'no-store',
        },
      });
    }
    if (response.status === 403) return fout(403, 'niet_toegestaan');
    if (response.status === 409) return fout(409, 'geen_bonnen');
    if (response.status === 401) return fout(401, 'niet_ingelogd');
    return fout(502, 'export_mislukt');
  } catch {
    return fout(502, 'export_mislukt');
  }
};
