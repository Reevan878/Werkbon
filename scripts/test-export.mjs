#!/usr/bin/env node
import { spawn } from 'node:child_process';
import { existsSync } from 'node:fs';
import { loadEnvFile } from 'node:process';

if (existsSync('.env')) loadEnvFile('.env');

const basisUrl = process.env.PUBLIC_SUPABASE_URL ?? 'http://127.0.0.1:56321';
const functieUrl = `${basisUrl}/functions/v1/export-week`;

async function functieBereikbaar() {
  try {
    const response = await fetch(functieUrl, { method: 'GET' });
    return response.status !== 404 && response.status < 500;
  } catch {
    return false;
  }
}

let functieServer = null;

async function stopServer() {
  if (!functieServer || functieServer.exitCode !== null) return;
  functieServer.kill('SIGINT');
  await new Promise((resolve) => {
    const timer = setTimeout(() => {
      functieServer.kill('SIGKILL');
      resolve();
    }, 5000);
    functieServer.once('exit', () => {
      clearTimeout(timer);
      resolve();
    });
  });
}

if (!(await functieBereikbaar())) {
  functieServer = spawn('npx', ['supabase', 'functions', 'serve', 'export-week'], {
    stdio: ['ignore', 'pipe', 'pipe'],
    env: process.env,
  });
  functieServer.stdout.on('data', (data) => process.stdout.write(`[functions] ${data}`));
  functieServer.stderr.on('data', (data) => process.stderr.write(`[functions] ${data}`));

  const deadline = Date.now() + 60_000;
  while (Date.now() < deadline && !(await functieBereikbaar())) {
    if (functieServer.exitCode !== null) {
      console.error('supabase functions serve stopte voortijdig.');
      process.exit(1);
    }
    await new Promise((resolve) => setTimeout(resolve, 500));
  }
  if (!(await functieBereikbaar())) {
    console.error('De export-functie werd niet bereikbaar binnen 60 seconden.');
    await stopServer();
    process.exit(1);
  }
}

async function voerUit(commando, argumenten) {
  const proces = spawn(commando, argumenten, { stdio: 'inherit', env: process.env });
  return new Promise((resolve) => proces.once('exit', (code) => resolve(code ?? 1)));
}

const apiCode = await voerUit(process.execPath, ['--test', 'tests/export/export-week.test.mjs']);
let exitCode = apiCode;
if (apiCode === 0) {
  exitCode = await voerUit('npx', ['--no-install', 'playwright', 'test', '--config=playwright.export.config.ts']);
}
await stopServer();
process.exit(exitCode);
