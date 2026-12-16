import { defineConfig } from '@playwright/test';
import { existsSync } from 'node:fs';
import { loadEnvFile } from 'node:process';

if (existsSync('.env')) loadEnvFile('.env');

// Bewust apart van de normale suite: deze test hoort rood te eindigen.
export default defineConfig({
  testDir: './tests/negatief',
  fullyParallel: false,
  workers: 1,
  timeout: 30_000,
  reporter: [['list']],
});
