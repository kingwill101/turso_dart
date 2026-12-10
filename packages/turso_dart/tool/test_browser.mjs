#!/usr/bin/env node
// CHROME_EXECUTABLE for package:test. Its static server doesn't send COOP/COEP.
// Add those headers on the test origin only; keep Chromium's security model.
import { spawn } from 'node:child_process';
import { readFileSync } from 'node:fs';
import http from 'node:http';
import net from 'node:net';

const args = process.argv.slice(2);
const chrome = process.env.TURSO_CHROME;
if (!chrome) throw new Error('Set TURSO_CHROME to your Chromium executable.');

// package:test 1.32 passes a local redirect.html containing the manager URL.
const redirect = args.find(arg => arg.endsWith('/redirect.html'));
const literal = redirect && readFileSync(redirect, 'utf8').match(/location = (".*?")<\/script>/)?.[1];
const origin = new URL(literal ? JSON.parse(literal) : args.find(arg => arg.startsWith('http://')));
if (origin.protocol !== 'http:' || !['localhost', '127.0.0.1', '[::1]'].includes(origin.hostname) || !origin.port) {
  throw new Error('Expected a loopback package:test manager URL.');
}
const hostname = origin.hostname.replace(/^\[|\]$/g, '');
const proxy = http.createServer((req, res) => {
  const url = new URL(req.url, origin);
  if (url.origin !== origin.origin || req.headers.host !== origin.host) {
    res.writeHead(403).end();
    return;
  }
  const upstream = http.request({
    hostname, port: origin.port, path: url.pathname + url.search,
    method: req.method, headers: req.headers,
  }, response => {
    res.writeHead(response.statusCode, {
      ...response.headers,
      'cross-origin-opener-policy': 'same-origin',
      'cross-origin-embedder-policy': 'require-corp',
    });
    response.pipe(res);
  });
  upstream.on('error', () => res.destroy());
  req.pipe(upstream);
});
// Chrome can cancel an HTTP connection (including a rejected background
// CONNECT) before the response is written. That must not crash the launcher.
proxy.on('connection', socket => socket.on('error', () => socket.destroy()));

// Chrome tunnels the manager's WebSocket. Never forward to arbitrary hosts.
proxy.on('connect', (req, client, head) => {
  if (req.url !== origin.host) return client.end('HTTP/1.1 403 Forbidden\r\n\r\n');
  const upstream = net.connect(Number(origin.port), hostname, () => {
    client.write('HTTP/1.1 200 Connection Established\r\n\r\n');
    if (head.length) upstream.write(head);
    client.pipe(upstream).pipe(client);
  });
  upstream.on('error', () => client.destroy());
  client.on('error', () => upstream.destroy());
  client.on('close', () => upstream.destroy());
});

proxy.listen(0, '127.0.0.1', () => {
  const child = spawn(chrome, [
    ...args, `--proxy-server=http://127.0.0.1:${proxy.address().port}`, '--proxy-bypass-list=<-loopback>',
  ], { stdio: 'inherit' });
  process.once('exit', () => child.kill());
  for (const sig of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(sig, () => child.kill(sig));
  child.on('error', e => { console.error(e.message); proxy.close(); process.exitCode = 1; });
  child.on('exit', code => process.exit(code ?? 1));
});
