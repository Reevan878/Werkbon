import { defineConfig } from 'astro/config';
import node from '@astrojs/node';

function blokkeerRuweBron() {
  return {
    name: 'blokkeer-ruwe-bron',
    apply: 'serve',
    configureServer(server) {
      server.middlewares.use((req, res, next) => {
        const url = new URL(req.url ?? '/', 'http://127.0.0.1');
        if (url.searchParams.has('raw')) {
          res.statusCode = 404;
          res.setHeader('content-type', 'text/plain; charset=utf-8');
          res.end('Niet gevonden');
          return;
        }
        next();
      });
    },
  };
}

export default defineConfig({
  output: 'server',
  adapter: node({ mode: 'standalone' }),
  security: {
    checkOrigin: true,
  },
  devToolbar: { enabled: false },
  vite: {
    plugins: [blokkeerRuweBron()],
  },
});
