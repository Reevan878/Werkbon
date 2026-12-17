import { test, expect } from '@playwright/test';
import path from 'node:path';

test('dev-server geeft geen ruwe broncode via ?raw', async ({ request }) => {
  const bron = path.resolve('src/pages/team.astro').replaceAll('\\', '/');
  const paden = ['/src/pages/team.astro?raw', `/@fs${bron}?raw`];

  for (const pad of paden) {
    const response = await request.get(pad);
    expect(response.status(), pad).toBe(404);
    expect(await response.text(), pad).not.toContain('import AppLayout');
  }
});
