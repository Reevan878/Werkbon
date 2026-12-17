import { createServerClient, parseCookieHeader } from '@supabase/ssr';
import type { AstroCookies } from 'astro';

export function maakSupabase(cookies: AstroCookies, cookieHeader: string) {
  const url = import.meta.env.PUBLIC_SUPABASE_URL;
  const key = import.meta.env.PUBLIC_SUPABASE_ANON_KEY;

  if (!url || !key) {
    throw new Error('PUBLIC_SUPABASE_URL en PUBLIC_SUPABASE_ANON_KEY zijn verplicht.');
  }

  return createServerClient(url, key, {
    cookieOptions: { httpOnly: true },
    cookies: {
      getAll() {
        return parseCookieHeader(cookieHeader).flatMap(({ name, value }) =>
          value === undefined ? [] : [{ name, value }],
        );
      },
      setAll(cookiesToSet) {
        for (const { name, value, options } of cookiesToSet) {
          cookies.set(name, value, options as Parameters<AstroCookies['set']>[2]);
        }
      },
    },
  });
}
