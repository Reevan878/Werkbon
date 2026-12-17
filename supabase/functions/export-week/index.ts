// WerkBon: wekelijkse export van goedgekeurde bonnen.
// De service-role key leeft alleen in de secrets van deze functie.
// De functie controleert zelf het token, het bedrijf en de rol.

const SUPABASE_URL = Deno.env.get('SUPABASE_URL') ?? '';
const SERVICE_ROLE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function json(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' },
  });
}

function bearerToken(request: Request): string | null {
  const header = request.headers.get('authorization') ?? '';
  const match = /^Bearer\s+(.+)$/i.exec(header.trim());
  return match ? match[1] : null;
}

async function gebruikerVoorToken(token: string): Promise<{ id: string } | null> {
  const response = await fetch(`${SUPABASE_URL}/auth/v1/user`, {
    headers: { apikey: SERVICE_ROLE_KEY, Authorization: `Bearer ${token}` },
  });
  if (response.status !== 200) return null;
  const gebruiker = await response.json();
  return gebruiker && typeof gebruiker.id === 'string' ? { id: gebruiker.id } : null;
}

async function isActieveEigenaar(userId: string, bedrijfId: string): Promise<boolean> {
  const url = new URL(`${SUPABASE_URL}/rest/v1/lidmaatschappen`);
  url.searchParams.set('select', 'rol');
  url.searchParams.set('bedrijf_id', `eq.${bedrijfId}`);
  url.searchParams.set('user_id', `eq.${userId}`);
  url.searchParams.set('actief', 'eq.true');

  const response = await fetch(url, {
    headers: { apikey: SERVICE_ROLE_KEY, Authorization: `Bearer ${SERVICE_ROLE_KEY}` },
  });
  if (!response.ok) throw new Error(`lidmaatschap_query_faalde_${response.status}`);
  const rijen = await response.json();
  return Array.isArray(rijen) && rijen.some((rij) => rij.rol === 'eigenaar');
}

Deno.serve(async (request) => {
  if (request.method !== 'POST') return json(405, { fout: 'methode_niet_toegestaan' });

  try {
    if (!SUPABASE_URL || !SERVICE_ROLE_KEY) return json(500, { fout: 'configuratie_ontbreekt' });

    const token = bearerToken(request);
    if (!token) return json(401, { fout: 'niet_ingelogd' });

    const gebruiker = await gebruikerVoorToken(token);
    if (!gebruiker) return json(401, { fout: 'niet_ingelogd' });

    let body: { bedrijf_id?: unknown };
    try {
      body = await request.json();
    } catch {
      return json(400, { fout: 'ongeldige_aanvraag' });
    }
    const bedrijfId = body?.bedrijf_id;
    if (typeof bedrijfId !== 'string' || !UUID.test(bedrijfId)) {
      return json(400, { fout: 'ongeldige_aanvraag' });
    }

    if (!(await isActieveEigenaar(gebruiker.id, bedrijfId))) {
      return json(403, { fout: 'niet_toegestaan' });
    }

    const response = await fetch(`${SUPABASE_URL}/rest/v1/rpc/exporteer_week`, {
      method: 'POST',
      headers: {
        apikey: SERVICE_ROLE_KEY,
        Authorization: `Bearer ${SERVICE_ROLE_KEY}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ p_actor: gebruiker.id, p_bedrijf_id: bedrijfId }),
    });

    if (!response.ok) {
      const tekst = await response.text();
      if (response.status === 401 || response.status === 403 || tekst.includes('niet_toegestaan')) {
        return json(403, { fout: 'niet_toegestaan' });
      }
      console.error('exporteer_week_rpc_fout', response.status);
      return json(500, { fout: 'export_mislukt' });
    }

    const resultaat = await response.json();
    if (resultaat?.uitkomst === 'leeg') {
      return json(409, { fout: 'geen_bonnen' });
    }
    if (
      resultaat?.uitkomst !== 'geexporteerd' ||
      typeof resultaat.inhoud !== 'string' ||
      typeof resultaat.bestandsnaam !== 'string' ||
      !/^[a-z0-9._-]+$/i.test(resultaat.bestandsnaam)
    ) {
      console.error('exporteer_week_onverwacht_resultaat');
      return json(500, { fout: 'export_mislukt' });
    }

    return new Response(resultaat.inhoud, {
      status: 200,
      headers: {
        'content-type': 'text/csv; charset=utf-8',
        'content-disposition': `attachment; filename="${resultaat.bestandsnaam}"`,
        'cache-control': 'no-store',
      },
    });
  } catch (error) {
    console.error('exporteer_week_fout', error instanceof Error ? error.message : 'onbekend');
    return json(500, { fout: 'export_mislukt' });
  }
});
