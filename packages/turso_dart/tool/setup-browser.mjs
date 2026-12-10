#!/usr/bin/env node
import { cp, mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';

const toolDir = dirname(fileURLToPath(import.meta.url));
const vendorDir = join(toolDir, 'browser-vendor');
const output = process.argv[2];

if (!output || process.argv.length !== 3) {
  console.error('Usage: node tool/setup-browser.mjs <output-directory>');
  process.exit(2);
}

const target = resolve(output);
// Also works from a read-only package cache: only write the requested assets
// to the caller's app, never node_modules into their Dart package.
const temp = await mkdtemp(join(tmpdir(), 'turso-browser-'));
try {
  for (const file of ['package.json', 'package-lock.json']) {
    await cp(join(vendorDir, file), join(temp, file));
  }
  const install = spawnSync('npm', ['ci', '--ignore-scripts', '--no-audit', '--no-fund'], {
    cwd: temp, stdio: 'inherit', shell: process.platform === 'win32',
  });
  if (install.error) throw install.error;
  if (install.status !== 0) throw new Error(`npm ci exited with status ${install.status}`);

  const modules = join(temp, 'node_modules');
  await mkdir(target, { recursive: true });
  await cp(join(modules, '@tursodatabase/database-wasm/bundle/main.es.js'), join(target, 'main.es.js'));
  // Keep the upstream license (absent from the npm tarball) and notices
  // supplied with its JS runtime dependencies alongside the bundle.
  await cp(join(toolDir, 'licenses/TURSO-MIT-LICENSE.txt'), join(target, 'TURSO-MIT-LICENSE.txt'));
  const lock = JSON.parse(await readFile(join(temp, 'package-lock.json'), 'utf8'));
  for (const path of Object.keys(lock.packages).filter(path => path.startsWith('node_modules/'))) {
    for (const file of ['LICENSE', 'LICENSE.txt', 'CopyrightNotice.txt']) {
      const dest = join(target, 'licenses', path.slice('node_modules/'.length));
      try {
        const text = await readFile(join(temp, path, file));
        await mkdir(dest, { recursive: true });
        await writeFile(join(dest, file), text);
      } catch (e) {
        if (e.code !== 'ENOENT') throw e;
      }
    }
  }
} finally {
  await rm(temp, { recursive: true, force: true });
}
console.log(`Installed @tursodatabase/database-wasm@0.8.4 at ${target}`);
