const CACHE_NAAM = 'werkbon-offline-v1';
const SHELL = '/offline';

self.addEventListener('install', (event) => {
  event.waitUntil(
    (async () => {
      const cache = await caches.open(CACHE_NAAM);
      try {
        const response = await fetch(SHELL, { credentials: 'same-origin', cache: 'no-store' });
        if (response.ok) await cache.put(SHELL, response);
      } catch {
        // Geen verbinding bij installatie: de volgende registratie probeert het opnieuw.
      }
      await self.skipWaiting();
    })(),
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    (async () => {
      const sleutels = await caches.keys();
      await Promise.all(
        sleutels
          .filter((sleutel) => sleutel.startsWith('werkbon-offline-') && sleutel !== CACHE_NAAM)
          .map((sleutel) => caches.delete(sleutel)),
      );
      await self.clients.claim();
    })(),
  );
});

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.method !== 'GET') return;

  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;
  if (request.mode !== 'navigate') return;

  event.respondWith(
    (async () => {
      try {
        return await fetch(request);
      } catch {
        const cache = await caches.open(CACHE_NAAM);
        const shell = await cache.match(SHELL);
        if (shell) return shell;
        return new Response('Geen verbinding en de offline-pagina is nog niet opgeslagen.', {
          status: 503,
          headers: { 'content-type': 'text/plain; charset=utf-8' },
        });
      }
    })(),
  );
});
