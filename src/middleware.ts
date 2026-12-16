import { defineMiddleware } from 'astro:middleware';
import { maakSupabase } from './lib/supabase';
import type { Lidmaatschap, Rol } from './lib/toegang';

const BEDRIJF_COOKIE = 'werkbon_bedrijf';
const ONVEILIGE_METHODEN = new Set(['POST', 'PUT', 'PATCH', 'DELETE']);

export const onRequest = defineMiddleware(async (context, next) => {
  if (ONVEILIGE_METHODEN.has(context.request.method) && context.request.headers.get('origin') !== context.url.origin) {
    return new Response('Cross-site verzoek geweigerd.', {
      status: 403,
      headers: { 'content-type': 'text/plain; charset=utf-8' },
    });
  }

  const supabase = maakSupabase(context.cookies, context.request.headers.get('cookie') ?? '');
  context.locals.supabase = supabase;
  context.locals.user = null;
  context.locals.profiel = null;
  context.locals.lidmaatschappen = [];
  context.locals.actiefBedrijf = null;

  const {
    data: { user },
  } = await supabase.auth.getUser();

  const isLogin = context.url.pathname === '/login';

  if (!user) {
    if (isLogin) return next();
    return context.redirect('/login', 303);
  }

  context.locals.user = user;

  const { data: profiel } = await supabase
    .from('profielen')
    .select('id, naam, email')
    .eq('id', user.id)
    .maybeSingle();
  context.locals.profiel = profiel;

  const { data: lidRows } = await supabase
    .from('lidmaatschappen')
    .select('bedrijf_id, rol, actief')
    .eq('user_id', user.id)
    .eq('actief', true);

  const rijen = (lidRows ?? []) as { bedrijf_id: string; rol: Rol }[];
  const bedrijfIds = rijen.map((r) => r.bedrijf_id);

  let bedrijfsnamen = new Map<string, string>();
  if (bedrijfIds.length > 0) {
    const { data: bedrijven } = await supabase.from('bedrijven').select('id, naam').in('id', bedrijfIds);
    bedrijfsnamen = new Map(((bedrijven ?? []) as { id: string; naam: string }[]).map((b) => [b.id, b.naam]));
  }

  const lidmaatschappen: Lidmaatschap[] = rijen
    .map((r) => ({
      bedrijf_id: r.bedrijf_id,
      rol: r.rol,
      bedrijf_naam: bedrijfsnamen.get(r.bedrijf_id) ?? 'Onbekend bedrijf',
    }))
    .sort((a, b) => a.bedrijf_naam.localeCompare(b.bedrijf_naam, 'nl'));

  context.locals.lidmaatschappen = lidmaatschappen;

  const gekozenId = context.cookies.get(BEDRIJF_COOKIE)?.value;
  const actief = lidmaatschappen.find((l) => l.bedrijf_id === gekozenId) ?? lidmaatschappen[0] ?? null;
  context.locals.actiefBedrijf = actief;

  if (actief && gekozenId !== actief.bedrijf_id) {
    context.cookies.set(BEDRIJF_COOKIE, actief.bedrijf_id, {
      path: '/',
      httpOnly: true,
      sameSite: 'lax',
      maxAge: 60 * 60 * 24 * 30,
    });
  }

  if (isLogin) return context.redirect('/bonnen', 303);

  return next();
});
