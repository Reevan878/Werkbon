import type { APIRoute } from 'astro';

export const POST: APIRoute = async ({ request, cookies, locals, redirect }) => {
  const form = await request.formData();
  const bedrijfId = String(form.get('bedrijf_id') ?? '');
  const geldig = locals.lidmaatschappen.some((lid) => lid.bedrijf_id === bedrijfId);

  if (geldig) {
    cookies.set('werkbon_bedrijf', bedrijfId, {
      path: '/',
      httpOnly: true,
      sameSite: 'lax',
      maxAge: 60 * 60 * 24 * 30,
    });
  }

  return redirect('/bonnen', 303);
};
